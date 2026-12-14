#if !LAB_PAD
import AVKit
import SwiftUI
import UIKit

/// The floating agent: Adv Pilot's own "AssistiveTouch" for Muse. iOS lets no app draw over other apps except
/// through picture in picture, so the agent is a small video window that stays over every app. Its face shows the
/// turn (AgentFace); its play/pause button is the one button (AgentPress): ▶ talks, ⏸ sends or stops.
@MainActor
final class AgentBubble: NSObject, ObservableObject {
    static let restingStatus = "アバターを出すと、どのアプリの上にも Agent が浮かびます"

    /// Asked for: the microphone is held open, and the window is up or comes up when the user leaves the app.
    @Published private(set) var active = false
    @Published private(set) var floating = false
    @Published private(set) var status = restingStatus
    let view = AgentLayerView()
    private unowned let session: PilotSession
    private unowned let talker: TalkController
    private let painter = AgentPainter()
    private var pip: AVPictureInPictureController?
    private var timer: Timer?
    private var notice: (text: String, until: Date)?
    private var showing = false
    private var restoring = false
    /// The window was closed by the app itself, to come back after the pointer adjustment.
    private var stepping = false
    private var steppedAside = false
    /// Since when the pilot has left the screen alone (nil while it works): the window changes only after a calm.
    private var calmSince: Date?
    /// 2 s: Muse's commands come one after another; a change in the short gap between two would land in the next
    /// one's reading of the screen.
    static let calmSeconds = 2.0
    private let born = Date()
    /// What the window's button shows, readable from AVKit's callbacks without waiting for the main actor. While
    /// the agent may float by itself it reports "playing" (false): iOS floats a window on leaving the app only for
    /// playing content.
    private nonisolated(unsafe) var showsPlay = true

    init(session: PilotSession, talker: TalkController) {
        self.session = session
        self.talker = talker
        super.init()
        view.onWindow = { [weak self] in self?.paint() }
        session.pointerWorkBegins = { [weak self] in await self?.stepAside() }
        session.pointerWorkEnds = { [weak self] in await self?.comeBack() }
        let center = NotificationCenter.default
        // A microphone that a call or Siri closed over another app can only be opened again from the app.
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.active, !self.talker.micOpen else { return }
                _ = self.talker.keepMicOpen()
            }
        }
        // Left the app but no window came up: no microphone open behind the user's back with nothing on screen.
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.active, !self.floating, UIApplication.shared.applicationState == .background else { return }
                if self.talker.state != .idle { self.talker.cancel() }
                self.talker.closeMic()
            }
        }
    }

    /// A press on the window can start a turn: prepared, and the microphone still open.
    private var ready: Bool { talker.preparedHere && talker.micOpen }

    /// Opens the microphone, gets everything ready (in the app, where the screen-sharing sheet can show) and puts
    /// the agent over the screen. Also what the shortcut does when the window is not up.
    func show() async {
        guard !showing, !floating else { return }
        showing = true
        defer { showing = false }
        if active {
            // Asked for, but the window is down (sent back into the app, or the preparation went away meanwhile).
            if !talker.micOpen { _ = talker.keepMicOpen() }
            if !talker.preparedHere {
                await prepareAgain()
            } else if !session.screenInUse, !stepping, !steppedAside {
                await float()
            }
            return
        }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            status = "この iPhone ではピクチャ・イン・ピクチャが使えません"
            return
        }
        guard await VoiceRecorder.permitted() else {
            status = "マイクが許可されていません。設定 → Adv Pilot → マイクをオンにしてください"
            return
        }
        active = true
        TalkAudio.holdOpen = true
        guard talker.keepMicOpen() else {
            hide()
            status = "マイクを開けませんでした"
            return
        }
        startFrames()
        makeController()
        await prepareThenFloat()
    }

    /// The preparation went away while the agent was up (the Cardputer or the screen sharing stopped). The window
    /// steps aside during the pointer adjustment by itself (stepAside).
    func prepareAgain() async {
        guard active, !talker.preparedHere, !session.busy else { return }
        await prepareThenFloat()
    }

    func hide() {
        active = false
        // A turn under way would go on listening, sending and acting with no window left to stop it.
        if talker.state != .idle { talker.cancel() }
        stopFrames()
        pip?.canStartPictureInPictureAutomaticallyFromInline = false
        if pip?.isPictureInPictureActive == true { pip?.stopPictureInPicture() }
        talker.closeMic()
        TalkAudio.holdOpen = false
        if !talker.speaking { TalkAudio.release() }
        floating = false
        status = Self.restingStatus
        paint()
    }

    // MARK: Picture in picture

    private func makeController() {
        guard pip == nil else { return }
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: view.displayLayer, playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.requiresLinearPlayback = true
        pip = controller
    }

    /// Prepared before the window may come up: the pointer adjustment clicks all over the screen, and a click on the
    /// window would land there instead of on the adjustment's cover (or press its button).
    private func prepareThenFloat() async {
        var askedForIt = false
        while active, !talker.preparedHere {
            if !session.busy {
                // Something else that had the session (a click test, a run) is over: now this preparation.
                guard !askedForIt else { break }
                status = "準備しています。終わるとアバターが出ます"
                session.prepareAndWait()
                askedForIt = true
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard active else { return }
        guard talker.preparedHere else {
            hide()
            status = "準備できませんでした: \(session.note)"
            return
        }
        if session.muse.paired, !session.muse.connected { session.muse.connect() }
        await float()
        if active, !floating {
            status = "準備できました。ホーム画面やほかのアプリへ移ると、アバターが出ます"
        }
    }

    private func float() async {
        guard let pip, !floating else { return }
        // A controller made a moment ago cannot start yet; iOS says when it can.
        for _ in 0..<20 where active && !pip.isPictureInPicturePossible { try? await Task.sleep(for: .milliseconds(100)) }
        pip.startPictureInPicture()
        for _ in 0..<20 where active && !floating { try? await Task.sleep(for: .milliseconds(100)) }
    }

    private func stepAside() async {
        pip?.canStartPictureInPictureAutomaticallyFromInline = false
        guard floating, let pip else { return }
        stepping = true
        steppedAside = true
        pip.stopPictureInPicture()
        for _ in 0..<30 where floating { try? await Task.sleep(for: .milliseconds(100)) }
    }

    private func comeBack() async {
        guard steppedAside else { return }
        steppedAside = false
        guard active, session.calibration != nil else { return }
        await float()
    }

    /// The window's button: see AgentPress. Only a press that asks for the other state than shown counts, and only
    /// if the window is still up a moment later: AVKit also sends "pause" on its own when the window closes.
    private func pressed(playing: Bool) async {
        guard active, floating, playing == showsPlay else { return }
        try? await Task.sleep(for: .milliseconds(300))
        pressIfFloating()
    }

    /// The window's button pressed from elsewhere (the shortcut). False when no window is up to press.
    @discardableResult
    func pressIfFloating() -> Bool {
        guard case let .press(action) = AgentShortcut.on(talker.state, active: active, floating: floating,
                                                        ready: ready, pilotAtWork: session.screenInUse) else { return false }
        switch action {
        case .talk, .send: talker.talk()
        case .stop: talker.cancel()
        case .wait: notice = ("操作中です", Date().addingTimeInterval(3))
        case .needsApp:
            notice = ("アプリを開いてね", Date().addingTimeInterval(5))
            status = talker.preparedHere
                ? "マイクが止まりました（電話や Siri のあと）。アプリを開くと戻ります"
                : "準備が切れています。「準備し直す」を押してください"
        }
        showsPlay = AgentPress.showsPlay(talker.state)
        pip?.invalidatePlaybackState()
        return true
    }

    // MARK: Frames

    private func startFrames() {
        timer?.invalidate()
        // 12 frames a second: smooth enough for blinking and the mouth, light on the battery.
        let timer = Timer(timeInterval: 1.0 / 12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopFrames() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        if session.screenInUse { calmSince = nil } else if calmSince == nil { calmSince = Date() }
        // While the pilot finds and moves the pointer the window holds still: no new picture, no ▶/⏸ change, and it
        // does not fly out as Muse leaves the app. A single changed frame in the middle of a search misleads it.
        guard let calmSince, Date().timeIntervalSince(calmSince) >= Self.calmSeconds else { return }
        paint()
        guard let pip else { return }
        let mayFloatByItself = active && !floating && ready
        if pip.canStartPictureInPictureAutomaticallyFromInline != mayFloatByItself {
            pip.canStartPictureInPictureAutomaticallyFromInline = mayFloatByItself
        }
        let play = floating && AgentPress.showsPlay(talker.state)
        if play != showsPlay {
            showsPlay = play
            pip.invalidatePlaybackState()
        }
    }

    private func paint() {
        var face = AgentFace.at(Date().timeIntervalSince(born), phase: talker.state, ready: ready,
                                speaking: talker.speaking, level: talker.level)
        if let notice, notice.until > Date() { face.caption = notice.text }
        guard let frame = painter.frame(face) else { return }
        let renderer = view.displayLayer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        renderer.enqueue(frame)
    }
}

extension AgentBubble: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        Task { @MainActor in await self.pressed(playing: playing) }
    }

    /// Endless, like a live stream: the window then shows no seek bar and no skip buttons.
    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        showsPlay
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                                completion completionHandler: @escaping @Sendable () -> Void) {
        completionHandler()
    }
}

extension AgentBubble: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            guard self.active else {
                controller.stopPictureInPicture()
                return
            }
            self.floating = true
            self.status = "浮かんでいます。▶ で話しかけ、⏸ で送ります。窓は画面の端へ寄せると隠れます"
        }
    }

    /// Sent back into the app: the agent waits to float again when the user leaves. Closed with ✕: it goes away, and
    /// the microphone closes with it.
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            self.floating = false
            let (stepped, restored) = (self.stepping, self.restoring)
            (self.stepping, self.restoring) = (false, false)
            guard self.active, !stepped else { return }
            if restored {
                self.status = "アプリに戻りました。ホーム画面やほかのアプリへ移ると、またアバターが出ます"
            } else {
                self.hide()
            }
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        let reason = error.localizedDescription
        Task { @MainActor in
            self.hide()
            self.status = "アバターを出せませんでした: \(reason)"
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        Task { @MainActor in self.restoring = true }
        completionHandler(true)
    }
}

#endif
