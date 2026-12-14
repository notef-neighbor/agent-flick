import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

// 1. JSON round-trip with Japanese, Kanji, spaces, newlines, and emoji
do {
    let sample = "Adv Pilotから日本語入力テストです🍊\n2行目もOK!"
    let req = KeyboardTypeRequest(id: "req-1", text: sample, returnToPrevious: true, now: 1000, ttl: 15)
    let encoded = try JSONEncoder().encode(req)
    let decoded = try JSONDecoder().decode(KeyboardTypeRequest.self, from: encoded)
    expect(decoded == req, "request roundtrip")
    expect(decoded.text == sample, "exact UTF-8 text preserved")
    expect(!decoded.isExpired(at: 1014.9), "not expired before TTL")
    expect(decoded.isExpired(at: 1015.0), "expired at TTL")
}

// 2. State machine: single delivery (idempotency), expiry, and ack matching
do {
    let state = KeyboardBridgeState()
    expect(state.lastSeenAt == nil, "initially unseen")
    let req = KeyboardTypeRequest(id: "req-2", text: "こんにちは世界🍊", returnToPrevious: true, now: 2000, ttl: 10)
    state.enqueue(req)

    let first = state.claimNext(now: 2001)
    expect(first == req, "first claim succeeds")
    expect(state.isClaimed(id: "req-2"), "marked claimed")
    expect(state.claimNext(now: 2002) == nil, "duplicate poll does not re-deliver")

    let ack = KeyboardTypeAck(id: "req-2", ok: true, insertedLength: req.text.count, at: 2002)
    expect(state.acknowledge(ack, now: 2002) == true, "first ack matches")
    expect(state.acknowledge(ack, now: 2003) == false, "duplicate ack ignored")
    expect(state.lastSeenAt == 2003, "lastSeen updated")

    // Expired request is never delivered
    let expired = KeyboardTypeRequest(id: "req-expired", text: "old", now: 3000, ttl: 5)
    state.enqueue(expired)
    expect(state.claimNext(now: 3006) == nil, "expired request dropped")
}

// 3. HTTP parser + router end-to-end
do {
    let state = KeyboardBridgeState()

    // GET /ping
    let pingRaw = Data("GET /ping HTTP/1.1\r\nHost: 127.0.0.1:47821\r\n\r\n".utf8)
    guard case .complete(let pingReq) = KeyboardBridgeHTTP.parse(pingRaw) else {
        expect(false, "parse GET /ping")
        exit(1)
    }
    let pingOut = KeyboardBridgeHTTP.route(pingReq, state: state, now: 5000)
    let pingText = String(data: pingOut.response, encoding: .utf8) ?? ""
    expect(pingText.hasPrefix("HTTP/1.1 200 OK"), "ping 200 OK")
    expect(pingOut.matchedAck == nil, "ping has no ack")
    expect(state.lastSeenAt == 5000, "ping updates heartbeat")

    // GET /next when empty -> 204
    let nextRaw = Data("GET /next HTTP/1.1\r\nHost: 127.0.0.1:47821\r\n\r\n".utf8)
    guard case .complete(let nextReq) = KeyboardBridgeHTTP.parse(nextRaw) else {
        expect(false, "parse GET /next")
        exit(1)
    }
    let emptyOut = KeyboardBridgeHTTP.route(nextReq, state: state, now: 5001)
    expect(String(data: emptyOut.response, encoding: .utf8)?.hasPrefix("HTTP/1.1 204 No Content") == true, "empty /next returns 204")

    // Enqueue + GET /next -> 200 with exact Japanese+emoji payload
    let text = "LINEで「了解です🍊」と送る"
    state.enqueue(KeyboardTypeRequest(id: "req-http", text: text, returnToPrevious: true, now: 5002, ttl: 15))
    let gotOut = KeyboardBridgeHTTP.route(nextReq, state: state, now: 5003)
    let gotStr = String(data: gotOut.response, encoding: .utf8) ?? ""
    expect(gotStr.hasPrefix("HTTP/1.1 200 OK"), "/next returns 200 OK")
    let parts = gotStr.components(separatedBy: "\r\n\r\n")
    expect(parts.count == 2, "response has header + body")
    let decoded = try JSONDecoder().decode(KeyboardTypeRequest.self, from: Data(parts[1].utf8))
    expect(decoded.id == "req-http" && decoded.text == text, "decoded HTTP payload matches")

    // POST /ack -> 200 + matchedAck
    let ackBody = try JSONEncoder().encode(KeyboardTypeAck(id: "req-http", ok: true, insertedLength: text.count, at: 5004))
    let ackHeader = "POST /ack HTTP/1.1\r\nHost: 127.0.0.1:47821\r\nContent-Type: application/json\r\nContent-Length: \(ackBody.count)\r\n\r\n"
    var ackRaw = Data(ackHeader.utf8)
    // Partial body -> .incomplete
    expect(KeyboardBridgeHTTP.parse(ackRaw) == .incomplete, "missing body is incomplete")
    ackRaw.append(ackBody)
    guard case .complete(let ackReq) = KeyboardBridgeHTTP.parse(ackRaw) else {
        expect(false, "parse complete POST /ack")
        exit(1)
    }
    let ackOut = KeyboardBridgeHTTP.route(ackReq, state: state, now: 5004)
    expect(String(data: ackOut.response, encoding: .utf8)?.hasPrefix("HTTP/1.1 200 OK") == true, "ack returns 200")
    expect(ackOut.matchedAck?.id == "req-http" && ackOut.matchedAck?.ok == true, "matchedAck returned")
    expect(ackOut.matchedAck?.insertedLength == text.count, "insertedLength matches")
}

print("KeyboardBridgeIPCTests: all checks passed")
