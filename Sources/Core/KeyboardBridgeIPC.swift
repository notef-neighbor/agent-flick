import Foundation

/// Pure-Foundation wire format, request queue, and minimal HTTP/1.1 framing shared by the
/// loopback keyboard bridge (`127.0.0.1:47821`) that lets the `AgentFlickKeyboard` iOS
/// keyboard extension insert arbitrary UTF-8 (Japanese, Kanji, spaces, newlines, emoji)
/// without switching apps or touching the system clipboard.
public enum KeyboardBridgeConfig {
    public static let port: UInt16 = 47821
    public static let defaultTTL: Double = 15.0
    public static let maxHandledHistory = 32
}

public struct KeyboardTypeRequest: Codable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let returnToPrevious: Bool
    public let createdAt: Double
    public let expiresAt: Double

    public init(id: String = UUID().uuidString.lowercased(),
                text: String,
                returnToPrevious: Bool = true,
                now: Double = Date().timeIntervalSince1970,
                ttl: Double = KeyboardBridgeConfig.defaultTTL) {
        self.id = id
        self.text = text
        self.returnToPrevious = returnToPrevious
        self.createdAt = now
        self.expiresAt = now + max(1.0, ttl)
    }

    public func isExpired(at now: Double) -> Bool {
        now >= expiresAt
    }
}

public struct KeyboardTypeAck: Codable, Equatable, Sendable {
    public let id: String
    public let ok: Bool
    public let insertedLength: Int
    public let at: Double

    public init(id: String, ok: Bool, insertedLength: Int, at: Double = Date().timeIntervalSince1970) {
        self.id = id
        self.ok = ok
        self.insertedLength = insertedLength
        self.at = at
    }
}

/// Thread-safe state machine for one-at-a-time text delivery to the custom keyboard extension.
/// Guarantees TTL expiry and idempotency (a request ID can never be delivered or acknowledged twice).
public final class KeyboardBridgeState: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: KeyboardTypeRequest?
    private var claimedIDs = Set<String>()
    private var ackedOrder = [String]()
    private var ackedSet = Set<String>()
    private var lastSeen: Double?

    public init() {}

    public func recordHeartbeat(now: Double = Date().timeIntervalSince1970) {
        lock.lock()
        lastSeen = now
        lock.unlock()
    }

    public var lastSeenAt: Double? {
        lock.lock()
        defer { lock.unlock() }
        return lastSeen
    }

    public func enqueue(_ request: KeyboardTypeRequest) {
        lock.lock()
        pending = request
        claimedIDs.remove(request.id)
        lock.unlock()
    }

    public func clear(id: String? = nil) {
        lock.lock()
        if let id {
            if pending?.id == id {
                pending = nil
                claimedIDs.remove(id)
            }
        } else {
            pending = nil
            claimedIDs.removeAll()
        }
        lock.unlock()
    }

    /// Returns the active unexpired request (once per ID) and marks it claimed so duplicate polls
    /// from the keyboard extension never double-insert text.
    public func claimNext(now: Double = Date().timeIntervalSince1970) -> KeyboardTypeRequest? {
        lock.lock()
        defer { lock.unlock() }
        lastSeen = now
        guard let current = pending else { return nil }
        if current.isExpired(at: now) {
            pending = nil
            claimedIDs.remove(current.id)
            return nil
        }
        if ackedSet.contains(current.id) || claimedIDs.contains(current.id) {
            return nil
        }
        claimedIDs.insert(current.id)
        return current
    }

    public func isClaimed(id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return claimedIDs.contains(id) || ackedSet.contains(id)
    }

    /// Records an acknowledgement from the keyboard extension. Returns true if it matched the active request.
    @discardableResult
    public func acknowledge(_ ack: KeyboardTypeAck, now: Double = Date().timeIntervalSince1970) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        lastSeen = now
        guard !ackedSet.contains(ack.id) else { return false }
        let matched = pending?.id == ack.id
        if matched {
            pending = nil
            claimedIDs.remove(ack.id)
        }
        ackedSet.insert(ack.id)
        ackedOrder.append(ack.id)
        if ackedOrder.count > KeyboardBridgeConfig.maxHandledHistory {
            let evicted = ackedOrder.removeFirst()
            ackedSet.remove(evicted)
        }
        return matched
    }
}

/// Minimal HTTP/1.1 parser & response builder for strictly loopback (`127.0.0.1`) requests.
public enum KeyboardBridgeHTTP {
    public struct Request: Equatable, Sendable {
        public let method: String
        public let path: String
        public let headers: [String: String]
        public let body: Data
    }

    public enum ParseResult: Equatable, Sendable {
        case incomplete
        case invalid
        case complete(Request)
    }

    public static func parse(_ buffer: Data) -> ParseResult {
        guard buffer.count <= 64 * 1024 else { return .invalid }
        let sep = Data("\r\n\r\n".utf8)
        guard let range = buffer.range(of: sep) else {
            return buffer.count > 8192 ? .invalid : .incomplete
        }
        let headerData = buffer[..<range.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return .invalid }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return .invalid }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return .invalid }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let path = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawTarget

        var headers = [String: String]()
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        guard contentLength >= 0, contentLength <= 32 * 1024 else { return .invalid }
        let bodyStart = range.upperBound
        let available = buffer.count - bodyStart
        guard available >= contentLength else { return .incomplete }
        let body = Data(buffer[bodyStart..<(bodyStart + contentLength)])
        return .complete(Request(method: method, path: path, headers: headers, body: body))
    }

    public static func response(status: Int, reason: String, body: Data? = nil, contentType: String = "application/json") -> Data {
        let payload = body ?? Data()
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Connection: close\r\n"
        header += "Cache-Control: no-store\r\n"
        if !payload.isEmpty {
            header += "Content-Type: \(contentType); charset=utf-8\r\n"
        }
        header += "Content-Length: \(payload.count)\r\n\r\n"
        var out = Data(header.utf8)
        out.append(payload)
        return out
    }

    /// Routes one parsed loopback HTTP request against `state` and returns the raw HTTP response plus
    /// any matched `KeyboardTypeAck` so the server can wake waiting callers immediately.
    public static func route(
        _ request: Request,
        state: KeyboardBridgeState,
        now: Double = Date().timeIntervalSince1970
    ) -> (response: Data, matchedAck: KeyboardTypeAck?) {
        switch (request.method, request.path) {
        case ("GET", "/ping"), ("GET", "/health"):
            state.recordHeartbeat(now: now)
            let body = Data("{\"ok\":true,\"service\":\"agentflick-keyboard\"}".utf8)
            return (response(status: 200, reason: "OK", body: body), nil)

        case ("GET", "/next"):
            guard let next = state.claimNext(now: now),
                  let data = try? JSONEncoder().encode(next) else {
                return (response(status: 204, reason: "No Content"), nil)
            }
            return (response(status: 200, reason: "OK", body: data), nil)

        case ("POST", "/ack"):
            guard let ack = try? JSONDecoder().decode(KeyboardTypeAck.self, from: request.body) else {
                let err = Data("{\"ok\":false,\"error\":\"invalid ack\"}".utf8)
                return (response(status: 400, reason: "Bad Request", body: err), nil)
            }
            let matched = state.acknowledge(ack, now: now)
            let body = Data("{\"ok\":true,\"matched\":\(matched ? "true" : "false")}".utf8)
            return (response(status: 200, reason: "OK", body: body), matched ? ack : nil)

        default:
            let err = Data("{\"ok\":false,\"error\":\"not found\"}".utf8)
            return (response(status: 404, reason: "Not Found", body: err), nil)
        }
    }
}
