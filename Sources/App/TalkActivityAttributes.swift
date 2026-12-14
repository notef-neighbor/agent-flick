import ActivityKit

struct TalkActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: String
        var line: String
        var symbol: String
        var meter: Int?
        // Older activities survive app upgrades. They only carry a symbol and display text.
        var talkPhase: TalkPhase?
    }
}
