#if !LAB_PAD
import AppIntents
import Foundation
import UIKit

struct TalkToPilotIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Adv Pilot に話しかける"
    static let description = IntentDescription("共有中はそのまま、停止中は画面共有の確認から始めて Muse に指示します。")
    // Dynamic starts in the background and keeps Open When Run out of the existing shortcut.
    static let supportedModes: IntentModes = .foreground(.dynamic)

    @MainActor
    func perform() async throws -> some IntentResult {
        let session = PilotSession.shared
        let talker = session.talker
        IntentTrace.note("talk \(systemContext.currentMode.debugDescription) sharing=\(session.screen.isSharing) prepared=\(session.prepared)")
        defer { talker.protectAudio() }
        // Only a click sent by this startup could itself hit the round button.
        if talker.sendingStartupInput { return .result() }
        if talker.turnUnderWay {
            talker.talk()
            return .result()
        }
        // Muse's own pointer may hit the button while it works the screen.
        if session.screenInUse {
            talker.holdLive()
            return .result()
        }
        let ready = session.canPrepareUnseen
        let route = TalkRoute.start(canControl: ready, enabled: talker.activitiesEnabled,
                                    activityActive: ready && talker.announce())
        IntentTrace.note("talk route=\(route)")
        guard route != .unavailable else { throw TalkUnavailable() }
        if route == .foreground {
            let switching = systemContext.currentMode != .foreground
            if switching {
                try await continueInForeground(alwaysConfirm: false)
            }
            try Task.checkCancellation()
            guard !talker.turnUnderWay, !session.screenInUse else { return .result() }
            // The Live Activity must be up before perform ends: otherwise protectAudio closes the floating agent's open
            // microphone, and this turn with it. It can only start once the app is in front (up to 5 s after the switch).
            for _ in 0..<25 where UIApplication.shared.applicationState != .active {
                try? await Task.sleep(for: .milliseconds(200))
            }
            _ = talker.announce()
            talker.talk(shortcut: route)
            return .result()
        }
        talker.talk(shortcut: route)
        // 20 s: the longest a press waits for listening to begin; past it the turn stops with a message instead of hanging.
        await talker.untilListening(seconds: 20)
        IntentTrace.note("talk in place listening=\(talker.state == .listening) live=\(talker.live) muse=\(session.muse.connected)")
        return .result()
    }
}

private struct TalkUnavailable: LocalizedError {
    var errorDescription: String? { "ライブアクティビティを開始できません。Adv Pilot の設定を確認してください" }
}

struct PilotShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TalkToPilotIntent(),
                    phrases: ["\(.applicationName)に話しかける", "\(.applicationName)で操作する"],
                    shortTitle: "話しかける",
                    systemImageName: "mic.fill")
        AppShortcut(intent: ShowAgentIntent(),
                    phrases: ["\(.applicationName)のアバターを出す"],
                    shortTitle: "アバター",
                    systemImageName: "person.crop.circle.fill")
    }
}
#endif
