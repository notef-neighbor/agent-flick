// Portions translated from the Muse Gadget SDK (linux/src/musegadget/muse_api.py and link_client.py, commit 6a1630e),
// Copyright (c) Meta Platforms, Inc. and affiliates. Licensed under the Apache License, Version 2.0.
// Modified for AgentFlick. See NOTICE and THIRD_PARTY_NOTICES.md.

#if !LAB_PAD
import Combine
import Foundation
import Security

/// Connects Adv Pilot directly to the user's Muse VM as a Muse Gadget over Noise XX WebSocket.
/// Handles VM discovery, token rotation, `link.register`, `link.invoke` -> `link.result`,
/// and `POST /fs/upload` for full-resolution screen images.
@MainActor
final class MuseBridge: ObservableObject {
    @Published private(set) var paired = false
    @Published private(set) var connected = false
    @Published private(set) var status = "未ペアリング"
    @Published private(set) var nodeId = ""
    @Published private(set) var lastCommand = ""

    /// Callback invoked whenever Muse calls a registered command on this iPhone gadget.
    /// Returns a JSON-encodable `link.result` body (`["ok": true, "payload": ...]` or `["ok": false, "error": "..."]`).
    var onInvoke: (@MainActor (_ command: String, _ params: [String: Any]) async -> [String: Any])?

    private var record: MusePairingRecord?
    private var runTask: Task<Void, Never>?
    var activeSession: ActiveNoiseSession?
    private static let keychainService = "gg.neighbor.advpilot.muse-v1"
    private static let keychainAccount = "pairing"
    private static let version = "0.2.0"

    private lazy var http: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 25
        cfg.httpShouldSetCookies = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    init() {
        loadFromKeychain()
        importStagedPairingIfPresent()
    }

    // MARK: - Pairing persistence

    func importPairingJSON(_ jsonText: String) -> String? {
        let trimmed = jsonText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(MusePairingRecord.self, from: data),
              !parsed.node_id.isEmpty, !parsed.access_token.isEmpty, !parsed.refresh_token.isEmpty else {
            return "ペアリング JSON の形式が正しくありません"
        }
        guard saveToKeychain(parsed) else {
            return "キーチェーンへ保存できませんでした"
        }
        record = parsed
        paired = true
        nodeId = parsed.node_id
        status = "ペアリング済み（未接続）"
        return nil
    }

    func forget() {
        disconnect()
        SecItemDelete(Self.keychainQuery as CFDictionary)
        record = nil
        paired = false
        nodeId = ""
        status = "未ペアリング"
    }

    private static var keychainQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
    }

    private func loadFromKeychain() {
        var q = Self.keychainQuery
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data,
           let parsed = try? JSONDecoder().decode(MusePairingRecord.self, from: data) {
            record = parsed
            paired = true
            nodeId = parsed.node_id
            status = "ペアリング済み（未接続）"
        }
    }

    @discardableResult
    private func saveToKeychain(_ value: MusePairingRecord) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        SecItemDelete(Self.keychainQuery as CFDictionary)
        var attrs = Self.keychainQuery
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        attrs[kSecValueData as String] = data
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    /// Imports a pairing file staged into `Library/Caches/muse-pairing.json` (e.g. via USB dev copy)
    /// into Keychain and deletes the plaintext file immediately.
    private func importStagedPairingIfPresent() {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let file = caches.appendingPathComponent("muse-pairing.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        _ = importPairingJSON(text)
    }

    // MARK: - Connection lifecycle

    func connect() {
        guard paired, runTask == nil else { return }
        runTask = Task { [weak self] in
            await self?.connectionLoop()
        }
    }

    func disconnect() {
        runTask?.cancel()
        runTask = nil
        activeSession?.close()
        activeSession = nil
        connected = false
        if paired { status = "ペアリング済み（未接続）" }
    }

    /// Uploads a file (such as a full-resolution JPEG screenshot) into the user's Muse VM filesystem
    /// via `POST /fs/upload` over the active Noise session.
    func uploadFile(path: String, data: Data, filename: String = "screen.jpg",
                    mimeType: String = "image/jpeg") async -> Bool {
        guard let session = activeSession else { return false }
        return await session.uploadFile(path: path, data: data, filename: filename, mimeType: mimeType)
    }

    private func connectionLoop() async {
        var backoff: Double = 2
        while !Task.isCancelled {
            guard var current = record else {
                status = "未ペアリング"
                connected = false
                runTask = nil
                return
            }
            status = "Muse VM を確認中..."
            let (vms, httpStatus) = await fetchVMs(for: current)
            if Task.isCancelled { break }

            if httpStatus == 401 {
                status = "トークンを更新中..."
                if let refreshed = await refreshToken(for: current) {
                    current.access_token = refreshed.accessToken
                    current.refresh_token = refreshed.refreshToken
                    record = current
                    _ = saveToKeychain(current)
                    continue
                } else {
                    status = "トークン期限切れ。再ペアリングが必要です"
                    connected = false
                    break
                }
            }

            #if DEBUG
            museVMsSeen = vms.map { vm in
                let sid = MuseVMSelector.sessionId(for: vm)
                return "\(sid.prefix(8))\(vm.isDefault ? "(default)" : "")\(sid == current.preferred_vm_id ? "(preferred)" : "")"
            }
            #endif
            guard let selected = MuseVMSelector.select(from: vms, preferred: current.preferred_vm_id) else {
                status = "Muse VM に接続できません（再試行待ち）"
                connected = false
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(backoff * 2, 20)
                continue
            }

            status = "Muse に接続中 (\(selected.sessionId))..."
            let session = ActiveNoiseSession(
                noiseHost: MuseServerHosts.noiseHost(current.noise_host),
                vmId: selected.sessionId,
                vmAuthToken: selected.vm.vmAuthToken,
                nodeId: current.node_id,
                commands: Self.registeredCommands(),
                guide: Self.deviceGuide,
                onRegistered: { [weak self] in
                    self?.connected = true
                    self?.status = "Muse に接続済み（指示待ち）"
                },
                onInvoke: { [weak self] command, params in
                    guard let self else { return ["ok": false, "error": "session closed"] }
                    self.lastCommand = command
                    if let handler = self.onInvoke {
                        return await handler(command, params)
                    }
                    return ["ok": false, "error": "no command handler installed"]
                }
            )
            activeSession = session
            let outcome = await session.run()
            activeSession = nil
            connected = false
            if Task.isCancelled { break }

            switch outcome {
            case .unpaired:
                forget()
                status = "Muse 側からデバイスが解除されました"
                return
            case .authRejected:
                backoff = 2
                status = "認証を再取得します..."
            case .forbidden:
                status = "Muse から拒否されました（再試行待ち）"
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(backoff * 2, 20)
            case .closed(let reason):
                status = "切断 (\(reason))・再接続します..."
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(backoff * 2, 20)
            }
        }
        runTask = nil
    }

    // MARK: - Muse REST API

    private func fetchVMs(for rec: MusePairingRecord) async -> ([MuseVM], Int?) {
        let root = MuseServerHosts.apiRoot(rec.api_url_v2)
        guard let url = URL(string: root + "/fetch_vms") else { return ([], nil) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(rec.access_token)", forHTTPHeaderField: "Authorization")
        req.setValue("1.0.0", forHTTPHeaderField: "X-API-Version")
        req.setValue("advpilot-ios/\(Self.version)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await http.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode
            guard code == 200,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let list = json["vm_list"] as? [[String: Any]] else {
                return ([], code)
            }
            let vms: [MuseVM] = list.compactMap { entry in
                let vmURL = (entry["vm_ws_url"] as? String) ?? (entry["vm_url"] as? String) ?? ""
                let token = (entry["vm_auth_token"] as? String) ?? ""
                guard !vmURL.isEmpty, !token.isEmpty else { return nil }
                return MuseVM(
                    vmId: (entry["vm_id"] as? String) ?? "",
                    vmName: (entry["vm_name"] as? String) ?? "",
                    vmURL: vmURL,
                    vmAuthToken: token,
                    isDefault: (entry["default"] as? Bool) ?? false
                )
            }
            return (vms, code)
        } catch {
            return ([], nil)
        }
    }

    private func refreshToken(for rec: MusePairingRecord) async -> (accessToken: String, refreshToken: String)? {
        let root = MuseServerHosts.apiRoot(rec.api_url_v2)
        guard let url = URL(string: root + "/device_token/refresh") else { return nil }
        let rawRefresh = rec.refresh_token.split(separator: ":").last.map(String.init) ?? rec.refresh_token
        var body: [String: Any] = ["device_id": rec.node_id]
        if let token = rec.sdk_token, !token.isEmpty { body["sdk_token"] = token }
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue("Bearer hatch_refresh:\(rawRefresh)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("advpilot-ios/\(Self.version)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await http.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return nil
            }
            if let payload = obj["payload"] as? [String: Any] { obj = payload }
            guard let access = obj["access_token"] as? String, !access.isEmpty,
                  let refresh = obj["refresh_token"] as? String, !refresh.isEmpty else {
                return nil
            }
            return (access, refresh)
        } catch {
            return nil
        }
    }

    // MARK: - Registered gadget commands & guide

    static func registeredCommands() -> [String: Any] {
        [
            "camera.capture": [
                "description": "Capture the current iPhone screen as a JPEG image (base64). Call this whenever you need to visually see the iPhone screen, icons, chat messages, or buttons.",
                "required": [String: Any](),
                "optional": [
                    "quality": ["type": "number", "description": "JPEG quality 0.3-0.85 (default 0.65)."],
                ],
                "timeout_ms": 30000,
            ],
            "phone.screen": [
                "description": "Capture the current iPhone screen: returns screen width/height in logical points, all visible OCR text boxes with exact tap coordinates (x, y, w, h), a JPEG screenshot (format jpeg-base64 + data_base64), and uploads the JPEG to gadget-data/iphone-screen.jpg on the VM.",
                "required": [String: Any](),
                "optional": [
                    "include_image": ["type": "boolean", "description": "Include jpeg-base64 in payload (default true)."],
                    "upload": ["type": "boolean", "description": "Also upload JPEG to gadget-data/iphone-screen.jpg (default true)."],
                ],
                "timeout_ms": 30000,
            ],
            "phone.tap": [
                "description": "Tap anywhere on the iPhone screen by logical point coordinates (x, y) or by exact/partial OCR label. Works on any app, icon, text input field, or Send button. Returns updated OCR text after the tap.",
                "required": [String: Any](),
                "optional": [
                    "x": ["type": "number", "description": "Horizontal coordinate in logical points (0..width, e.g. 0..390)."],
                    "y": ["type": "number", "description": "Vertical coordinate in logical points (0..height, e.g. 0..844)."],
                    "label": ["type": "string", "description": "Visible text label to locate and tap instead of x,y."],
                    "index": ["type": "integer", "description": "0-based match index when multiple labels match (default 0)."],
                    "double": ["type": "boolean", "description": "Double-tap instead of single tap (default false)."],
                    "long_press_ms": ["type": "integer", "description": "Long-press duration in ms (100..2000)."],
                    "wait_s": ["type": "number", "description": "Seconds to wait after tapping before reading OCR (default 0.8)."],
                ],
                "timeout_ms": 45000,
            ],
            "phone.type": [
                "description": "Enter any text (Japanese, Kanji, English, spaces, emoji, newlines) into the focused field. Uses instant HID typing for single-line pure ASCII, and for Japanese/Unicode/emoji/newlines uses the zero-app-switch AgentFlick custom keyboard extension (keyboard_ext) with automatic clipboard_hop fallback if the keyboard extension is not enabled.",
                "required": [
                    "text": ["type": "string", "description": "Exact UTF-8 text to enter (supports Japanese, Kanji, English, spaces, emoji, newlines)."],
                ],
                "optional": [
                    "enter": ["type": "boolean", "description": "Press Enter/Return after entering text (default false)."],
                    "clear": ["type": "boolean", "description": "Select all and delete existing text before entering (default false)."],
                    "refocus": ["type": "boolean", "description": "Re-tap the last tapped field if focus was lost after clipboard hop (default true)."],
                    "method": ["type": "string", "description": "auto (default: hid for ASCII, keyboard_ext with clipboard_hop fallback for Japanese/Unicode/emoji), keyboard_ext, clipboard_hop, hid, or romaji."],
                ],
                "timeout_ms": 60000,
            ],
            "phone.key": [
                "description": "Press a hardware keyboard key or shortcut on the iPhone (e.g. enter, backspace, esc, tab, space, up, down, left, right, cmd+v, cmd+a, cmd+c, cmd+space, ctrl+space, eject).",
                "required": [
                    "key": ["type": "string", "description": "Key name or modifier combo joined by +."],
                ],
                "optional": [String: Any](),
                "timeout_ms": 15000,
            ],
            "phone.swipe": [
                "description": "Swipe or scroll on the iPhone screen, either by direction (up, down, left, right) or by explicit coordinates (from_x, from_y, to_x, to_y).",
                "required": [String: Any](),
                "optional": [
                    "direction": ["type": "string", "description": "Scroll/swipe direction: down, up, left, right."],
                    "from_x": ["type": "number", "description": "Start x in logical points."],
                    "from_y": ["type": "number", "description": "Start y in logical points."],
                    "to_x": ["type": "number", "description": "End x in logical points."],
                    "to_y": ["type": "number", "description": "End y in logical points."],
                    "speed": ["type": "integer", "description": "Gesture speed 1..40 (default 12)."],
                ],
                "timeout_ms": 30000,
            ],
            "phone.open": [
                "description": "Open any iPhone app by name via Home Screen Spotlight search (e.g. 'LINE', 'Settings', 'Safari', 'Messages'). Returns updated screen OCR.",
                "required": [
                    "name": ["type": "string", "description": "App name to open."],
                ],
                "optional": [String: Any](),
                "timeout_ms": 45000,
            ],
            "phone.home": [
                "description": "Return to the iPhone Home Screen.",
                "required": [String: Any](),
                "optional": [String: Any](),
                "timeout_ms": 30000,
            ],
            "phone.back": [
                "description": "Swipe back one screen from the left edge.",
                "required": [String: Any](),
                "optional": [String: Any](),
                "timeout_ms": 20000,
            ],
            "phone.run": [
                "description": "Run a multi-step ADVPILOT 1 plan text (HOME, OPEN, TAP, SEE, BACK, SCROLL, WAIT, TYPE, ENTER, END).",
                "required": [
                    "plan": ["type": "string", "description": "ADVPILOT 1 plan text."],
                ],
                "optional": [String: Any](),
                "timeout_ms": 120000,
            ],
            "device.health": [
                "description": "Report iPhone Adv Pilot status: Cardputer Bluetooth HID, ScreenCaptureKit, pointer calibration, and screen dimensions.",
                "required": [String: Any](),
                "optional": [String: Any](),
                "timeout_ms": 15000,
            ],
            "device.guide": [
                "description": "Return the Markdown guide explaining how to see and operate any app on this iPhone.",
                "required": [String: Any](),
                "optional": [String: Any](),
                "timeout_ms": 15000,
            ],
        ]
    }

    static let deviceGuide = """
    # Adv Pilot iPhone Controller

    This gadget is the Adv Pilot app running directly on the user's iPhone. It captures the iPhone's live screen via ScreenCaptureKit and operates any app on the iPhone through a paired Cardputer Bluetooth mouse and keyboard.

    ## How to operate any app (Observe -> Act -> Verify)

    1. **Always look first:** Call `phone.screen` (or `camera.capture` for a pure JPEG frame) to see the current screen, its logical dimensions (e.g. 390x844 pt), and all OCR text coordinates.
    2. **Open an app:** Call `phone.open` with the app name (e.g. `"LINE"`, `"Settings"`, `"Safari"`), then call `phone.screen` to inspect what appeared.
    3. **Tap anything:**
       - For text buttons or chat rows, use `phone.tap` with `label` or the `(x, y)` coordinates from `phone.screen`.
       - For icons without text (such as LINE's paper-plane Send icon, text input fields, `+`, or back arrows), look at the screenshot from `phone.screen` / `camera.capture` and call `phone.tap` with logical point coordinates `(x, y)`.
    4. **Type Japanese, English, or emoji:** Tap the text field first with `phone.tap`, then call `phone.type` with `text` (e.g. `"Adv Pilotから日本語入力テストです🍊"`). Pure ASCII types directly via Bluetooth keyboard; Japanese/Unicode/emoji/newlines automatically insert in-place with zero app switching via the AgentFlick custom keyboard extension (briefly flipping keyboards via `Ctrl+Space` and immediately returning), falling back seamlessly to `clipboard_hop` if the custom keyboard isn't enabled yet. No flick keyboard tapping is needed.
    5. **Verify the result:** Call `phone.screen` or `camera.capture` after the final action to confirm the goal succeeded before replying to the user.

    ## Notes
    - Screen coordinates are logical points with origin `(0, 0)` at top-left (typically `390 x 844`).
    - Commands require Adv Pilot to be actively waiting (ScreenCaptureKit sharing on and Cardputer HID connected). Call `device.health` if an action reports not ready.
    - Never assume a previous screen layout is still open; apps reopen wherever they were left.
    """
}

// MARK: - Active Noise WebSocket Session

@MainActor
final class ActiveNoiseSession {
    enum Outcome {
        case closed(String)
        case authRejected
        case forbidden
        case unpaired
    }

    private let noiseHost: String
    private let vmId: String
    private let vmAuthToken: String
    private let nodeId: String
    private let commands: [String: Any]
    private let guide: String
    private let onRegistered: @MainActor () -> Void
    private let onInvoke: @MainActor (String, [String: Any]) async -> [String: Any]

    var ws: URLSessionWebSocketTask?
    var transport: MuseNoiseTransport?
    private var controlStreamId: Int64 = 0
    private var registerId = ""
    private var controlDecoder = MuseControlDecoder()
    private var pingTask: Task<Void, Never>?
    var httpWaiters = [Int64: CheckedContinuation<(Int32, Data), Never>]()
    var httpBuffers = [Int64: (status: Int32, data: Data)]()
    /// Streams read as they arrive (a reply subscription), by stream id.
    var streamHandlers = [Int64: (MuseServiceFrame) -> Void]()

    init(noiseHost: String, vmId: String, vmAuthToken: String, nodeId: String,
         commands: [String: Any], guide: String,
         onRegistered: @escaping @MainActor () -> Void,
         onInvoke: @escaping @MainActor (String, [String: Any]) async -> [String: Any]) {
        self.noiseHost = noiseHost
        self.vmId = vmId
        self.vmAuthToken = vmAuthToken
        self.nodeId = nodeId
        self.commands = commands
        self.guide = guide
        self.onRegistered = onRegistered
        self.onInvoke = onInvoke
    }

    func close() {
        pingTask?.cancel()
        pingTask = nil
        ws?.cancel(with: .normalClosure, reason: nil)
        ws = nil
        for (_, cont) in httpWaiters { cont.resume(returning: (0, Data())) }
        httpWaiters.removeAll()
        httpBuffers.removeAll()
        streamHandlers.removeAll()
    }

    func run() async -> Outcome {
        defer { close() }
        var comps = URLComponents()
        comps.scheme = "wss"
        comps.host = noiseHost
        comps.path = "/v1/noise"
        comps.queryItems = [URLQueryItem(name: "vm_id", value: vmId)]
        guard let url = comps.url else { return .closed("bad url") }

        var req = URLRequest(url: url)
        req.setValue("Bearer \(vmAuthToken)", forHTTPHeaderField: "Authorization")
        req.setValue("advpilot-ios/0.2.0", forHTTPHeaderField: "User-Agent")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        let urlSession = URLSession(configuration: cfg)
        let task = urlSession.webSocketTask(with: req)
        task.maximumMessageSize = 4 * 1024 * 1024
        self.ws = task
        task.resume()

        // Noise XX Handshake
        let initiator = MuseNoiseXXInitiator()
        do {
            try initiator.initialize()
            let msg1 = try initiator.writeMessage1()
            try await task.send(.data(msg1))
            let msg2Raw = try await receiveBinary(task)
            _ = try initiator.readMessage2(msg2Raw)
            let msg3 = try initiator.writeMessage3()
            try await task.send(.data(msg3))
            let (sendState, recvState) = try initiator.split()
            self.transport = MuseNoiseTransport(send: sendState, recv: recvState)
        } catch {
            let status = (task.response as? HTTPURLResponse)?.statusCode
            #if DEBUG
            // The edge says why it refused the upgrade in Proxy-Status (no credentials in it).
            museHandshakeProxyStatus = String(((task.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Proxy-Status") ?? "-").prefix(600))
            #endif
            if status == 401 { return .authRejected }
            if status == 403 { return .forbidden }
            return .closed("handshake: \(status.map { "HTTP \($0) " } ?? "")\(error.localizedDescription)")
        }

        // Open /api/gadget/control stream and send link.register
        do {
            guard let transport else { return .closed("no transport") }
            let opened = try transport.startStreamRequest(method: "POST", path: "/api/gadget/control", service: .gadget)
            controlStreamId = opened.streamId
            for frame in opened.frames { try await task.send(.data(frame)) }

            registerId = UUID().uuidString.lowercased()
            let registerMsg: [String: Any] = [
                "type": "req",
                "id": registerId,
                "method": "link.register",
                "params": [
                    "node_id": nodeId,
                    "display_name": "Adv Pilot iPhone",
                    "platform": "linux",
                    "version": "0.2.0",
                    "device_family": "gadget",
                    "model_id": "advpilot-iphone",
                    "metadata": ["model_name": "Adv Pilot iPhone"],
                    "is_wakeup_supported": false,
                    "commands_v2": commands,
                ] as [String: Any],
            ]
            try await sendControl(registerMsg)
        } catch {
            return .closed("register: \(error.localizedDescription)")
        }

        // Keepalive ping every 20s
        pingTask = Task { [weak task] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled, let task else { return }
                task.sendPing { _ in }
            }
        }

        // Read loop
        while !Task.isCancelled {
            let raw: Data
            do {
                raw = try await receiveBinary(task)
            } catch {
                return .closed(error.localizedDescription)
            }
            guard let transport else { return .closed("no transport") }
            let frame: MuseServiceFrame?
            do {
                frame = try transport.decryptFrame(raw)
            } catch {
                return .closed("decrypt: \(error.localizedDescription)")
            }
            guard let frame else { continue }

            if frame.streamId != controlStreamId {
                handleAuxiliaryFrame(frame)
                continue
            }

            switch frame.payload {
            case .reset(let r):
                return .closed("stream reset: \(r.reason)")
            case .response(let resp):
                if !(200..<300).contains(resp.status) {
                    return resp.status == 403 ? .forbidden : .closed("control HTTP \(resp.status)")
                }
                if let outcome = try? processControlBytes(resp.body) { return outcome }
                if resp.endBody { return .closed("control ended") }
            case .bodyChunk(let chunk):
                if let outcome = try? processControlBytes(chunk.data) { return outcome }
                if chunk.endBody { return .closed("control ended") }
            case .request, nil:
                break
            }
        }
        return .closed("cancelled")
    }

    func uploadFile(path: String, data: Data, filename: String, mimeType: String) async -> Bool {
        guard let ws, let transport else { return false }
        let boundary = "advpilot-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        var body = Data()
        func addField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        addField("path", path)
        addField("overwrite", "true")
        addField("create_parent", "true")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        let headers = [MuseHeader(key: "content-type", value: "multipart/form-data; boundary=\(boundary)")]
        do {
            let sent = try transport.encryptHttpRequest(method: "POST", path: "/fs/upload", body: body, service: .daemon, headers: headers)
            let sid = sent.streamId
            let result: (Int32, Data) = await withCheckedContinuation { cont in
                httpWaiters[sid] = cont
                httpBuffers[sid] = (0, Data())
                Task { @MainActor [weak self] in
                    for f in sent.frames {
                        try? await ws.send(.data(f))
                    }
                    try? await Task.sleep(for: .seconds(8))
                    if let pending = self?.httpWaiters.removeValue(forKey: sid) {
                        self?.httpBuffers.removeValue(forKey: sid)
                        pending.resume(returning: (0, Data()))
                    }
                }
            }
            return (200..<300).contains(result.0)
        } catch {
            return false
        }
    }

    private func handleAuxiliaryFrame(_ frame: MuseServiceFrame) {
        let sid = frame.streamId
        if let handler = streamHandlers[sid] {
            handler(frame)
            return
        }
        guard httpWaiters[sid] != nil else { return }
        switch frame.payload {
        case .response(let resp):
            var entry = httpBuffers[sid] ?? (0, Data())
            entry.status = resp.status
            entry.data.append(resp.body)
            if resp.endBody {
                httpBuffers.removeValue(forKey: sid)
                httpWaiters.removeValue(forKey: sid)?.resume(returning: entry)
            } else {
                httpBuffers[sid] = entry
            }
        case .bodyChunk(let chunk):
            var entry = httpBuffers[sid] ?? (0, Data())
            entry.data.append(chunk.data)
            if chunk.endBody {
                httpBuffers.removeValue(forKey: sid)
                httpWaiters.removeValue(forKey: sid)?.resume(returning: entry)
            } else {
                httpBuffers[sid] = entry
            }
        case .reset:
            httpBuffers.removeValue(forKey: sid)
            httpWaiters.removeValue(forKey: sid)?.resume(returning: (0, Data()))
        case .request, nil:
            break
        }
    }

    private func processControlBytes(_ data: Data) throws -> Outcome? {
        let messages = try controlDecoder.feed(data)
        for msg in messages {
            if let id = msg["id"] as? String, id == registerId, msg["method"] == nil {
                if msg["error"] != nil || (msg["ok"] as? Bool) == false {
                    return .forbidden
                }
                onRegistered()
                continue
            }
            if let event = msg["event"] as? String, event == "link.unpaired" || event == "node.unpaired" {
                return .unpaired
            }
            if (msg["method"] as? String) == "link.invoke" {
                handleInvoke(msg)
            }
        }
        return nil
    }

    private func handleInvoke(_ message: [String: Any]) {
        guard let invokeId = message["id"] as? String, !invokeId.isEmpty else { return }
        guard let command = message["command"] as? String else {
            Task { try? await sendControl(["method": "link.result", "id": invokeId, "ok": false, "error": "command must be a string"]) }
            return
        }
        let params = (message["params"] as? [String: Any]) ?? [:]
        if command == "device.guide" {
            let reply: [String: Any] = [
                "method": "link.result",
                "id": invokeId,
                "ok": true,
                "payload": ["format": "markdown", "guide": guide],
            ]
            Task { try? await sendControl(reply) }
            return
        }
        Task { [weak self] in
            guard let self else { return }
            var result = await self.onInvoke(command, params)
            result["method"] = "link.result"
            result["id"] = invokeId
            if let encoded = try? MuseControlFraming.encode(result), encoded.count <= MuseControlFraming.maxControlMessageBytes {
                try? await self.sendControl(result)
            } else {
                // Retry without inline image if payload exceeded 256 KiB budget
                if var payload = result["payload"] as? [String: Any] {
                    payload.removeValue(forKey: "data_base64")
                    payload["image_omitted"] = "exceeded_256kb_budget"
                    result["payload"] = payload
                }
                try? await self.sendControl(result)
            }
        }
    }

    private func sendControl(_ object: [String: Any]) async throws {
        guard let ws, let transport else { throw MuseNoiseError.protocolError("not connected") }
        let framed = try MuseControlFraming.encode(object)
        guard framed.count <= MuseControlFraming.maxControlMessageBytes else {
            throw MuseNoiseError.payloadTooLarge(framed.count)
        }
        let wireFrames = try transport.encryptBodyChunk(streamId: controlStreamId, data: framed, service: .gadget, endBody: false)
        for frame in wireFrames {
            try await ws.send(.data(frame))
        }
    }

    private func receiveBinary(_ task: URLSessionWebSocketTask) async throws -> Data {
        while true {
            let msg = try await task.receive()
            switch msg {
            case .data(let d): return d
            case .string: continue
            @unknown default: continue
            }
        }
    }
}
#endif
