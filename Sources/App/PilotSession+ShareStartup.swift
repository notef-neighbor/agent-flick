#if !LAB_PAD
import UIKit

extension PilotSession {
    var startupCalibration: PointerCalibration? {
        guard !Task.isCancelled, talker.automaticStartup, talker.live, link.hid, link.paired,
              UIApplication.shared.isProtectedDataAvailable, ShareStartup.Layout.current != nil else { return nil }
        return savedCalibration()
    }

    var pickerPoint: CGPoint? {
        guard startupCalibration != nil, let layout = ShareStartup.Layout.current else { return nil }
        return layout.registeredPoint
    }

    private var inactive: Bool { UIApplication.shared.applicationState == .inactive }
    private var active: Bool { UIApplication.shared.applicationState == .active }

    var pickerState: ShareStartup.Picker {
        ShareStartup.picker(awaiting: screen.selectionPending, foregroundInactive: inactive, pickerActive: screen.awaitingSelection)
    }

    func presentPicker(at point: CGPoint?) async -> String? {
        screen.start()
        let began = clock.now
        // The picker has no presentation callback. Allow one second for the app to become inactive.
        while screen.selectionPending && active && clock.now - began < 1 && !Task.isCancelled {
            await clock.sleep(0.05)
        }
        guard !Task.isCancelled else { return nil }
        if let point, pickerState == .presented {
            return await acceptDisplay(at: point, began: began)
        }
        return nil
    }

    private func acceptDisplay(at point: CGPoint, began: Double) async -> String? {
        // Allow 1.2 s to settle. Abandon stale input after 4 s even if BLE resumes.
        func pending() -> Bool { inactive && pickerPoint == point && screen.awaitingSelection && !screen.isSharing && clock.now - began < 4 }
        for _ in 0..<12 {
            guard pending(), !Task.isCancelled else { IntentTrace.note("picker refused"); return "自動操作の条件が変わりました" }
            await clock.sleep(0.1)
        }
        let sent = await talker.withStartupInput { await self.stroke(point, while: pending, finish: "click") }
        IntentTrace.note("picker click=\(sent)")
        // Give the picker up to 3.5 s to acknowledge the click before asking for a manual tap.
        let deadline = clock.now + 3.5
        while sent && screen.awaitingSelection && !Task.isCancelled && clock.now < deadline { await clock.sleep(0.1) }
        // A learned point that misses would miss on every cold press; the next manual consent learns it again.
        if sent, !Task.isCancelled,
           ShareStartup.clickMissed(awaiting: screen.awaitingSelection, choosing: screen.choosing, sharing: screen.isSharing) {
            ShareStartup.Layout.current?.forget()
        }
        return sent ? "共有開始の応答がありません" : "Cardputer で押せませんでした"
    }

    func closeDisplaySheet(manualLayout: ShareStartup.Layout?) async {
        guard inactive, let cal = startupCalibration, let layout = ShareStartup.Layout.current else { return }
        let labels = ["stop sharing", "共有を停止", layout.measurement?.stop.lowercased()].compactMap { $0 }
        func observation() async -> (outside: CGPoint, stop: CGPoint, stamp: Double)? {
            guard inactive, screen.isSharing, let snap = await screen.captureSnapshot(includeImage: false, timeout: 1) else { return nil }
            let matches = snap.texts.filter { labels.contains($0.text.lowercased()) }
            guard matches.count == 1, let rect = matches.first?.rect else { return nil }
            let stop = CGPoint(x: rect.midX, y: rect.midY)
            guard let outside = ShareStartup.backdrop(screen: cal.screen, stop: stop) else { return nil }
            return (outside, stop, snap.frameAt)
        }
        await clock.sleep(0.7)
        guard let first = await observation() else { IntentTrace.note("sheet not recognized"); return }
        func confirm() async -> Bool {
            guard let next = await observation(), next.outside == first.outside,
                  inactive, screen.isSharing, startupCalibration == cal, ShareStartup.Layout.current == layout else { return false }
            if manualLayout == layout, next.stamp > first.stamp {
                layout.remember(first: first.stop, second: next.stop)
            }
            return true
        }
        let sent = await talker.withStartupInput {
            await self.stroke(first.outside, while: { self.inactive && self.screen.isSharing },
                              confirm: confirm, finish: "click")
        }
        for _ in 0..<20 where sent && inactive && !Task.isCancelled { await clock.sleep(0.1) }
        IntentTrace.note("sheet click=\(sent) active=\(active)")
    }

    private func stroke(_ point: CGPoint, while valid: () -> Bool, confirm: () async -> Bool = { true },
                        finish: String) async -> Bool {
        guard let cal = startupCalibration, let layout = ShareStartup.Layout.current else { return false }
        let path = PointerMath.approach(to: point, cal)
        var steps = ["reset", path.fromHomeDown ? "home down" : "home"]
        if path.dx != 0 { steps.append("move \(path.dx) 0 \(PointerCalibration.speed)") }
        if path.dy != 0 { steps.append("move 0 \(path.dy) \(PointerCalibration.speed)") }
        do {
            for step in steps {
                guard valid(), startupCalibration == cal, ShareStartup.Layout.current == layout else { return false }
                try await link.send(step)
            }
            // 0.15 s for the last move to land before checking the screen and clicking.
            await clock.sleep(0.15)
            guard valid(), await confirm(), valid(), startupCalibration == cal, ShareStartup.Layout.current == layout else { return false }
            try await link.send(finish)
            return true
        } catch { IntentTrace.note("startup input failed"); return false }
    }
}
#endif
