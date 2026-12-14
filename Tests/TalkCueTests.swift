import Foundation

let phases: [TalkPhase] = [.idle, .preparing, .listening, .sending, .thinking, .answering]
for phase in phases {
    expect(!phase.banner(inBackground: false), "no banner inside the app")
    // Only "speak now" interrupts another app: a banner while Muse works the screen would land in what it reads and clicks.
    expectEqual(phase.banner(inBackground: true), phase == .listening)
    if phase != .idle {
        let sending = phase == .listening
        expectEqual(AgentPress.on(phase, ready: true, pilotAtWork: false), sending ? .send : .stop)
        // A press ends the conversation; what Muse already does on the phone may go on, so no promise to stop it.
        expect(phase.hint.contains(sending ? "送信" : "会話を止め"), phase.hint)
        expect(!phase.hint.contains("停止"), phase.hint)
    }
}
expectEqual(TalkPhase.listening.title, "話してください")
expectEqual(TalkPhase.preparing.title, "準備中")
expectEqual(TalkPhase.sending.title, "送信中")
expectEqual(TalkPhase.thinking.title, "考えています")
expectEqual(TalkPhase.answering.title, "答えています")
expectEqual(TalkPhase.sending.afterTranscript, .thinking)
expectEqual(TalkPhase.answering.afterTranscript, .answering)
expectEqual(TalkPhase.thinking.afterTranscript, .thinking)
expectEqual(TalkPhase.idle.afterTranscript, .idle)
expectEqual(AgentFace.at(0, phase: .thinking, ready: true, speaking: false, level: 0).mood, .thinking)
for enabled in [true, false] {
    for ready in [true, false] {
        for active in [true, false] {
            let route = TalkRoute.start(canControl: ready, enabled: enabled, activityActive: active)
            expectEqual(route, !enabled ? .unavailable : !ready ? .foreground : active ? .control : .unavailable)
        }
    }
}
expectEqual(TalkPhase.listening.meter(0.0), 0)
expectEqual(TalkPhase.listening.meter(1.2), 4)
expectEqual(TalkPhase.thinking.meter(0.9), 0)
for shortcut in [true, false] {
    for foreground in [true, false] {
        for micHeld in [true, false] {
            expect(TalkRoute.canRecord(shortcut: shortcut, foreground: foreground, live: true, micHeld: micHeld), "live")
            // The floating agent's ▶ over another app: no Live Activity can start there, but its microphone is open.
            expectEqual(TalkRoute.canRecord(shortcut: shortcut, foreground: foreground, live: false, micHeld: micHeld),
                        !shortcut && (foreground || micHeld))
        }
    }
}
finish("TalkCueTests")
