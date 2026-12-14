enum TalkRoute {
    case control, foreground, unavailable

    /// A shortcut's turn records only with its Live Activity up (iOS ends the app otherwise). A press in the app, or on
    /// the floating agent whose microphone is already open, needs none.
    static func canRecord(shortcut: Bool, foreground: Bool, live: Bool, micHeld: Bool) -> Bool {
        live || (!shortcut && (foreground || micHeld))
    }

    static func start(canControl: Bool, enabled: Bool, activityActive: Bool) -> Self {
        guard enabled else { return .unavailable }
        guard canControl else { return .foreground }
        return activityActive ? .control : .unavailable
    }
}

extension TalkPhase {
    var title: String {
        switch self {
        case .idle: "話しかける"
        case .preparing: "準備中"
        case .listening: "話してください"
        case .sending: "送信中"
        case .thinking: "考えています"
        case .answering: "答えています"
        }
    }

    var hint: String {
        switch self {
        case .idle: "丸ボタンで話しかける"
        case .listening: "話し終わると自動送信。もう一度押すと今すぐ送信"
        default: "もう一度押すと会話を止めます"
        }
    }

    var symbol: String {
        switch self {
        case .idle: "mic.fill"
        case .preparing: "hourglass"
        case .listening: "mic.fill"
        case .sending: "arrow.up.circle.fill"
        case .thinking: "ellipsis.bubble.fill"
        case .answering: "speaker.wave.2.fill"
        }
    }

    var afterTranscript: Self { self == .sending ? .thinking : self }

    /// Only "speak now" gets a banner over another app. Later states come while Muse works the screen, where a banner
    /// would land in what it reads and clicks; the spoken reply tells those states anyway.
    func banner(inBackground: Bool) -> Bool {
        inBackground && self == .listening
    }

    func meter(_ level: Double) -> Int {
        self == .listening ? Int((min(1, max(0, level)) * 4).rounded()) : 0
    }
}
