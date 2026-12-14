#if !LAB_PAD
import UIKit
import AudioToolbox
import Combine
import SwiftUI

@MainActor
final class TalkController: ObservableObject {
    typealias State = TalkPhase

    @Published private(set) var state = State.idle
    @Published private(set) var status = "「話しかける」を押すと、準備から音声の受け付けまで続けて行います"
    @Published private(set) var heard = ""
    @Published private(set) var reply = ""
    @Published private(set) var level = 0.0

    private let session: PilotSession
    private let recorder = VoiceRecorder()
    private let speaker = ReplySpeaker()
    private let activity = TalkActivity()
    private var task: Task<Void, Never>?

    /// Cardputer, screen sharing and pointer are up and instructions are awaited; Muse can still connect in the turn.
    var preparedHere: Bool { session.phase == .waiting && session.prepared }

    /// Includes queued speech so the stop button stays available through the last sentence.
    var speaking: Bool { speaker.speaking }

    var turnUnderWay: Bool { task != nil }

    var live: Bool { activity.active }
    var activitiesEnabled: Bool { activity.enabled }
    func announce() -> Bool { activity.begin() }

    /// Runs as a shortcut finishes: iOS ends the app when an AudioRecordingIntent finishes with the microphone in use
    /// and no Live Activity up, so without one the microphone closes (with the floating agent that holds it).
    func protectAudio() {
        guard !live else { return }
        if TalkAudio.holdOpen { session.bubble.hide() }
        if recorder.open || speaker.speaking { cancel(); recorder.close() }
        TalkAudio.release()
    }

    /// Keeps a Live Activity up for the floating agent's open microphone when a shortcut ends without a turn.
    func holdLive() {
        guard TalkAudio.holdOpen, activity.begin() else { return }
        activity.show(.idle)
    }

    /// Waits while a turn gets going, until it listens or is over.
    func untilListening(seconds: Double) async {
        let end = Date().addingTimeInterval(seconds)
        while task != nil, state == .preparing {
            guard !Task.isCancelled, live else { cancel(); return }
            guard Date() < end else {
                fail("準備に時間がかかっています。Adv Pilot を開いて確かめてください")
                cancel()
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// The floating agent keeps the microphone open between turns: over another app it could not open it again.
    func keepMicOpen() -> Bool { recorder.keepOpen() }
    func closeMic() {
        recorder.close()
        if task == nil { activity.end("終了しました") }
    }
    var micOpen: Bool { recorder.open }

    init(session: PilotSession) {
        self.session = session
        recorder.onLevel = { [weak self] in self?.level = $0; self?.activity.level($0) }
        // Only the turn goes: outside a shortcut nothing ends the app, and the floating agent keeps its microphone.
        activity.onLoss = { [weak self] in self?.cancel() }
        activity.clearLeftovers()
    }

    func talk(shortcut: TalkRoute? = nil) {
        if state == .listening { recorder.stop(); return }
        if task != nil { cancel(); return }
        state = .preparing
        heard = ""
        reply = ""
        status = shortcut == .control || session.screen.isSharing ? "準備しています" : "「画面全体を共有」をタップ"
        failure = nil
        task = Task { [weak self] in
            guard let self else { return }
            await turn(shortcut: shortcut)
            let stopped = Task.isCancelled && failure == nil
            if stopped { status = "会話を止めました" }
            task = nil
            state = .idle
            level = 0
            if let failure { activity.report("できませんでした", failure) }
            if TalkAudio.holdOpen { activity.show(.idle) }
            else {
                TalkAudio.release()
                activity.end(failure != nil ? "できませんでした" : stopped ? "会話を止めました" : reply.isEmpty ? "終了しました" : "答えました",
                             line: failure ?? "")
            }
        }
    }

    private(set) var automaticStartup = false
    private(set) var sendingStartupInput = false

    func withStartupInput<T>(_ action: () async -> T) async -> T {
        sendingStartupInput = true
        defer { sendingStartupInput = false }
        return await action()
    }

    func preparationHint(_ text: String) {
        guard state == .preparing else { return }
        status = text
        activity.preparationHint(text)
    }

    private var preparingSession = false
    /// Why the turn ended without an answer, for the banner over another app.
    private var failure: String?

    private func fail(_ text: String, line: Int = #line) {
        IntentTrace.note("talk failure line=\(line)")
        status = text
        failure = text
    }

    func cancel() {
        IntentTrace.note("talk cancel phase=\(state)")
        task?.cancel()
        if preparingSession, !preparedHere { session.stop() }
        recorder.stop()
        speaker.stop()
    }

    private func change(_ phase: State) {
        guard phase != state else { return }
        state = phase
        status = phase.hint
        activity.show(phase)
    }

    private func turn(shortcut: TalkRoute?) async {
        let fromShortcut = shortcut != nil
        defer { automaticStartup = false }
        if shortcut == .foreground {
            // 5 s: continueInForeground returns before the app is active, and the Live Activity and the share sheet need it.
            guard await until(5, { UIApplication.shared.applicationState == .active }), !Task.isCancelled else { return }
        }
        guard !Task.isCancelled else { return }
        speaker.stop()
        let hasActivity = activity.begin()
        guard hasActivity || !fromShortcut else {
            fail("ライブアクティビティを開始できません。アプリの「話しかける」を押してください")
            return
        }
        activity.show(.preparing)
        guard await VoiceRecorder.permitted() else {
            fail("マイクが許可されていません。設定 → Adv Pilot → マイクをオンにしてください")
            return
        }
        guard !Task.isCancelled else { return }
        guard session.muse.paired else {
            fail("Muse と連携していません。「Muse連携の設定」でペアリング情報を取り込んでください")
            return
        }
        automaticStartup = shortcut == .foreground && !session.screen.isSharing
            && !session.busy
        if !preparedHere {
            preparingSession = !session.busy
            if preparingSession {
                if shortcut == .control { session.resumeForShortcut() }
                else { session.prepareAndWait(shareFirst: true) }
            }
            // 210 s: the longest preparation (Cardputer 15 s, the sharing sheet 90 s, back in the app 60 s, the pointer adjustment).
            let completed = await until(210, { self.preparedHere || !self.session.busy })
            if !completed, preparingSession, !Task.isCancelled { session.stop() }
            preparingSession = false
            guard !Task.isCancelled else { return }
            guard preparedHere else {
                fail("準備できませんでした: \(session.note)")
                return
            }
        }
        if !session.muse.connected {
            session.muse.connect()
            guard await awaitMuse() else { return }
        }
        automaticStartup = false
        let foreground = UIApplication.shared.applicationState == .active
        guard !Task.isCancelled, preparedHere,
              TalkRoute.canRecord(shortcut: fromShortcut, foreground: foreground, live: activity.active,
                                  micHeld: TalkAudio.holdOpen && recorder.open) else {
            fail("準備が切れました。もう一度押してください")
            return
        }
        // Over another app the banner says "speak now"; it goes up with the start tone, and listening starts once its
        // own sound is over, so neither is taken for the user's speech.
        let heard = await recorder.record(lead: foreground ? VoiceRecorder.toneSeconds : VoiceRecorder.bannerSeconds, onStart: {
            AudioServicesPlaySystemSound(1113)
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            if !foreground { self.activity.show(.listening) }
        }, onReady: { [weak self] in
            self?.change(.listening)
            if fromShortcut { IntentTrace.note("listening background=\(!foreground) prepared=\(self?.preparedHere == true) muse=\(self?.session.muse.connected == true)") }
        })
        if heard != nil { AudioServicesPlaySystemSound(1114) }
        guard !Task.isCancelled else { return }
        guard let samples = heard else {
            fail("マイクを開けませんでした。Adv Pilot を開くと戻ります")
            return
        }
        guard !samples.isEmpty else {
            fail("声が聞き取れませんでした。もう一度どうぞ")
            return
        }
        guard preparedHere, session.muse.connected else {
            fail("準備が切れました。もう一度押してください")
            return
        }
        change(.sending)
        let outcome = await session.muse.voiceTurn(
            pcm16k: samples,
            onHeard: { [weak self] words in
                guard let self, self.task?.isCancelled == false else { return }
                self.heard = words
                self.change(self.state.afterTranscript)
            },
            onReply: { [weak self] text in
                guard let self, self.task?.isCancelled == false else { return }
                self.change(.answering)
                self.reply = self.reply.isEmpty ? text : self.reply + "\n" + text
                self.speaker.say(text)
            })
        while speaker.speaking, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
        if fromShortcut { IntentTrace.note("talk response=\(!reply.isEmpty)") }
        switch outcome {
        case .replied:
            status = "Muse が答えました"
        case .noReply:
            status = "Muse から返事がありませんでした（作業は続いているかもしれません）"
        case .failed(let why):
            fail(why)
        }
    }

    #if DEBUG
    /// Device tests: a recorded note goes to Muse as if it had just been said (no preparation, no microphone).
    func debugTurn(_ samples: [Int16]) async -> String {
        if !session.muse.connected {
            session.muse.connect()
            guard await until(20, { self.session.muse.connected }) else {
                return "muse-not-connected \(session.muse.status) vms=\(museVMsSeen.joined(separator: ",")) proxy=\(museHandshakeProxyStatus)"
            }
        }
        reply = ""
        let outcome = await session.muse.voiceTurn(pcm16k: samples, onHeard: { [weak self] in self?.heard = $0 },
                                                   onReply: { [weak self] text in
            self?.reply += text
            self?.speaker.say(text)
        })
        return "\(outcome) heard=\(heard.count)chars reply=\(reply) events=\(museVoiceEventsSeen.joined(separator: ","))"
    }
    #endif

    private func awaitMuse() async -> Bool {
        if session.muse.connected { return !Task.isCancelled }
        status = "Muse に接続しています"
        guard await until(20, { self.session.muse.connected }) else {
            if !Task.isCancelled { fail("Muse に接続できません: \(session.muse.status)") }
            return false
        }
        return !Task.isCancelled
    }

    private func until(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < end, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return true
    }
}

#endif
