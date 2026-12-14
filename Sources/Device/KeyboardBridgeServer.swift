#if !LAB_PAD
import Combine
import Foundation
import Network

/// Loopback-only (`127.0.0.1:47821`) HTTP server hosted inside Adv Pilot while waiting/running.
/// The `AgentFlickKeyboard` custom keyboard extension polls `GET /next` as soon as it becomes
/// active, inserts the exact UTF-8 text via `textDocumentProxy.insertText(...)`, sends `POST /ack`,
/// and immediately switches back to the user's normal keyboard via `advanceToNextInputMode()`.
@MainActor
final class KeyboardBridgeServer: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var extensionSeen = false
    @Published private(set) var lastStatus = "待機中（未接続）"

    private let state = KeyboardBridgeState()
    private let queue = DispatchQueue(label: "gg.neighbor.advpilot.keyboard-bridge")
    private var listener: NWListener?
    private var ackWaiters = [String: CheckedContinuation<KeyboardTypeAck?, Never>]()
    private var shouldRun = false

    func start() {
        shouldRun = true
        guard listener == nil else { return }
        guard let port = NWEndpoint.Port(rawValue: KeyboardBridgeConfig.port) else { return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)

        do {
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] newState in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch newState {
                    case .ready:
                        self.running = true
                        if !self.extensionSeen {
                            self.lastStatus = "待機中（AgentFlick キーボード待ち）"
                        }
                    case .failed:
                        self.running = false
                        self.listener?.cancel()
                        self.listener = nil
                        if self.shouldRun {
                            try? await Task.sleep(for: .seconds(1))
                            if self.shouldRun { self.start() }
                        }
                    case .cancelled:
                        self.running = false
                    default:
                        break
                    }
                }
            }
            newListener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            newListener.start(queue: queue)
            listener = newListener
        } catch {
            running = false
            lastStatus = "起動失敗: \(error.localizedDescription)"
        }
    }

    func stop() {
        shouldRun = false
        listener?.cancel()
        listener = nil
        running = false
        state.clear()
        let pending = ackWaiters
        ackWaiters.removeAll()
        for (_, cont) in pending {
            cont.resume(returning: nil)
        }
    }

    func enqueue(_ request: KeyboardTypeRequest) {
        if !running { start() }
        state.enqueue(request)
    }

    func clear(id: String) {
        state.clear(id: id)
        if let waiter = ackWaiters.removeValue(forKey: id) {
            waiter.resume(returning: nil)
        }
    }

    func isClaimed(id: String) -> Bool {
        state.isClaimed(id: id)
    }

    /// Waits up to `timeout` seconds for the keyboard extension to acknowledge `id`.
    func waitForAck(id: String, timeout: Double) async -> KeyboardTypeAck? {
        await withCheckedContinuation { cont in
            ackWaiters[id] = cont
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(max(50, Int(timeout * 1000))))
                if let pending = self?.ackWaiters.removeValue(forKey: id) {
                    pending.resume(returning: nil)
                }
            }
        }
    }

    // MARK: - Loopback TCP handling (off-main queue)

    nonisolated private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveLoop(conn: conn, buffer: Data())
    }

    nonisolated private func receiveLoop(conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            if error != nil {
                conn.cancel()
                return
            }
            var nextBuffer = buffer
            if let data { nextBuffer.append(data) }

            switch KeyboardBridgeHTTP.parse(nextBuffer) {
            case .incomplete:
                if isComplete {
                    conn.cancel()
                } else {
                    self.receiveLoop(conn: conn, buffer: nextBuffer)
                }
            case .invalid:
                let resp = KeyboardBridgeHTTP.response(status: 400, reason: "Bad Request")
                conn.send(content: resp, completion: .contentProcessed { _ in conn.cancel() })
            case .complete(let request):
                let routed = KeyboardBridgeHTTP.route(request, state: self.state)
                conn.send(content: routed.response, completion: .contentProcessed { _ in conn.cancel() })
                let matchedAck = routed.matchedAck
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.extensionSeen = true
                    if let ack = matchedAck {
                        self.lastStatus = "連携済み（直近 \(ack.insertedLength) 文字を入力）"
                        if let waiter = self.ackWaiters.removeValue(forKey: ack.id) {
                            waiter.resume(returning: ack)
                        }
                    } else {
                        self.lastStatus = "連携済み（アプリ切替なし入力に対応）"
                    }
                }
            }
        }
    }
}
#endif
