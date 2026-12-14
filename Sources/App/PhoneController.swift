#if !LAB_PAD
import CoreGraphics
import Foundation
import UIKit

/// Executes universal, app-agnostic iPhone commands (screen capture + OCR, coordinate/label tap,
/// Unicode/Japanese typing via paste or HID, keys, swipes, app opening) for Muse or any AI agent.
@MainActor
final class PhoneController {
    private weak var session: PilotSession?
    private var busy = false
    /// Remembers the last tapped logical coordinate so `clipboard_hop` can refocus the input field after returning.
    private var lastTapPoint: CGPoint?

    init(session: PilotSession) {
        self.session = session
    }

    func handle(command: String, params: [String: Any]) async -> [String: Any] {
        guard let session else { return fail("session unavailable") }

        switch command {
        case "device.health":
            return healthPayload(session)
        case "camera.capture":
            return await captureCamera(session, params: params)
        case "phone.screen":
            return await captureScreen(session, params: params)
        default:
            break
        }

        // Physical input commands serialize one at a time.
        guard !busy else { return fail("another phone action is already running") }
        guard session.prepared, let cal = session.calibration else {
            return fail("iPhone not ready: open Adv Pilot and tap 準備して待機する (hid=\(session.link.hid), screen=\(session.screen.isSharing), calibrated=\(session.calibration != nil))")
        }
        busy = true
        defer { busy = false }

        switch command {
        case "phone.tap":
            return await tap(session, cal: cal, params: params)
        case "phone.type":
            return await typeText(session, cal: cal, params: params)
        case "phone.key":
            return await pressKey(session, cal: cal, params: params)
        case "phone.swipe":
            return await swipe(session, cal: cal, params: params)
        case "phone.home":
            return await goHome(session, cal: cal)
        case "phone.back":
            return await goBack(session, cal: cal)
        case "phone.open":
            return await openApp(session, cal: cal, params: params)
        case "phone.run":
            return await runPlan(session, params: params)
        default:
            return fail("unknown command: \(command)")
        }
    }

    // MARK: - Observation

    private func healthPayload(_ session: PilotSession) -> [String: Any] {
        let size = screenSize(session)
        return [
            "ok": true,
            "payload": [
                "ready": session.prepared,
                "hid_connected": session.link.hid,
                "screen_sharing": session.screen.isSharing,
                "calibrated": session.calibration != nil,
                "muse_connected": session.muse.connected,
                "keyboard_bridge_running": session.keyboard.running,
                "keyboard_ext_seen": session.keyboard.extensionSeen,
                "screen_width": Int(size.width.rounded()),
                "screen_height": Int(size.height.rounded()),
            ] as [String: Any],
        ]
    }

    private func captureCamera(_ session: PilotSession, params: [String: Any]) async -> [String: Any] {
        guard session.screen.isSharing else { return fail("screen sharing is not active") }
        let quality = CGFloat((params["quality"] as? NSNumber)?.doubleValue ?? 0.65)
        guard let snap = await session.screen.captureSnapshot(maxDimension: 768, quality: quality, includeImage: true) else {
            return fail("could not capture screen frame")
        }
        return [
            "ok": true,
            "payload": [
                "format": "jpeg-base64",
                "data_base64": snap.jpeg.base64EncodedString(),
            ],
        ]
    }

    private func captureScreen(_ session: PilotSession, params: [String: Any]) async -> [String: Any] {
        guard session.screen.isSharing else { return fail("screen sharing is not active") }
        let includeImage = (params["include_image"] as? Bool) ?? true
        let upload = (params["upload"] as? Bool) ?? true
        guard let snap = await session.screen.captureSnapshot(maxDimension: 768, quality: 0.62, includeImage: includeImage || upload) else {
            return fail("could not capture screen frame")
        }
        let size = screenSize(session)
        var payload: [String: Any] = [
            "width": Int(size.width.rounded()),
            "height": Int(size.height.rounded()),
            "texts": formatTexts(snap.texts, screenSize: size),
        ]
        if includeImage, !snap.jpeg.isEmpty {
            payload["format"] = "jpeg-base64"
            payload["data_base64"] = snap.jpeg.base64EncodedString()
        }
        if upload, !snap.jpeg.isEmpty {
            let remotePath = "gadget-data/iphone-screen.jpg"
            if await session.muse.uploadFile(path: remotePath, data: snap.jpeg) {
                payload["vm_image_path"] = remotePath
            }
        }
        return ["ok": true, "payload": payload]
    }

    // MARK: - Actions

    private func tap(_ session: PilotSession, cal: PointerCalibration, params: [String: Any]) async -> [String: Any] {
        let size = cal.screen
        var targetPoint: CGPoint?

        if let label = params["label"] as? String, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let snap = await session.screen.captureSnapshot(includeImage: false) else {
                return fail("could not read screen for label")
            }
            let wanted = ScreenText.fold(label)
            let exact = snap.texts.filter { ScreenText.fold($0.text) == wanted }
            let partial = exact.isEmpty ? snap.texts.filter { ScreenText.fold($0.text).contains(wanted) } : exact
            let index = max(0, (params["index"] as? NSNumber)?.intValue ?? 0)
            guard index < partial.count else {
                return [
                    "ok": false,
                    "error": "label not found on screen: \(label)",
                ]
            }
            let r = partial[index].rect
            targetPoint = CGPoint(x: r.midX * size.width, y: r.midY * size.height)
        } else if let xNum = params["x"] as? NSNumber, let yNum = params["y"] as? NSNumber {
            targetPoint = CGPoint(x: xNum.doubleValue, y: yNum.doubleValue)
        }

        guard let rawTarget = targetPoint else {
            return fail("phone.tap requires x and y, or label")
        }
        let goal = CGPoint(
            x: max(2, min(size.width - 2, rawTarget.x)),
            y: max(2, min(size.height - 2, rawTarget.y))
        )
        lastTapPoint = goal
        let doubleTap = (params["double"] as? Bool) ?? false
        let longPressMs = (params["long_press_ms"] as? NSNumber)?.intValue
        let waitS = max(0.1, min(5.0, (params["wait_s"] as? NSNumber)?.doubleValue ?? 0.8))

        do {
            try await session.link.send("reset")
            let confirmed = try await movePointer(to: goal, session: session, cal: cal)
            if let ms = longPressMs, ms >= 100 {
                let clamped = min(2000, ms)
                try await session.link.send("press_for \(clamped)")
                await session.clock.sleep(Double(clamped) / 1000.0 + 0.15)
            } else if doubleTap {
                try await session.link.send("click")
                await session.clock.sleep(0.1)
                try await session.link.send("click")
                await session.clock.sleep(0.2)
            } else {
                try await session.link.send("click")
                await session.clock.sleep(0.2)
            }
            try await session.link.send("home down")
            await session.clock.sleep(waitS)
            let after = await session.screen.captureSnapshot(includeImage: false)
            return [
                "ok": true,
                "payload": [
                    "tapped_x": Int(goal.x.rounded()),
                    "tapped_y": Int(goal.y.rounded()),
                    "confirmed_pointer": confirmed,
                    "width": Int(size.width.rounded()),
                    "height": Int(size.height.rounded()),
                    "texts": after.map { formatTexts($0.texts, screenSize: size) } ?? [],
                ] as [String: Any],
            ]
        } catch {
            try? await session.link.send("reset")
            return fail("tap failed: \(error.localizedDescription)")
        }
    }

    /// Guides the pointer to `goal` using closed-loop visual tracking (fast grayscale grid diffs).
    /// Falls back to calibrated dead-reckoning if an animated screen prevents isolating the pointer.
    private func movePointer(to goal: CGPoint, session: PilotSession, cal: PointerCalibration) async throws -> Bool {
        let size = cal.screen
        let probeUnits = 45
        let slack = CGSize(width: 10, height: 10)
        let pointerWindow = CGSize(width: 0.14, height: 0.08)
        let reach = Double(probeUnits) * cal.gainX
        let fromLeft = goal.x - reach >= cal.home.x + 4
        let step = fromLeft ? probeUnits : -probeUnits

        var expected = try await park(at: CGPoint(x: goal.x - (fromLeft ? reach : -reach), y: goal.y), session: session, cal: cal)
        for round in 0..<4 {
            let before = await session.screen.captureGrid(newerThan: session.clock.now + 0.06, timeout: 0.5)
            try await session.link.send("move \(step) 0 \(PointerCalibration.speed)")
            let after = await session.screen.captureGrid(newerThan: session.clock.now + 0.06, timeout: 0.5)
            let landing = CGPoint(x: expected.x + Double(step) * cal.gainX, y: expected.y)
            guard let a = before?.grid, let b = after?.grid,
                  let seen = PointerMath.pointerShift(
                    before: a, after: b,
                    expectedStart: CGPoint(x: expected.x / size.width, y: expected.y / size.height),
                    expectedEnd: CGPoint(x: landing.x / size.width, y: landing.y / size.height),
                    radius: pointerWindow
                  ) else {
                // Animated screen or edge: fall back to direct calibrated dead-reckoning onto goal.
                _ = try await park(at: goal, session: session, cal: cal)
                await session.clock.sleep(0.1)
                return false
            }
            let at = CGPoint(x: seen.end.x * size.width, y: seen.end.y * size.height)
            if abs(goal.x - at.x) <= slack.width, abs(goal.y - at.y) <= slack.height {
                return true
            }
            if round == 3 {
                let fix = PointerMath.correction(from: at, to: goal, cal)
                if fix.dx != 0 || fix.dy != 0 {
                    try await session.link.send("move \(fix.dx) \(fix.dy) \(PointerCalibration.speed)")
                    await session.clock.sleep(0.08)
                }
                return true
            }
            let fix = PointerMath.correction(from: at, to: goal, cal)
            try await session.link.send("move \(fix.dx - step) \(fix.dy) \(PointerCalibration.speed)")
            expected = CGPoint(x: at.x + Double(fix.dx - step) * cal.gainX, y: at.y + Double(fix.dy) * cal.gainY)
        }
        return false
    }

    @discardableResult
    private func park(at point: CGPoint, session: PilotSession, cal: PointerCalibration) async throws -> CGPoint {
        let way = PointerMath.approach(to: point, cal)
        try await session.link.send(way.fromHomeDown ? "home down" : "home")
        if way.dx != 0 { try await session.link.send("move \(way.dx) 0 \(PointerCalibration.speed)") }
        if way.dy != 0 { try await session.link.send("move 0 \(way.dy) \(PointerCalibration.speed)") }
        return way.lands
    }

    private func typeText(_ session: PilotSession, cal: PointerCalibration, params: [String: Any]) async -> [String: Any] {
        guard let text = params["text"] as? String, !text.isEmpty else {
            return fail("phone.type requires non-empty text")
        }
        let enter = (params["enter"] as? Bool) ?? false
        let clear = (params["clear"] as? Bool) ?? false
        let convert = (params["convert"] as? Bool) ?? true
        let commit = (params["commit"] as? Bool) ?? true
        let refocus = (params["refocus"] as? Bool) ?? true
        let requestedMethod = ((params["method"] as? String) ?? "auto").lowercased()
        let pureASCII = JapaneseRomaji.isPureASCII(text)

        do {
            // Foreground direct paste: works cleanly when Adv Pilot itself is already active.
            if UIApplication.shared.applicationState == .active,
               requestedMethod == "paste" || (!pureASCII && requestedMethod != "romaji" && requestedMethod != "hid") {
                if clear {
                    try await session.link.send("key cmd+a")
                    await session.clock.sleep(0.08)
                    try await session.link.send("key backspace")
                    await session.clock.sleep(0.08)
                }
                UIPasteboard.general.string = text
                if UIPasteboard.general.string == text {
                    await session.clock.sleep(0.12)
                    try await session.link.send("key cmd+v")
                    if enter {
                        await session.clock.sleep(0.15)
                        try await session.link.send("key enter")
                    }
                    await session.clock.sleep(0.45)
                    let after = await session.screen.captureSnapshot(includeImage: false)
                    return [
                        "ok": true,
                        "payload": [
                            "method": "paste",
                            "pasteboard_changed": true,
                            "length": text.count,
                            "texts": after.map { formatTexts($0.texts, screenSize: cal.screen) } ?? [],
                        ] as [String: Any],
                    ]
                }
            }

            // 1. Zero-app-switch Custom Keyboard Extension (`AgentFlickKeyboard`):
            // Preferred for Japanese, Kanji, Emoji, spaces, newlines when requested or in `auto` mode.
            let hasNewline = text.contains("\n") || text.contains("\r")
            let wantKeyboardExt = requestedMethod == "keyboard_ext"
                || (requestedMethod == "auto" && (!pureASCII || hasNewline))
            if wantKeyboardExt {
                if let result = await keyboardExtensionInsert(
                    text: text,
                    clear: clear,
                    enter: enter,
                    session: session,
                    cal: cal
                ) {
                    return result
                }
                if requestedMethod == "keyboard_ext" {
                    return fail("AgentFlick キーボードが応答しませんでした。設定 → 一般 → キーボード → 新しいキーボードを追加 → AgentFlick → フルアクセスを許可 をオンにしてください")
                }
                // Automatic fallback to clipboard_hop when the custom keyboard extension isn't enabled yet
                // or the active field is a secure password input where iOS disables third-party keyboards.
                var fallback = await clipboardHopPaste(
                    text: text,
                    clear: clear,
                    enter: enter,
                    refocus: refocus,
                    session: session,
                    cal: cal
                )
                if var payload = fallback["payload"] as? [String: Any] {
                    payload["fallback_from"] = "keyboard_ext"
                    fallback["payload"] = payload
                }
                return fallback
            }

            // 2. Explicit clipboard_hop / paste fallback:
            // briefly foreground Adv Pilot to write UIPasteboard cleanly (iOS 27 ignores background writes),
            // swipe back to the previous app, refocus if needed, and paste with hardware Cmd+V.
            let wantClipboardHop = requestedMethod == "clipboard_hop"
                || requestedMethod == "paste"
            if wantClipboardHop {
                return await clipboardHopPaste(
                    text: text,
                    clear: clear,
                    enter: enter,
                    refocus: refocus,
                    session: session,
                    cal: cal
                )
            }

            if clear {
                try await session.link.send("key cmd+a")
                await session.clock.sleep(0.08)
                try await session.link.send("key backspace")
                await session.clock.sleep(0.08)
            }

            var usedMethod = "hid"
            var switchedKeyboard = false
            var romajiLog = [String]()

            if requestedMethod == "hid", pureASCII {
                let switched = try await typeASCIISegment(text, session: session)
                switchedKeyboard = switchedKeyboard || switched
                usedMethod = "hid"
            } else if requestedMethod == "romaji", pureASCII {
                // Caller explicitly passed raw romaji to feed into Japanese IME.
                let switched = try await typeJapaneseSegment(
                    romaji: text,
                    needsConvert: convert,
                    commit: commit,
                    session: session
                )
                switchedKeyboard = switchedKeyboard || switched
                romajiLog.append(text)
                usedMethod = "romaji"
            } else {
                let segments = JapaneseRomaji.segments(of: text)
                guard !segments.isEmpty else {
                    return fail("no typeable characters in text (use method='clipboard_hop' for emoji/Unicode)")
                }
                for seg in segments {
                    switch seg {
                    case .newline:
                        try await session.link.send("key enter")
                        await session.clock.sleep(0.15)
                    case .ascii(let str):
                        let switched = try await typeASCIISegment(str, session: session)
                        switchedKeyboard = switchedKeyboard || switched
                    case .japanese(_, _, let romaji, let needsConvert):
                        usedMethod = "romaji"
                        romajiLog.append(romaji)
                        let switched = try await typeJapaneseSegment(
                            romaji: romaji,
                            needsConvert: convert && needsConvert,
                            commit: commit,
                            session: session
                        )
                        switchedKeyboard = switchedKeyboard || switched
                    }
                }
            }

            if enter {
                await session.clock.sleep(0.15)
                try await session.link.send("key enter")
            }
            await session.clock.sleep(0.45)
            let after = await session.screen.captureSnapshot(includeImage: false)
            var payload: [String: Any] = [
                "method": usedMethod,
                "switched_keyboard": switchedKeyboard,
                "committed": commit,
                "length": text.count,
                "texts": after.map { formatTexts($0.texts, screenSize: cal.screen) } ?? [],
            ]
            if !romajiLog.isEmpty {
                payload["romaji"] = romajiLog.joined(separator: " ")
            }
            return ["ok": true, "payload": payload]
        } catch {
            return fail("type failed: \(error.localizedDescription)")
        }
    }

    /// Inserts exact UTF-8 (Japanese, Kanji, spaces, emoji, newlines) with ZERO app switching by
    /// queuing the text on our loopback bridge (`127.0.0.1:47821`) and briefly flipping to the
    /// `AgentFlick` custom keyboard extension via `Ctrl+Space`. The extension calls
    /// `textDocumentProxy.insertText(...)`, sends `/ack`, and flips right back to the user's normal keyboard.
    private func keyboardExtensionInsert(
        text: String,
        clear: Bool,
        enter: Bool,
        session: PilotSession,
        cal: PointerCalibration
    ) async -> [String: Any]? {
        do {
            if clear {
                try await session.link.send("key cmd+a")
                await session.clock.sleep(0.08)
                try await session.link.send("key backspace")
                await session.clock.sleep(0.08)
            }

            let request = KeyboardTypeRequest(text: text, returnToPrevious: true)
            session.keyboard.enqueue(request)
            defer { session.keyboard.clear(id: request.id) }

            let ackTask = Task { await session.keyboard.waitForAck(id: request.id, timeout: 6.5) }
            defer { ackTask.cancel() }

            var cycles = 0

            // Wait briefly in case AgentFlick keyboard is already active on screen.
            for _ in 0..<5 {
                if session.keyboard.isClaimed(id: request.id) { break }
                await session.clock.sleep(0.05)
            }

            // Otherwise cycle iOS keyboards via hardware Ctrl+Space (stopping immediately once claimed).
            while !session.keyboard.isClaimed(id: request.id), cycles < 5 {
                try await session.link.send("key ctrl+space")
                cycles += 1
                for _ in 0..<11 {
                    if session.keyboard.isClaimed(id: request.id) { break }
                    await session.clock.sleep(0.05)
                }
            }

            guard session.keyboard.isClaimed(id: request.id) else {
                return nil
            }
            guard let ack = await ackTask.value, ack.ok else {
                return nil
            }

            // Give the keyboard extension a moment to finish `advanceToNextInputMode()`.
            await session.clock.sleep(0.25)
            if enter {
                try await session.link.send("key enter")
                await session.clock.sleep(0.25)
            }
            let afterSnap = await session.screen.captureSnapshot(includeImage: false)
            return [
                "ok": true,
                "payload": [
                    "method": "keyboard_ext",
                    "app_switched": false,
                    "cycles": cycles,
                    "switched_back": true,
                    "committed": true,
                    "length": ack.insertedLength,
                    "texts": afterSnap.map { formatTexts($0.texts, screenSize: cal.screen) } ?? [],
                ] as [String: Any],
            ]
        } catch {
            return nil
        }
    }

    /// Copies exact UTF-8 (Japanese, Kanji, spaces, emoji, newlines) by briefly bringing Adv Pilot
    /// to the foreground (iOS 27 blocks background UIPasteboard writes), returning straight to the
    /// previous app via bottom home-bar swipe, restoring cursor focus if needed, and pressing Cmd+V.
    private func clipboardHopPaste(
        text: String,
        clear: Bool,
        enter: Bool,
        refocus: Bool,
        session: PilotSession,
        cal: PointerCalibration
    ) async -> [String: Any] {
        // 1. Bring Adv Pilot to foreground if currently in background.
        if UIApplication.shared.applicationState != .active {
            defer { session.screen.want([]) }
            let executor = PlanExecutor(
                hands: session.link, eyes: session.screen, clock: session.clock,
                calibration: cal, policy: SafetyPolicy(allowTyping: true)
            )
            _ = await executor.run(PilotPlan(steps: [.open(names: ["Adv Pilot"])]), deadline: session.clock.now + 30)
            let waitEnd = session.clock.now + 4.0
            while UIApplication.shared.applicationState != .active, session.clock.now < waitEnd {
                await session.clock.sleep(0.1)
            }
        }
        guard UIApplication.shared.applicationState == .active else {
            return fail("clipboard_hop could not foreground Adv Pilot to copy text")
        }

        // 2. Write exact UTF-8 string to iOS clipboard while foregrounded.
        UIPasteboard.general.string = text
        let copied = UIPasteboard.general.string == text
        guard copied else {
            return fail("clipboard_hop failed to write UIPasteboard even in foreground")
        }
        await session.clock.sleep(0.15)

        // 3. Return directly to the previous app (immediately to the left in iOS App Switcher).
        let returned = await returnToPreviousApp(session: session, cal: cal)
        guard returned else {
            return fail("copied text to clipboard, but could not swipe back to previous app; open the app and call phone.key('cmd+v')")
        }
        await session.clock.sleep(0.5)

        do {
            var refocused = false
            var allowedPaste = false

            if clear {
                if refocus, let pt = lastTapPoint {
                    try await tapPointRaw(pt, session: session, cal: cal)
                    refocused = true
                    await session.clock.sleep(0.35)
                }
                try await session.link.send("key cmd+a")
                await session.clock.sleep(0.08)
                try await session.link.send("key backspace")
                await session.clock.sleep(0.1)
            }

            let beforeSnap = await session.screen.captureSnapshot(includeImage: false)
            let beforeTexts = Set((beforeSnap?.texts ?? []).map { ScreenText.fold($0.text) })

            // 4. First paste attempt (works immediately if the app preserved text focus).
            try await session.link.send("key cmd+v")
            await session.clock.sleep(0.5)
            var afterSnap = await session.screen.captureSnapshot(includeImage: false)

            // Auto-accept iOS "Allow Paste" / "ペーストを許可" banner if shown.
            if let snap = afterSnap, await tapAllowPasteIfPresent(in: snap, session: session, cal: cal) {
                allowedPaste = true
                await session.clock.sleep(0.5)
                afterSnap = await session.screen.captureSnapshot(includeImage: false)
            }

            // 5. If nothing changed and we know where the text field was tapped, tap it to refocus and paste again.
            let changedAfterFirst = didScreenChange(before: beforeSnap, beforeTexts: beforeTexts, after: afterSnap)
            if !changedAfterFirst, refocus, !refocused, let pt = lastTapPoint {
                try await tapPointRaw(pt, session: session, cal: cal)
                refocused = true
                await session.clock.sleep(0.45)
                try await session.link.send("key cmd+v")
                await session.clock.sleep(0.5)
                afterSnap = await session.screen.captureSnapshot(includeImage: false)
                if let snap = afterSnap, await tapAllowPasteIfPresent(in: snap, session: session, cal: cal) {
                    allowedPaste = true
                    await session.clock.sleep(0.5)
                    afterSnap = await session.screen.captureSnapshot(includeImage: false)
                }
            }

            if enter {
                await session.clock.sleep(0.15)
                try await session.link.send("key enter")
                await session.clock.sleep(0.45)
                afterSnap = await session.screen.captureSnapshot(includeImage: false)
            }

            return [
                "ok": true,
                "payload": [
                    "method": "clipboard_hop",
                    "pasteboard_changed": true,
                    "returned_to_app": true,
                    "refocused": refocused,
                    "allowed_paste": allowedPaste,
                    "committed": true,
                    "length": text.count,
                    "texts": afterSnap.map { formatTexts($0.texts, screenSize: cal.screen) } ?? [],
                ] as [String: Any],
            ]
        } catch {
            try? await session.link.send("reset")
            return fail("clipboard_hop paste failed: \(error.localizedDescription)")
        }
    }

    /// Switches from Adv Pilot straight back to the previous app via iPhone's bottom home-bar swipe.
    private func returnToPreviousApp(session: PilotSession, cal: PointerCalibration) async -> Bool {
        let size = cal.screen
        let attempts: [(startX: Double, fractionW: Double, speed: Int, gainMul: Double)] = [
            (0.24, 0.62, 20, 1.25),
            (0.16, 0.72, 35, 1.9),
        ]
        for a in attempts {
            do {
                try await session.link.send("reset")
                _ = try await park(at: CGPoint(x: size.width * a.startX, y: size.height), session: session, cal: cal)
                try await session.link.send("move 0 90 \(PointerCalibration.speed)")
                let units = max(120, Int((size.width * a.fractionW) / (max(0.2, cal.gainX) * a.gainMul)))
                try await session.link.send("flick \(units) 0 \(a.speed)")
                try await session.link.send("home down")
            } catch {
                continue
            }
            let deadline = session.clock.now + 2.2
            while session.clock.now < deadline {
                if UIApplication.shared.applicationState != .active { return true }
                await session.clock.sleep(0.1)
            }
        }
        return UIApplication.shared.applicationState != .active
    }

    private func tapPointRaw(_ goal: CGPoint, session: PilotSession, cal: PointerCalibration) async throws {
        try await session.link.send("reset")
        _ = try await movePointer(to: goal, session: session, cal: cal)
        try await session.link.send("click")
        await session.clock.sleep(0.2)
        try await session.link.send("home down")
    }

    private func tapAllowPasteIfPresent(in snap: ScreenFeed.Snapshot, session: PilotSession, cal: PointerCalibration) async -> Bool {
        let targets: Set<String> = ["allow paste", "ペーストを許可"]
        guard let hit = snap.texts.first(where: { targets.contains(ScreenText.fold($0.text)) }) else {
            return false
        }
        let goal = CGPoint(x: hit.rect.midX * cal.screen.width, y: hit.rect.midY * cal.screen.height)
        do {
            try await tapPointRaw(goal, session: session, cal: cal)
            return true
        } catch {
            return false
        }
    }

    private func didScreenChange(before: ScreenFeed.Snapshot?, beforeTexts: Set<String>, after: ScreenFeed.Snapshot?) -> Bool {
        guard let after else { return false }
        let afterTexts = Set(after.texts.map { ScreenText.fold($0.text) })
        if !afterTexts.subtracting(beforeTexts).isEmpty { return true }
        if let bg = before?.grid, let ag = after.grid {
            return ScreenRules.changed(bg, ag) > 0.004
        }
        return false
    }

    /// Sends ASCII text via Cardputer HID. Because Cardputer's `ble_link.cpp` calls `v.trim()` on every
    /// BLE line, leading/trailing spaces are sent as explicit `key space` commands so no space is lost.
    private func sendTypeChunked(_ ascii: String, session: PilotSession) async throws {
        var idx = ascii.startIndex
        while idx < ascii.endIndex {
            if ascii[idx] == " " {
                try await session.link.send("key space")
                idx = ascii.index(after: idx)
                if idx < ascii.endIndex { await session.clock.sleep(0.05) }
                continue
            }
            var end = ascii.index(idx, offsetBy: 36, limitedBy: ascii.endIndex) ?? ascii.endIndex
            // Avoid ending a `type` chunk on a space (which Cardputer's `v.trim()` would strip).
            while end > idx, ascii[ascii.index(before: end)] == " " {
                end = ascii.index(before: end)
            }
            let chunk = String(ascii[idx..<end])
            if !chunk.isEmpty {
                try await session.link.send("type \(chunk)")
            }
            idx = end
            if idx < ascii.endIndex { await session.clock.sleep(0.06) }
        }
    }

    /// Types ASCII text via Cardputer HID. If iOS hardware keyboard was left in Japanese Romaji mode
    /// (causing kana instead of ASCII to appear), cancels the composition with Esc, toggles language
    /// via Ctrl+Space, and retypes cleanly.
    private func typeASCIISegment(_ str: String, session: PilotSession) async throws -> Bool {
        let letters = str.filter { $0.isASCII && $0.isLetter }
        guard letters.count >= 2 else {
            try await sendTypeChunked(str, session: session)
            await session.clock.sleep(0.12)
            return false
        }
        let beforeSnap = await session.screen.captureSnapshot(includeImage: false)
        let beforeFolded = Set((beforeSnap?.texts ?? []).map { ScreenText.fold($0.text) })
        let probe = String(ScreenText.fold(str).prefix(8))

        var switched = false
        for attempt in 0..<3 {
            try await sendTypeChunked(str, session: session)
            await session.clock.sleep(0.25)
            let afterSnap = await session.screen.captureSnapshot(includeImage: false)
            let afterRaw = (afterSnap?.texts ?? []).map(\.text)
            let afterFolded = afterRaw.map(ScreenText.fold)
            if afterFolded.contains(where: { $0.contains(probe) }) {
                return switched
            }
            let newJapanese = zip(afterRaw, afterFolded).contains { raw, folded in
                !beforeFolded.contains(folded) && JapaneseRomaji.containsJapanese(raw)
            }
            guard newJapanese, attempt < 2 else { return switched }
            // Cancel the uncommitted Japanese IME composition and toggle hardware keyboard language.
            try await session.link.send("key esc")
            await session.clock.sleep(0.15)
            try await session.link.send("key ctrl+space")
            await session.clock.sleep(0.35)
            switched = true
        }
        return switched
    }

    /// Types Japanese text as ASCII romaji into iOS's hardware Japanese Romaji IME.
    /// If the hardware keyboard is currently in English mode (raw romaji appears verbatim on screen),
    /// erases just those characters, switches keyboard language via Ctrl+Space, and retypes.
    private func typeJapaneseSegment(
        romaji: String,
        needsConvert: Bool,
        commit: Bool,
        session: PilotSession
    ) async throws -> Bool {
        let beforeSnap = await session.screen.captureSnapshot(includeImage: false)
        let beforeFolded = Set((beforeSnap?.texts ?? []).map { ScreenText.fold($0.text) })
        let probeLetters = String(romaji.filter { $0.isASCII && $0.isLetter }.lowercased().prefix(8))

        var switched = false
        for attempt in 0..<3 {
            try await sendTypeChunked(romaji, session: session)
            await session.clock.sleep(0.25)
            guard probeLetters.count >= 2, attempt < 2 else { break }
            let afterSnap = await session.screen.captureSnapshot(includeImage: false)
            let afterFolded = (afterSnap?.texts ?? []).map { ScreenText.fold($0.text) }
            let rawEnglishAppeared = afterFolded.contains { text in
                !beforeFolded.contains(text) && text.contains(probeLetters)
            }
            if !rawEnglishAppeared { break }
            // Erase only the characters we just typed, toggle hardware keyboard language, and retry.
            for _ in 0..<romaji.count {
                try await session.link.send("key backspace")
            }
            await session.clock.sleep(0.12)
            try await session.link.send("key ctrl+space")
            await session.clock.sleep(0.35)
            switched = true
        }

        if needsConvert {
            try await session.link.send("key space")
            await session.clock.sleep(0.28)
        }
        if commit {
            try await session.link.send("key enter")
            await session.clock.sleep(0.22)
        }
        return switched
    }

    private func pressKey(_ session: PilotSession, cal: PointerCalibration, params: [String: Any]) async -> [String: Any] {
        guard let key = params["key"] as? String, !key.isEmpty,
              !key.unicodeScalars.contains(where: { $0.value < 0x21 || $0.value == 0x7F }) else {
            return fail("phone.key requires a valid key name (e.g. enter, backspace, cmd+v)")
        }
        do {
            try await session.link.send("key \(key)")
            await session.clock.sleep(0.4)
            let after = await session.screen.captureSnapshot(includeImage: false)
            return [
                "ok": true,
                "payload": [
                    "key": key,
                    "texts": after.map { formatTexts($0.texts, screenSize: cal.screen) } ?? [],
                ] as [String: Any],
            ]
        } catch {
            return fail("key failed: \(error.localizedDescription)")
        }
    }

    private func swipe(_ session: PilotSession, cal: PointerCalibration, params: [String: Any]) async -> [String: Any] {
        let size = cal.screen
        let speed = max(1, min(40, (params["speed"] as? NSNumber)?.intValue ?? 12))
        let start: CGPoint
        let end: CGPoint

        if let dir = (params["direction"] as? String)?.lowercased() {
            switch dir {
            case "down":
                // Scroll down the list (finger drags up)
                start = CGPoint(x: size.width * 0.5, y: size.height * 0.68)
                end = CGPoint(x: size.width * 0.5, y: size.height * 0.32)
            case "up":
                // Scroll up the list (finger drags down)
                start = CGPoint(x: size.width * 0.5, y: size.height * 0.32)
                end = CGPoint(x: size.width * 0.5, y: size.height * 0.68)
            case "left":
                start = CGPoint(x: size.width * 0.8, y: size.height * 0.5)
                end = CGPoint(x: size.width * 0.2, y: size.height * 0.5)
            case "right":
                start = CGPoint(x: size.width * 0.2, y: size.height * 0.5)
                end = CGPoint(x: size.width * 0.8, y: size.height * 0.5)
            default:
                return fail("unknown direction: \(dir) (use down, up, left, right)")
            }
        } else if let fx = params["from_x"] as? NSNumber, let fy = params["from_y"] as? NSNumber,
                  let tx = params["to_x"] as? NSNumber, let ty = params["to_y"] as? NSNumber {
            start = CGPoint(x: max(2, min(size.width - 2, fx.doubleValue)), y: max(2, min(size.height - 2, fy.doubleValue)))
            end = CGPoint(x: max(2, min(size.width - 2, tx.doubleValue)), y: max(2, min(size.height - 2, ty.doubleValue)))
        } else {
            return fail("phone.swipe requires direction or from_x/from_y/to_x/to_y")
        }

        let dx = max(-1500, min(1500, Int(((end.x - start.x) / max(0.2, cal.gainX)).rounded())))
        let dy = max(-1500, min(1500, Int(((end.y - start.y) / max(0.2, cal.gainY)).rounded())))
        do {
            try await session.link.send("reset")
            _ = try await park(at: start, session: session, cal: cal)
            try await session.link.send("flick \(dx) \(dy) \(speed)")
            try await session.link.send("home down")
            await session.clock.sleep(0.8)
            let after = await session.screen.captureSnapshot(includeImage: false)
            return [
                "ok": true,
                "payload": [
                    "texts": after.map { formatTexts($0.texts, screenSize: size) } ?? [],
                ],
            ]
        } catch {
            try? await session.link.send("reset")
            return fail("swipe failed: \(error.localizedDescription)")
        }
    }

    private func goHome(_ session: PilotSession, cal: PointerCalibration) async -> [String: Any] {
        defer { session.screen.want([]) }
        let executor = PlanExecutor(hands: session.link, eyes: session.screen, clock: session.clock,
                                    calibration: cal, policy: SafetyPolicy(allowTyping: true))
        let report = await executor.run(PilotPlan(steps: [.home]), deadline: session.clock.now + 20)
        let after = await session.screen.captureSnapshot(includeImage: false)
        return [
            "ok": report.outcome == .verified,
            "payload": [
                "outcome": report.outcome.rawValue,
                "reason": report.reason.rawValue,
                "texts": after.map { formatTexts($0.texts, screenSize: cal.screen) } ?? [],
            ] as [String: Any],
        ]
    }

    private func goBack(_ session: PilotSession, cal: PointerCalibration) async -> [String: Any] {
        let size = cal.screen
        do {
            try await session.link.send("reset")
            _ = try await park(at: CGPoint(x: cal.home.x, y: size.height * 0.105), session: session, cal: cal)
            try await session.link.send("move -180 0 \(PointerCalibration.speed)")
            try await session.link.send("flick 300 0 20")
            try await session.link.send("home down")
            await session.clock.sleep(0.6)
            let after = await session.screen.captureSnapshot(includeImage: false)
            return [
                "ok": true,
                "payload": [
                    "texts": after.map { formatTexts($0.texts, screenSize: size) } ?? [],
                ],
            ]
        } catch {
            try? await session.link.send("reset")
            return fail("back failed: \(error.localizedDescription)")
        }
    }

    private func openApp(_ session: PilotSession, cal: PointerCalibration, params: [String: Any]) async -> [String: Any] {
        guard let name = (params["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return fail("phone.open requires app name")
        }
        let asciiQuery = name.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if !asciiQuery.isEmpty {
            defer { session.screen.want([]) }
            let executor = PlanExecutor(hands: session.link, eyes: session.screen, clock: session.clock,
                                        calibration: cal, policy: SafetyPolicy(allowTyping: true))
            let report = await executor.run(PilotPlan(steps: [.open(names: [name])]), deadline: session.clock.now + 35)
            await session.clock.sleep(0.6)
            let after = await session.screen.captureSnapshot(includeImage: false)
            if report.outcome == .verified {
                return [
                    "ok": true,
                    "payload": [
                        "opened": name,
                        "texts": after.map { formatTexts($0.texts, screenSize: cal.screen) } ?? [],
                    ] as [String: Any],
                ]
            }
            return [
                "ok": false,
                "error": "could not open \(name): \(report.reason.rawValue)",
            ]
        }
        // Non-ASCII app name: Home -> Spotlight -> Romaji IME typing -> Enter
        let homeRes = await goHome(session, cal: cal)
        guard (homeRes["ok"] as? Bool) == true else { return fail("could not reach Home Screen") }
        do {
            try await session.link.send("key cmd+space")
            await session.clock.sleep(0.8)
            let romaji = JapaneseRomaji.toRomaji(name)
            guard !romaji.isEmpty else { return fail("cannot convert app name to romaji: \(name)") }
            _ = try await typeJapaneseSegment(
                romaji: romaji,
                needsConvert: JapaneseRomaji.needsConversion(name),
                commit: true,
                session: session
            )
            await session.clock.sleep(0.6)
            try await session.link.send("key enter")
            await session.clock.sleep(1.4)
            let after = await session.screen.captureSnapshot(includeImage: false)
            return [
                "ok": true,
                "payload": [
                    "opened": name,
                    "texts": after.map { formatTexts($0.texts, screenSize: cal.screen) } ?? [],
                ] as [String: Any],
            ]
        } catch {
            return fail("open \(name) failed: \(error.localizedDescription)")
        }
    }

    private func runPlan(_ session: PilotSession, params: [String: Any]) async -> [String: Any] {
        guard let planText = params["plan"] as? String else { return fail("phone.run requires plan") }
        let plan: PilotPlan
        do { plan = try PlanText.parse(planText) } catch { return fail("invalid plan: \(error)") }
        let report = await session.execute(plan, source: "Muse", limit: 110)
        return [
            "ok": report.outcome == .verified,
            "payload": [
                "outcome": report.outcome.rawValue,
                "reason": report.reason.rawValue,
                "failed_step": report.failedStep as Any,
            ] as [String: Any],
        ]
    }

    // MARK: - Helpers

    private func screenSize(_ session: PilotSession) -> CGSize {
        if let screen = session.calibration?.screen { return screen }
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            return scene.screen.bounds.size
        }
        return CGSize(width: 390, height: 844)
    }

    private func formatTexts(_ items: [ScreenFeed.TextItem], screenSize size: CGSize) -> [[String: Any]] {
        items
            .sorted { a, b in
                if abs(a.rect.midY - b.rect.midY) > 0.015 { return a.rect.midY < b.rect.midY }
                return a.rect.midX < b.rect.midX
            }
            .map { item in
                [
                    "text": item.text,
                    "x": Int((item.rect.midX * size.width).rounded()),
                    "y": Int((item.rect.midY * size.height).rounded()),
                    "w": Int((item.rect.width * size.width).rounded()),
                    "h": Int((item.rect.height * size.height).rounded()),
                ]
            }
    }

    private func fail(_ message: String) -> [String: Any] {
        ["ok": false, "error": message]
    }
}
#endif
