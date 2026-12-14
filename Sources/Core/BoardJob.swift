import Foundation

/// An instruction that reaches the app from the Cardputer itself, for example from a voice assistant running on it.
struct BoardJob: Equatable, Sendable {
    let id: String
    let planText: String
}

/// Lines exchanged with the Cardputer about such instructions, on the link that already carries the input commands:
/// the board announces `job <id> <plan on one line>` and may take it back with `jobcancel <id>`; the app answers
/// with the command `jobdone <id> <outcome>`.
enum BoardLine {
    enum Message: Equatable, Sendable { case job(BoardJob), cancel(id: String) }

    static func message(from line: String) -> Message? {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2, isID(parts[1]) else { return nil }
        switch (parts[0], parts.count) {
        case ("job", 3): return .job(BoardJob(id: String(parts[1]), planText: String(parts[2])))
        case ("jobcancel", 2): return .cancel(id: String(parts[1]))
        default: return nil
        }
    }

    static func job(from line: String) -> BoardJob? {
        guard case .job(let job) = message(from: line) else { return nil }
        return job
    }

    static func done(_ job: BoardJob, _ outcome: RunReport.Outcome) -> String {
        "jobdone \(job.id) \(outcome.rawValue)"
    }

    private static func isID(_ id: Substring) -> Bool {
        (1...16).contains(id.count)
            && id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }
}

/// The board's instructions on their way through the app: waiting, at work, answered. A board that hears no answer
/// says its line again, so an id that is already known must never become a second run.
struct BoardQueue: Sendable {
    enum Receipt: Equatable, Sendable {
        case new
        /// Waiting or at work: the line was a repeat and asks for nothing.
        case known
        /// Answered before: the board is given the same answer again.
        case answered(RunReport.Outcome)
    }

    private struct Answer: Sendable { let id: String; let outcome: RunReport.Outcome }

    private(set) var waiting = [BoardJob]()
    private(set) var atWork: BoardJob?
    private var answers = [Answer]()
    /// The board works on one instruction at a time; a handful of answers covers its repeats.
    static let answersKept = 8

    func receipt(for job: BoardJob) -> Receipt {
        if let past = answers.last(where: { $0.id == job.id }) { return .answered(past.outcome) }
        return atWork?.id == job.id || waiting.contains { $0.id == job.id } ? .known : .new
    }

    mutating func add(_ job: BoardJob) {
        guard receipt(for: job) == .new else { return }
        waiting.append(job)
    }

    /// The next instruction to carry out, if none is at work.
    mutating func start() -> BoardJob? {
        guard atWork == nil, !waiting.isEmpty else { return nil }
        atWork = waiting.removeFirst()
        return atWork
    }

    mutating func answered(_ job: BoardJob, _ outcome: RunReport.Outcome) {
        if atWork?.id == job.id { atWork = nil }
        waiting.removeAll { $0.id == job.id }
        answers.append(Answer(id: job.id, outcome: outcome))
        if answers.count > Self.answersKept { answers.removeFirst() }
    }

    /// Takes a waiting instruction out; nil when it is not waiting (at work, answered or never heard of).
    mutating func withdraw(_ id: String) -> BoardJob? {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return nil }
        return waiting.remove(at: index)
    }

    /// Every instruction that has not been started.
    mutating func drain() -> [BoardJob] {
        defer { waiting = [] }
        return waiting
    }
}
