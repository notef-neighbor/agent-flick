import Foundation

// MARK: The face follows the turn

let restingFace = AgentFace.at(1, phase: .idle, ready: true, speaking: false, level: 0)
expectEqual(restingFace.mood, .resting)
expect(restingFace.caption.contains("▶"), "an idle, prepared agent says how to start: \(restingFace.caption)")
expectEqual(AgentFace.at(1, phase: .idle, ready: false, speaking: false, level: 0).mood, .sleepy,
            "not prepared: the agent cannot start from over another app")

let blink = AgentFace.at(AgentFace.blinkEvery * 3 + 0.05, phase: .idle, ready: true, speaking: false, level: 0)
expect(blink.eyeOpen < 0.5, "it blinks once every few seconds")
expectEqual(AgentFace.at(AgentFace.blinkEvery * 3 + 1, phase: .idle, ready: true, speaking: false, level: 0).eyeOpen, 1)

let listening = AgentFace.at(2, phase: .listening, ready: true, speaking: false, level: 0.4)
expectEqual(listening.mood, .listening)
expectEqual(listening.ring, 0.4, "the ring is the microphone level")
expectEqual(listening.eyeOpen, 1, "no blinking while it listens")
expectEqual(AgentFace.at(2, phase: .listening, ready: true, speaking: false, level: 3).ring, 1, "the level is clamped")

let thinking = [0.0, 0.5, 1.0].map { AgentFace.at($0, phase: .sending, ready: true, speaking: false, level: 0).ring }
expect(thinking[0] < thinking[1] && thinking[1] < thinking[2], "the busy arc turns while it waits for Muse: \(thinking)")

let mouths = stride(from: 0.0, to: 1.0, by: 0.05).map {
    AgentFace.at($0, phase: .answering, ready: true, speaking: true, level: 0).mouthOpen
}
expect(mouths.max()! - mouths.min()! > 0.5, "the mouth moves while the reply is read out")
expectEqual(AgentFace.at(0.3, phase: .idle, ready: true, speaking: true, level: 0).mood, .speaking,
            "the last sentence can still be read out after the turn is over")

// MARK: Captions: the pilot reads the screen the window floats on

for phase in [TalkPhase.idle, .preparing, .listening, .sending, .answering] {
    for ready in [true, false] {
        let caption = AgentFace.at(1, phase: phase, ready: ready, speaking: false, level: 0).caption
        expect(!caption.isEmpty && caption.count <= 14, "\(phase): a short fixed caption: \(caption)")
        expect(!caption.lowercased().contains("adv pilot"), "the app's name would read as the app being in front: \(caption)")
    }
}

// MARK: The one button

expectEqual(AgentPress.on(.idle, ready: true, pilotAtWork: false), .talk)
expectEqual(AgentPress.on(.idle, ready: false, pilotAtWork: false), .needsApp,
            "not prepared: the window never starts a preparation (the adjustment would click on the window itself)")
expectEqual(AgentPress.on(.listening, ready: true, pilotAtWork: false), .send, "while listening a press sends at once")
for phase in [TalkPhase.preparing, .sending, .answering] {
    expectEqual(AgentPress.on(phase, ready: true, pilotAtWork: true), .stop, "\(phase): a press stops the turn")
    expectEqual(AgentPress.on(phase, ready: false, pilotAtWork: false), .stop, "\(phase): stopping needs nothing prepared")
}
expectEqual(AgentPress.on(.idle, ready: true, pilotAtWork: true), .wait,
            "while the pilot clicks for Muse a press on ▶ may be its own click: no turn starts")

expect(AgentPress.showsPlay(.idle))
expect(!AgentPress.showsPlay(.listening) && !AgentPress.showsPlay(.answering))

// MARK: Shortcut

for phase in [TalkPhase.idle, .preparing, .listening, .sending, .answering] {
    for ready in [true, false] {
        for busy in [true, false] {
            for (active, floating) in [(false, false), (false, true), (true, false)] {
                expectEqual(AgentShortcut.on(phase, active: active, floating: floating, ready: ready, pilotAtWork: busy),
                            .show, "without a live window the shortcut only asks to show it")
            }
            expectEqual(AgentShortcut.on(phase, active: true, floating: true, ready: ready, pilotAtWork: busy),
                        .press(AgentPress.on(phase, ready: ready, pilotAtWork: busy)))
        }
    }
}

for phase in [TalkPhase.idle, .preparing, .sending, .thinking, .answering] {
    let still = phase.activityFace(meter: nil)
    expectEqual(still.mood, AgentFace.at(1, phase: phase, ready: true, speaking: false, level: 0).mood)
    expectEqual(still.eyeOpen, 1)
}
expectEqual(TalkPhase.answering.activityFace(meter: nil).mouthOpen > 0.5, true)
for level in -1...5 {
    let face = TalkPhase.listening.activityFace(meter: level)
    expectEqual(face.mood, .listening)
    expectEqual(face.ring, Double(min(4, max(0, level))) / 4)
}
expectEqual(TalkPhase.listening.activityFace(meter: nil).ring, 0)

finish("AgentFaceTests")
