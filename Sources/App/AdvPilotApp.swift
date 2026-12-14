#if !LAB_PAD
import SwiftUI

@main
@MainActor
struct AdvPilotApp: App {
    @StateObject private var session = PilotSession.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainView(session: session)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { session.movedToBackground() }
                    if phase == .active { session.cameToFront() }
                }
                .task { Autorun.begin(session) }
        }
    }
}

/// Lets a developer's Mac start a run on a debug build through launch environment variables, for device tests
/// without touching the phone. Results carry step numbers and reason codes only.
enum Autorun {
    @MainActor static func begin(_ session: PilotSession) {
        #if DEBUG
        guard let spec = ProcessInfo.processInfo.environment["ADVPILOT_AUTORUN"], !spec.isEmpty else { return }
        let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("autorun.txt")
        var lines = ["spec \(spec)"]
        func log(_ line: String) {
            lines.append(line)
            try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        log("started")
        session.allowTyping = ProcessInfo.processInfo.environment["ADVPILOT_ALLOW_TYPING"] != "0"
        Task { @MainActor in
            if spec == "measure-picker" {
                let result = await ShareStartup.Layout.measure(session)
                log(result)
                session.reportMeasurement(result)
                return
            }
            if spec == "pointer" {
                // Whether the board's moves reach the screen: picture changes after home and two moves, no calibration.
                session.link.find()
                for _ in 0..<150 where !session.link.hid { await session.clock.sleep(0.1) }
                log("board \(session.link.boardName) hid=\(session.link.hid)")
                session.screen.start()
                for _ in 0..<600 where !session.screen.isSharing { await session.clock.sleep(0.1) }
                log("sharing \(session.screen.isSharing)")
                session.screen.want(["adv pilot"])
                await session.clock.sleep(2)
                func frame() async -> ProbeLogic.Grid? {
                    await session.clock.sleep(0.6)
                    return await session.screen.reading(newerThan: session.clock.now, timeout: 2)?.grid
                }
                var previous = await frame()
                for (i, command) in ["home", "move 135 0 9", "move 0 270 9", "home down", "move 180 -180 9"].enumerated() {
                    do { try await session.link.send(command) } catch { log("send \(command) failed: \(error.localizedDescription)") }
                    let now = await frame()
                    if let a = previous, let b = now {
                        log(String(format: "step %d %@: picture changed %.4f", i, command, ScreenRules.changed(a, b, band: 0...1)))
                    } else {
                        log("step \(i) \(command): no frame")
                    }
                    previous = now
                }
                await session.screen.stop()
                log("DONE")
                return
            }
            if spec == "talkfile" {
                let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                guard let data = try? Data(contentsOf: caches.appendingPathComponent("talk.pcm")) else { log("no talk.pcm"); log("DONE"); return }
                let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
                log("samples \(samples.count)")
                log("outcome \(await session.talker.debugTurn(samples))")
                log("DONE")
                return
            }
            if spec == "wait" {
                session.waitSeconds = 0
                session.prepareAndWait()
                return
            }
            guard spec.hasPrefix("plan:") else {
                session.prepareOnly()
                while session.busy { await session.clock.sleep(0.2) }
                log(session.calibration.map { "calibration home=(\(Int($0.home.x)),\(Int($0.home.y))) down=(\(Int($0.homeDown.x)),\(Int($0.homeDown.y))) gain=(\(String(format: "%.3f", $0.gainX)),\(String(format: "%.3f", $0.gainY)))" } ?? "calibration none")
                log("note \(session.note)")
                log("board \(session.link.boardName) hid=\(session.link.hid)")
                log("DONE")
                return
            }
            do {
                let plan = try PlanText.parse(String(spec.dropFirst(5)))
                let before = session.history.count
                session.runLocally(plan)
                while session.busy { await session.clock.sleep(0.2) }
                if session.history.count > before, let record = session.history.first {
                    log("outcome \(record.report.outcome.rawValue) reason \(record.report.reason.rawValue) failedStep \(record.report.failedStep.map(String.init) ?? "-")")
                    for step in record.report.steps { log("step \(step.index) \(step.reason.rawValue) \(String(format: "%.1f", step.seconds))s") }
                } else {
                    log("outcome none")
                }
                for line in session.trace { log("trace \(line)") }
                log("note \(session.note)")
            } catch {
                log("plan-error \(error)")
            }
            log("DONE")
        }
        #endif
    }
}
#endif
