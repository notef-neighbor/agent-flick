#if !LAB_PAD
import ActivityKit
import UIKit
import OSLog

@MainActor
final class TalkActivity {
    private typealias Live = Activity<TalkActivityAttributes>
    private typealias State = TalkActivityAttributes.ContentState
    private var activity: Live?
    private var observation: Task<Void, Never>?
    private var update: Task<Void, Never>?
    private var phase = TalkPhase.idle
    private var lastMeter = 0
    private var lastChange = Date.distantPast
    var onLoss: (() -> Void)?

    var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    var active: Bool { activity?.activityState == .active }

    func begin() -> Bool {
        if active { return true }
        guard enabled else { return false }
        clearLeftovers()
        let state = State(phase: TalkPhase.preparing.title, line: TalkPhase.preparing.hint,
                          symbol: TalkPhase.preparing.symbol, meter: nil, talkPhase: .preparing)
        do {
            let live = try Live.request(attributes: TalkActivityAttributes(),
                                        content: ActivityContent(state: state, staleDate: nil))
            activity = live
            observation?.cancel()
            observation = Task { [weak self] in
                for await status in live.activityStateUpdates {
                    guard !Task.isCancelled, self?.activity?.id == live.id else { break }
                    if status != .active { self?.onLoss?(); break }
                }
            }
            if !active { end("開始できませんでした"); return false }
            return true
        } catch {
            Logger().error("Talk Live Activity request failed: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    /// Ends what an earlier run of the app left up: a Live Activity outlives the process, and would go on saying
    /// 「話してください」 with nobody listening.
    func clearLeftovers() {
        for old in Live.activities where old.id != activity?.id {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// The same phase again (shown early for its banner, then by the turn) updates without a second banner.
    func show(_ next: TalkPhase) {
        let repeated = next == phase
        phase = next
        lastMeter = 0
        lastChange = .now
        publish(alert: !repeated && next.banner(inBackground: UIApplication.shared.applicationState != .active))
    }

    /// Over another app, says why a turn ended without an answer; inside the app the screen says it.
    func report(_ title: String, _ line: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        publish(State(phase: title, line: line, symbol: "exclamationmark.triangle.fill", meter: nil),
                banner: AlertConfiguration(title: "\(title)", body: "\(line)", sound: .default))
    }

    func preparationHint(_ text: String) {
        publish(State(phase: TalkPhase.preparing.title, line: text, symbol: TalkPhase.preparing.symbol,
                      meter: nil, talkPhase: .preparing), banner: nil)
    }

    func level(_ value: Double) {
        let meter = phase.meter(value)
        // ActivityKit has a limited update budget. Never send the raw microphone stream.
        guard phase == .listening, meter != lastMeter, Date().timeIntervalSince(lastChange) >= 1 else { return }
        lastMeter = meter
        lastChange = .now
        publish(alert: false)
    }

    private func publish(alert: Bool) {
        let state = State(phase: phase.title, line: phase.hint, symbol: phase.symbol,
                          meter: phase == .listening ? lastMeter : nil, talkPhase: phase)
        publish(state, banner: alert ? AlertConfiguration(title: "\(phase.title)", body: "\(phase.hint)", sound: .default) : nil)
    }

    private func publish(_ state: State, banner: AlertConfiguration?) {
        guard let activity, active else { return }
        let previous = update
        update = Task {
            await previous?.value
            guard activity.activityState == .active else { return }
            await activity.update(ActivityContent(state: state, staleDate: nil), alertConfiguration: banner)
        }
    }

    func end(_ title: String, line: String = "") {
        observation?.cancel()
        guard let activity else { return }
        self.activity = nil
        phase = .idle
        let state = State(phase: title, line: line, symbol: "mic.slash.fill", meter: nil, talkPhase: .idle)
        let previous = update
        update = nil
        Task {
            await previous?.value
            await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(.now + 5))
        }
    }
}
#endif
