#if !LAB_PAD
import Combine
import SwiftUI
import UIKit

/// The one owner of "what is Adv Pilot doing now": bringing the Cardputer and the capture up, waiting for an
/// instruction, running a plan. Everything that may send input goes through here, one at a time.
@MainActor
final class PilotSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        case preparing(String)
        case ready
        case waiting
        case running(String)
    }

    struct Record: Identifiable {
        let id = UUID()
        let at: Date
        let source: String
        let plan: PilotPlan
        let report: RunReport
    }

    /// The instruction the paired bridge has always sent for the battery screen; it maps to a plan kept on the phone.
    static let batteryGoal = "Show the Battery screen in iPhone Settings. Do not change settings."
    static let batteryPlan = PilotPlan(steps: [
        .open(names: ["Settings", "設定"]),
        .tap(labels: ["Battery", "バッテリー"]),
        .see(labels: ["Low Power Mode", "View All Battery Usage", "低電力モード", "バッテリーの状態"]),
    ])

    let link = AdvLink()
    let screen = ScreenFeed()
    let bridge = RelayBridge()
    let muse = MuseBridge()
    let keyboard = KeyboardBridgeServer()
    /// "話しかける": the one-button voice turn with Muse (TalkController.swift).
    private(set) lazy var talker = TalkController(session: self)
    private(set) lazy var bubble = AgentBubble(session: self, talker: talker)
    /// The session of the running app, for a shortcut that runs while Adv Pilot is in the background.
    static weak var current: PilotSession?
    // An audio intent can run before SwiftUI creates a scene.
    static let shared = PilotSession()
    let clock = HostClock()
    @Published private(set) var phase = Phase.idle
    @Published private(set) var note = "「準備して待機する」を押すと、Cardputer への接続・画面収録・ポインタの調整を順に行います"
    @Published private(set) var calibration: PointerCalibration?
    @Published private(set) var history = [Record]()
    @Published private(set) var waitEnds: Date?
    @Published var allowTyping = true
    /// 0 = until stopped by hand.
    @Published var waitSeconds = 0
    @Published var listenToMuse = true
    @Published var listenToBridge = true
    @Published var listenToBoard = true
    /// Why the relay could not be asked for an instruction, while waiting; nil when the last poll went through.
    @Published private(set) var bridgeProblem: String?
    private var board = BoardQueue()
    /// Muse commands being carried out right now (each may move the pointer and read the screen).
    private var commandsAtWork = 0
    /// Around the pointer adjustment, which clicks all over the screen: anything floating over it (the agent's
    /// window) has to step aside and may come back after.
    var pointerWorkBegins: (() async -> Void)?
    var pointerWorkEnds: (() async -> Void)?
    /// Answers owed to the Cardputer. Its link carries one command at a time and a plan's commands must not find it
    /// taken, so an answer goes out when nothing else is using the link.
    private var owed = [String]()
    private var answering: Task<Void, Never>?
    private let calibrator = PointerCalibrator()
    private lazy var controller = PhoneController(session: self)
    /// Stage notes of the last run (no screen text), for the diagnostics view and device tests.
    private(set) var trace = [String]()
    private var work: Task<Void, Never>?
    /// What was stopped last, until it has let go of the Cardputer and the capture.
    private var ending: Task<Void, Never>?
    private var current: UUID?
    private var leftTheFront = false
    private var executor: PlanExecutor?
    private var watchers = Set<AnyCancellable>()

    init() {
        defer { Self.current = self }
        IntentTrace.note("session started")
        // The board repeats its state every two seconds; only a connection or a capture that was up and went away counts.
        link.$hid.removeDuplicates().dropFirst().sink { [weak self] connected in
            if !connected {
                IntentTrace.note("hid lost")
                self?.executor?.cancel()
                self?.dropBoardJobs()
            }
        }.store(in: &watchers)
        screen.$isSharing.removeDuplicates().dropFirst().sink { [weak self] sharing in
            IntentTrace.note("sharing=\(sharing)")
            if !sharing { self?.interrupted("画面収録が止まりました") }
        }.store(in: &watchers)
        link.onBoard = { [weak self] message in self?.received(message) }
        muse.onInvoke = { [weak self] command, params in
            guard let self else { return ["ok": false, "error": "session ended"] }
            if self.talker.automaticStartup { return ["ok": false] }
            if self.screen.isSharing, !self.link.hid || !self.link.paired, command != "device.health" { return ["ok": false] }
            self.note = "Muse 実行: \(command)"
            self.commandsAtWork += 1
            defer { self.commandsAtWork -= 1 }
            return await self.controller.handle(command: command, params: params)
        }
    }

    var busy: Bool { work != nil }
    /// The pointer is being found or moved by comparing screen frames: anything that moves on screen by itself, like
    /// the floating agent, has to hold still meanwhile.
    var screenInUse: Bool {
        if commandsAtWork > 0 || executor != nil { return true }
        switch phase {
        case .preparing, .running: return true
        case .idle, .ready, .waiting: return false
        }
    }
    private var readiness: ShareStartup.Readiness {
        .init(sharing: screen.isSharing, calibrated: calibration != nil, hid: link.hid, paired: link.paired)
    }
    var prepared: Bool { readiness.canControl }

    // MARK: Starting and stopping

    func prepareAndWait(shareFirst: Bool = false) { start(shareFirst: shareFirst) { await $0.waitForInstructions() } }
    func resumeForShortcut() { start(unseen: true) { await $0.waitForInstructions() } }
    func prepareOnly() { start { $0.phase = .ready; $0.note = "準備できました" } }
    func runLocally(_ plan: PilotPlan) {
        start { session in
            _ = await session.execute(plan, source: "この iPhone", limit: nil)
            guard !Task.isCancelled else { return }
            await session.settleAfterWork()
        }
    }

    /// Nothing is awaited any more: the capture may stay on only while Adv Pilot itself is on screen.
    private func settleAfterWork() async {
        if UIApplication.shared.applicationState == .active, readiness.canWait {
            phase = .ready
        } else {
            phase = .idle
            await screen.stop()
        }
    }
    func recalibrate() {
        guard work == nil else { return }
        calibration = nil
        UserDefaults.standard.removeObject(forKey: Self.savedCalibrationKey)
        prepareOnly()
    }

    #if DEBUG
    func reportMeasurement(_ result: String) { note = result }
    #endif

    private static let savedCalibrationKey = "pointerCalibration"

    func savedCalibration() -> PointerCalibration? {
        guard let screen = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.screen else { return nil }
        return SavedCalibration.decode(UserDefaults.standard.data(forKey: Self.savedCalibrationKey), screen: screen.bounds.size)
    }

    /// Preparation that needs nothing on screen, so it can run over another app: the screen sharing still runs and
    /// the pointer's calibration is known (only the app can ask for the sharing or measure the pointer).
    var canPrepareUnseen: Bool { screen.isSharing && (calibration ?? savedCalibration()) != nil }

    /// The in-app check that a click arrives where it is aimed: the pointer goes to the middle of `region` (points)
    /// and clicks once; `wasTapped` tells whether the region received it.
    func clickTest(region: CGRect, wasTapped: @escaping @MainActor () -> Bool) {
        start { session in
            defer { session.phase = session.readiness.canWait ? .ready : .idle; session.screen.measureColour(in: nil) }
            guard let calibration = session.calibration, UIApplication.shared.applicationState == .active else {
                session.note = "Adv Pilot を前面にしてからお試しください"; return
            }
            session.phase = .running("クリックテスト")
            let size = calibration.screen
            session.screen.measureColour(in: CGRect(x: region.minX / size.width, y: region.minY / size.height,
                                                    width: region.width / size.width, height: region.height / size.height))
            let way = PointerMath.approach(to: CGPoint(x: region.midX, y: region.midY), calibration)
            do {
                try await session.link.send(way.fromHomeDown ? "home down" : "home")
                if way.dx != 0 { try await session.link.send("move \(way.dx) 0 \(PointerCalibration.speed)") }
                if way.dy != 0 { try await session.link.send("move 0 \(way.dy) \(PointerCalibration.speed)") }
                await session.clock.sleep(0.2)
                guard UIApplication.shared.applicationState == .active else { session.note = "Adv Pilot が前面から外れたため中止しました"; return }
                let sentAt = session.clock.now
                try await session.link.send("click")
                var colourChanged = false
                for _ in 0..<25 {
                    await session.clock.sleep(0.1)
                    if let colour = session.screen.colour, colour.at > sentAt, colour.green > 0.5 { colourChanged = true }
                    if wasTapped(), colourChanged { break }
                }
                session.note = !wasTapped() ? "クリックがテスト領域に届きませんでした。ポインタを調整し直してください"
                    : colourChanged ? "成功: クリックが届き、画面収録でも赤→緑の変化を確認しました"
                    : "クリックは届きましたが、画面収録では色の変化を確認できませんでした"
            } catch {
                session.note = "Cardputer が応答しませんでした: \(error.localizedDescription)"
            }
        }
    }

    private func start(shareFirst: Bool = false, unseen: Bool = false, _ then: @escaping @MainActor (PilotSession) async -> Void) {
        guard work == nil else { return }
        let turn = UUID()
        current = turn
        let before = ending
        work = Task { [weak self] in
            await before?.value
            guard let self else { return }
            if !Task.isCancelled, await bringUp(shareFirst: shareFirst, unseen: unseen), !Task.isCancelled { await then(self) }
            // A stopped task may end after the next one has started; only the task whose turn it is clears the slot.
            if current == turn { work = nil }
        }
    }

    func stop(caller: StaticString = #function) {
        IntentTrace.note("stop by \(caller)")
        halt("停止しました")
    }

    /// Ends whatever is going on and leaves nothing behind that could act later: no capture, no relay that still
    /// believes the phone is waiting, no instruction in the queue.
    private func halt(_ text: String) {
        executor?.cancel()
        muse.disconnect()
        keyboard.stop()
        let stopped = work, earlier = ending
        work?.cancel(); work = nil
        waitEnds = nil
        dropBoardJobs()
        phase = .idle
        note = text
        ending = Task { [bridge, screen] in
            await earlier?.value
            await stopped?.value
            if bridge.connected { _ = try? await bridge.next(armed: false) }
            await screen.stop()
        }
    }

    /// Screen capture runs in the background only while an instruction is awaited or carried out.
    func movedToBackground() {
        leftTheFront = true
        if case .idle = phase { Task { await screen.stop() } }
        if case .ready = phase { phase = .idle; Task { await screen.stop() } }
    }

    /// Someone brought Adv Pilot back while a plan was at work elsewhere: the plan would go on clicking on this screen.
    func cameToFront() {
        guard leftTheFront, executor != nil else { return }
        executor?.cancel()
        note = "Adv Pilot が前面に戻ったため、実行中の手順を止めました"
    }

    private func interrupted(_ reason: String) {
        guard phase != .idle else { return }
        halt(reason)
    }

    // MARK: Bring-up

    private func bringUp(shareFirst: Bool, unseen: Bool) async -> Bool {
        if unseen && !canPrepareUnseen { return false }
        let startingShare = shareFirst && !screen.isSharing
        if startingShare {
            guard await requestSharing() else { return false }
        }
        if !link.hid || !link.paired {
            phase = .preparing("Cardputer に接続しています")
            link.find()
            guard await until(15, { self.link.hid && self.link.paired }) else {
                if startingShare { await screen.stop() }
                return fail("Cardputer に接続できません。電源と、iPhone の Bluetooth 設定での接続を確認してください")
            }
        }
        if !screen.isSharing {
            guard !unseen, await requestSharing() else { return false }
        }
        if calibration == nil { calibration = savedCalibration() }
        if calibration == nil {
            guard !unseen else { return false }
            phase = .preparing("シートを閉じて Adv Pilot に戻ると、ポインタの調整を始めます")
            // The system sheet floats over this app; clicks sent before it is gone would land on it.
            guard await until(60, { UIApplication.shared.applicationState == .active }),
                  await stays(0.8, { UIApplication.shared.applicationState == .active }) else {
                return fail("Adv Pilot が前面にないため、ポインタを調整できませんでした")
            }
            guard await calibratePointer() else { return false }
        }
        return !Task.isCancelled
    }

    private func requestSharing() async -> Bool {
        phase = .preparing("画面共有を準備しています")
        guard await until(5, { self.screen.mayAsk && UIApplication.shared.applicationState == .active }) else {
            return fail("Adv Pilot を開いてください")
        }
        let startup = talker.automaticStartup
        if startup && (!link.hid || !link.paired) {
            phase = .preparing("Cardputer に接続しています")
            link.find()
            // Bound the extra wait before offering manual consent if the board is offline.
            _ = await until(6, { self.link.hid && self.link.paired })
        }
        guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return fail("Adv Pilot を開いてください") }
        var reason: String?
        if startup {
            calibration = savedCalibration()
            let target = ShareStartup.Layout.current?.registeredPoint != nil
            switch ShareStartup.preflight(connected: link.hid && link.paired, calibrated: calibration != nil, target: target) {
            case .offline:
                guard calibration != nil else { return fail("調整には Cardputer の接続が必要です") }
                reason = "Cardputer 未接続"
            case .calibrate:
                talker.preparationHint("ポインタを調整中。画面に触れずにお待ちください")
                guard await calibratePointer() else { return false }
                if !target { reason = "この表示では位置が未登録です" }
            case .unmeasured: reason = "この表示では位置が未登録です"
            case .automatic: break
            }
        }
        guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return fail("Adv Pilot を開いてください") }
        let point = startup && reason == nil ? pickerPoint : nil
        phase = .preparing("画面共有を開始します。画面に触れずにお待ちください")
        let manualLayout = startup && point == nil ? ShareStartup.Layout.current : nil
        let outcome = await presentPicker(at: point)
        guard !Task.isCancelled else { return false }
        switch pickerState {
        case .missing:
            IntentTrace.note("picker missing")
            await screen.stop()
            return fail("共有の確認画面が開きませんでした。もう一度押してください")
        case .presented:
            let prefix = startup ? (reason ?? outcome ?? "自動操作の条件が変わりました") + "。" : ""
            let hint = prefix + "「画面全体を共有」をタップ" + (startup ? "。丸ボタンで中止" : "")
            phase = .preparing(hint)
            talker.preparationHint(hint)
        case .finished: break
        }
        // A selection callback can follow the foreground transition. Give it one second to arrive.
        var missingSince: Double?
        guard await until(90, {
            if !self.screen.choosing { return true }
            guard self.pickerState == .missing else { missingSince = nil; return false }
            if let missingSince { return self.clock.now - missingSince >= 1 }
            missingSince = self.clock.now
            return false
        }) else {
            await screen.stop()
            return fail("画面共有が始まりませんでした")
        }
        guard !Task.isCancelled else { return false }
        if pickerState == .missing {
            await screen.stop()
            return fail("共有の確認画面が閉じました。もう一度押してください")
        }
        if startup, screen.isSharing {
            phase = .preparing("「共有を停止」が残ったらシートの外をタップしてください")
            talker.preparationHint("共有中。シートが残ったら外をタップ")
            await closeDisplaySheet(manualLayout: manualLayout)
        }
        return screen.isSharing || fail(screen.message)
    }

    private func calibratePointer() async -> Bool {
        await pointerWorkBegins?()
        let adjusted = await talker.withStartupInput { await self.adjustPointer() }
        await pointerWorkEnds?()
        return adjusted && !Task.isCancelled
    }

    private func adjustPointer() async -> Bool {
        phase = .preparing("ポインタが画面に出ているか確かめています")
        guard await pointerShows() else {
            return fail("ポインタが画面に出ていません。iPhone では、マウスのポインタは AssistiveTouch がオンの時だけ動きます。設定 → アクセシビリティ → タッチ → AssistiveTouch をオンにしてから、もう一度押してください")
        }
        phase = .preparing("ポインタを調整しています")
        switch await calibrator.run(hands: link, clock: clock) {
        case .success(let found):
            calibration = found
            UserDefaults.standard.set(SavedCalibration.encode(found), forKey: Self.savedCalibrationKey)
        case .failure(.noClick): return fail("クリックが届きません。設定 → アクセシビリティ → タッチ → AssistiveTouch をオンにしてください（オフだとポインタが出ず、マウスの操作が iPhone に届きません）")
        case .failure(.notFrontmost): return fail("調整の途中で Adv Pilot が前面から外れました。もう一度お試しください")
        case .failure(.inputFailed): return fail("Cardputer が応答しませんでした")
        case .failure(.implausible): return fail("ポインタの動きを測れませんでした。画面に触れずにもう一度お試しください")
        }
        return true
    }

    private func fail(_ text: String) -> Bool {
        phase = .idle
        note = text
        return false
    }

    private func until(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = clock.now + seconds
        while !condition() {
            guard clock.now < end, !Task.isCancelled else { return false }
            await clock.sleep(0.1)
        }
        return true
    }

    private func stays(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = clock.now + seconds
        while clock.now < end {
            guard condition(), !Task.isCancelled else { return false }
            await clock.sleep(0.1)
        }
        return true
    }

    // MARK: Waiting for instructions

    private func waitForInstructions() async {
        dropBoardJobs()
        phase = .waiting
        waitEnds = waitSeconds > 0 ? Date().addingTimeInterval(Double(waitSeconds)) : nil
        note = "指示を待っています。AI に話しかけてください"
        keyboard.start()
        if listenToMuse, muse.paired { muse.connect() }
        var nextLookup: Double?
        while !Task.isCancelled, readiness.canWait, waitEnds.map({ $0 > Date() }) ?? true {
            guard prepared else {
                if nextLookup == nil { note = "画面共有中。Cardputer の再接続を待っています" }
                // A BLE scan gives up after 12 s. Retry only while still waiting for instructions.
                if nextLookup.map({ clock.now >= $0 }) ?? true {
                    link.find()
                    nextLookup = clock.now + 15
                }
                await clock.sleep(0.5)
                continue
            }
            if nextLookup != nil {
                nextLookup = nil
                note = "Cardputer に再接続しました。指示を待っています"
            }
            if listenToMuse, muse.paired, !muse.connected { muse.connect() }
            if talker.automaticStartup { await clock.sleep(0.1); continue }
            #if DEBUG
            if prepared, await handleDebugCommandIfPresent() {
                guard !Task.isCancelled else { return }
                phase = .waiting
                continue
            }
            #endif
            if let job = board.start() {
                await handle(job)
                guard !Task.isCancelled else { return }
                phase = .waiting
                continue
            }
            if listenToBridge, bridge.connected {
                do {
                    let job = try await bridge.next(armed: true)
                    bridgeProblem = nil
                    if let job {
                        await handle(job)
                        guard !Task.isCancelled else { return }
                        phase = .waiting
                        continue
                    }
                } catch {
                    bridgeProblem = error.localizedDescription
                }
            }
            #if DEBUG
            for _ in 0..<3 {
                await clock.sleep(0.3)
                if prepared, await handleDebugCommandIfPresent() {
                    guard !Task.isCancelled else { return }
                    phase = .waiting
                    break
                }
            }
            #else
            await clock.sleep(1)
            #endif
        }
        bridgeProblem = nil
        muse.disconnect()
        keyboard.stop()
        guard !Task.isCancelled else { return }
        dropBoardJobs()
        if bridge.connected { _ = try? await bridge.next(armed: false) }
        waitEnds = nil
        note = "待機を終了しました"
        await settleAfterWork()
    }

    private func handle(_ job: RelayBridge.Job) async {
        let left = Double(job.expires) - Date().timeIntervalSince1970
        let plan = job.goal == Self.batteryGoal ? Self.batteryPlan : try? PlanText.parse(job.goal)
        // 10 s: below this not even the shortest plan can finish and still report before the job expires.
        guard let plan, left > 10 else {
            await report(job, "blocked")
            return
        }
        let result = await execute(plan, source: "連携サービス", limit: left - 4)
        await report(job, result.outcome.rawValue)
    }

    /// An instruction from the Cardputer counts only while the user has the app waiting for one. A line the board
    /// repeats is not a second instruction: it is ignored while the first is waiting or at work, and given the
    /// first one's answer afterwards.
    private func received(_ message: BoardLine.Message) {
        switch message {
        case .job(let job):
            switch board.receipt(for: job) {
            case .known: break
            case .answered(let outcome): answer(job, outcome)
            case .new:
                guard phase == .waiting, prepared, !talker.automaticStartup, listenToBoard else { answer(job, .blocked); return }
                board.add(job)
            }
        case .cancel(let id):
            if let job = board.withdraw(id) {
                answer(job, .blocked)
            } else if board.atWork?.id == id {
                // The run ends as stopped and is answered as not verified.
                executor?.cancel()
            }
        }
    }

    private func handle(_ job: BoardJob) async {
        var outcome = RunReport.Outcome.blocked
        if let plan = try? PlanText.parse(job.planText) {
            outcome = await execute(plan, source: "Cardputer", limit: nil).outcome
        }
        answer(job, outcome)
    }

    /// An instruction that was not started is answered and forgotten: left in the queue it would run at the next wait.
    private func dropBoardJobs() {
        for job in board.drain() { answer(job, .blocked) }
    }

    private func answer(_ job: BoardJob, _ outcome: RunReport.Outcome) {
        board.answered(job, outcome)
        owed.append(BoardLine.done(job, outcome))
        guard answering == nil else { return }
        answering = Task { [weak self] in
            // A board that is gone is owed nothing; one that is there gets every answer, however long a plan keeps the link.
            while let self, let line = owed.first, link.hid {
                if linkIsFree {
                    owed.removeFirst()
                    try? await link.send(line)
                } else {
                    await clock.sleep(0.2)
                }
            }
            self?.owed = []
            self?.answering = nil
        }
    }

    private var linkIsFree: Bool {
        guard link.hid, !link.busy, executor == nil else { return false }
        switch phase {
        case .idle, .ready, .waiting: return true
        case .preparing, .running: return false
        }
    }

    /// Reported from its own task: a run that was cut short must still tell the agent what happened.
    private func report(_ job: RelayBridge.Job, _ state: String) async {
        let bridge = bridge
        let sent = await Task { (try? await bridge.finish(job, state: state)) != nil }.value
        note = sent ? "連携サービスに結果を返しました（\(state)）" : "連携サービスへ結果を返せませんでした"
    }

    // MARK: Running a plan

    func execute(_ plan: PilotPlan, source: String, limit: Double?) async -> RunReport {
        guard let calibration, prepared else {
            return RunReport(outcome: .blocked, reason: .captureLost, failedStep: nil, steps: [])
        }
        let runner = PlanExecutor(hands: link, eyes: screen, clock: clock, calibration: calibration,
                                  policy: SafetyPolicy(allowTyping: allowTyping))
        executor = runner
        // A plan asked for by Muse while waiting runs inside the wait: afterwards it is still waiting.
        let waitingBefore = phase == .waiting
        leftTheFront = UIApplication.shared.applicationState == .background
        let count = plan.steps.count
        phase = .running("手順 1/\(count)")
        runner.onStep = { [weak self] index in self?.phase = .running("手順 \(index + 1)/\(count)") }
        trace = []
        // An answer to the Cardputer may be on its way; the plan's first command must not run into it.
        _ = await until(2) { !self.link.busy }
        let began = clock.now
        runner.trace = { [weak self] line in
            guard let self else { return }
            trace.append(String(format: "%.1fs %@", clock.now - began, line))
        }
        // 25 s to get going plus 15 s per step covers the slowest path measured (searching back through an app's pages).
        let budget = min(limit ?? .infinity, min(150, 25 + 15 * Double(count)))
        screen.onUnsettled = runner.trace
        let report = await runner.run(plan, deadline: clock.now + budget)
        screen.onUnsettled = nil
        #if DEBUG
        if let failed = report.failedStep, [.labelNotFound, .notSeen, .labelAmbiguous].contains(report.reason) {
            var asked = Set<String>()
            if case .tap(let labels) = plan.steps[failed] { asked = Set(labels.map(ScreenText.fold)) }
            if case .see(let labels) = plan.steps[failed] { asked = Set(labels.map(ScreenText.fold)) }
            for line in screen.store.nearMisses(asked) { trace.append("near miss " + line) }
        }
        #endif
        executor = nil
        if waitingBefore, case .running = phase { phase = .waiting }
        screen.want([])
        history.insert(Record(at: Date(), source: source, plan: plan, report: report), at: 0)
        if history.count > 20 { history.removeLast() }
        note = report.outcome == .verified ? "完了しました（画面で確認済み）" : "中止しました: \(report.reason.explanation)"
        return report
    }

    #if DEBUG
    private func handleDebugCommandIfPresent() async -> Bool {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let cmdURL = caches.appendingPathComponent("debug-cmd.json")
        guard let data = try? Data(contentsOf: cmdURL) else { return false }
        try? FileManager.default.removeItem(at: cmdURL)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let command = obj["command"] as? String else { return true }
        let id = (obj["id"] as? String) ?? ""
        let params = (obj["params"] as? [String: Any]) ?? [:]
        phase = .running("Debug: \(command)")
        note = "実行中: \(command)"
        let result = await controller.handle(command: command, params: params)
        let out: [String: Any] = ["id": id, "command": command, "result": result]
        if let outData = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]) {
            let resURL = caches.appendingPathComponent("debug-res.json")
            try? outData.write(to: resURL, options: .atomic)
        }
        return true
    }
    #endif
}

extension RunReport.Reason {
    var explanation: String {
        switch self {
        case .ok: "問題なし"
        case .policy: "安全のため実行しない操作が含まれています"
        case .cancelled: "停止されました"
        case .deadline: "時間切れ"
        case .captureLost: "画面収録が止まりました"
        case .inputFailed: "Cardputer が応答しませんでした"
        case .homeNotReached: "ホーム画面に戻れませんでした"
        case .searchNotOpened: "検索を開けませんでした"
        case .appNotFound: "検索結果にアプリが見つかりません"
        case .appNotOpened: "アプリが開いたことを確認できません"
        case .labelNotFound: "指定の文字が画面に見つかりません"
        case .labelAmbiguous: "指定の文字が複数あり、どれを押すか決められません"
        case .pointerNotConfirmed: "ポインタの位置を確認できないため押しませんでした"
        case .targetMoved: "押す直前に画面が変わったため押しませんでした"
        case .notSeen: "結果の画面を確認できません"
        case .noEffect: "操作しても画面が変わりませんでした"
        case .nothingChecked: "最後の操作の結果を確かめる手順（SEE）がありません"
        }
    }
}
#endif
