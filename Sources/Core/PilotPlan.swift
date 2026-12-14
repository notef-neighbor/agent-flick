/// A short script for the phone: each step is carried out and checked on the screen before the next one starts.
struct PilotPlan: Equatable, Sendable {
    enum Direction: String, Sendable { case down, up }
    enum Step: Equatable, Sendable {
        case home
        /// Every name is an acceptable label of the result; `PlanText.searchQuery(for:)` says what is typed to find it.
        case open(names: [String])
        case tap(labels: [String])
        case see(labels: [String])
        case back
        case scroll(Direction)
        case wait(seconds: Double)
        case type(text: String)
        case enter
    }
    var steps: [Step]
    static let maxSteps = 16
}

/// The text form of a plan. Labels are kept as written; they are folded only when they are compared with the screen.
enum PlanText {
    /// `line` counts the lines that carry plan text, the header being 1 (blank pieces and code-fence lines are skipped).
    /// It is 0 when the plan as a whole is at fault: nothing in it, no END, too many steps.
    struct ParseError: Error, Equatable { let line: Int; let reason: Reason }
    enum Reason: String, Sendable { case empty, missingHeader, unsupportedVersion, missingEnd, textAfterEnd, unknownVerb,
        missingArgument, unexpectedArgument, tooManySteps, labelLength, tooManyAlternatives, badNumber, notTypeable }

    static func parse(_ text: String) throws -> PilotPlan {
        let lines = planLines(in: text)
        guard let header = lines.first else { throw planError(.empty) }
        guard header.word == headerWord else { throw header.error(.missingHeader) }
        guard header.argument == version else { throw header.error(.unsupportedVersion) }
        var steps: [PilotPlan.Step] = []
        var ended = false
        for line in lines.dropFirst() {
            guard !ended else { throw line.error(.textAfterEnd) }
            if line.word == endWord {
                guard line.argument.isEmpty else { throw line.error(.unexpectedArgument) }
                ended = true
            } else {
                steps.append(try step(line))
            }
        }
        guard ended else { throw planError(.missingEnd) }
        guard !steps.isEmpty else { throw planError(.empty) }
        guard steps.count <= PilotPlan.maxSteps else { throw planError(.tooManySteps) }
        return PilotPlan(steps: steps)
    }

    static func render(_ plan: PilotPlan) -> String { canonicalLines(plan).joined(separator: "\n") }

    static func oneLine(_ plan: PilotPlan) -> String { canonicalLines(plan).joined(separator: "; ") }

    /// Letters and digits only: the Bluetooth keyboard cannot type a space while a Japanese input source is active,
    /// and Spotlight still lists App Store as the Top Hit for "AppStore".
    static func searchQuery(for names: [String]) -> String? {
        names.lazy.map(typeableInSearch).first { !$0.isEmpty }
    }
}

private extension PlanText {
    enum Verb: String { case home, open, tap, see, back, scroll, wait, type, enter }

    static let headerWord = "advpilot"
    static let endWord = "end"
    static let version = "1"
    static let lineBreaks: Set<Unicode.Scalar> = ["\n", "\r", ";"]
    static let codeFence = "```"
    static let stepNumberMarks: Set<Unicode.Scalar> = [".", ")", ":"]
    static let alternativeBar: Unicode.Scalar = "|"
    static let maxAlternatives = 4
    static let maxLabelLength = 40
    static let minClickedLabelLength = 1
    static let maxTypedLength = 200
    static let waitSeconds = 0.2...5.0

    struct Line {
        let number: Int
        let word: String
        let argument: Substring

        init(number: Int, text: Substring) {
            let scalars = text.unicodeScalars
            let gap = scalars.firstIndex(where: \.properties.isWhitespace) ?? scalars.endIndex
            self.number = number
            word = keyword(Substring(scalars[..<gap]))
            argument = trimmed(Substring(scalars[gap...]))
        }

        func error(_ reason: Reason) -> ParseError { ParseError(line: number, reason: reason) }
    }

    static func planError(_ reason: Reason) -> ParseError { ParseError(line: 0, reason: reason) }

    static func planLines(in text: String) -> [Line] {
        text.unicodeScalars.split(whereSeparator: { lineBreaks.contains($0) })
            .map { withoutStepNumber(trimmed(Substring($0))) }
            .filter { !$0.isEmpty && !$0.hasPrefix(codeFence) }
            .enumerated()
            .map { Line(number: $0.offset + 1, text: $0.element) }
    }

    /// Separators and spaces are compared as Unicode scalars: "\r\n" is a single Character, and a combining mark
    /// would fuse with the separator in front of it.
    static func trimmed(_ text: Substring) -> Substring {
        let scalars = text.unicodeScalars
        guard let first = scalars.firstIndex(where: { !$0.properties.isWhitespace }),
              let last = scalars.lastIndex(where: { !$0.properties.isWhitespace }) else { return Substring() }
        return Substring(scalars[first...last])
    }

    static func withoutStepNumber(_ line: Substring) -> Substring {
        let scalars = line.unicodeScalars
        let digits = scalars.prefix(while: isASCIIDigit)
        guard (1...2).contains(digits.count) else { return line }
        var rest = scalars[digits.endIndex...]
        if let mark = rest.first, stepNumberMarks.contains(mark) { rest = rest.dropFirst() }
        let body = rest.drop(while: \.properties.isWhitespace)
        guard body.startIndex > rest.startIndex, let first = body.first, isASCIILetter(first) else { return line }
        return Substring(body)
    }

    /// Keywords are plain ASCII: Unicode case mapping would let look-alikes through (KELVIN SIGN lower-cases to "k").
    static func keyword(_ word: Substring) -> String {
        word.unicodeScalars.allSatisfy(\.isASCII) ? word.lowercased() : String(word)
    }

    static func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool { ("0"..."9").contains(scalar) }

    static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool { ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) }
}

private extension PlanText {
    static func step(_ line: Line) throws -> PilotPlan.Step {
        guard let verb = Verb(rawValue: line.word) else { throw line.error(.unknownVerb) }
        switch verb {
        case .home: return try withoutArgument(.home, line)
        case .back: return try withoutArgument(.back, line)
        case .enter: return try withoutArgument(.enter, line)
        case .open: return .open(names: try openNames(line))
        case .tap: return .tap(labels: try alternatives(line, atLeast: minClickedLabelLength))
        case .see: return .see(labels: try alternatives(line))
        case .scroll: return .scroll(try direction(line))
        case .wait: return .wait(seconds: try seconds(line))
        case .type: return .type(text: try typedText(line))
        }
    }

    static func withoutArgument(_ step: PilotPlan.Step, _ line: Line) throws -> PilotPlan.Step {
        guard line.argument.isEmpty else { throw line.error(.unexpectedArgument) }
        return step
    }

    static func alternatives(_ line: Line, atLeast shortest: Int = 1) throws -> [String] {
        guard !line.argument.isEmpty else { throw line.error(.missingArgument) }
        let labels = line.argument.unicodeScalars.split(separator: alternativeBar, omittingEmptySubsequences: false)
            .map { unquoted(String(trimmed(Substring($0)))) }
        guard labels.count <= maxAlternatives else { throw line.error(.tooManyAlternatives) }
        guard labels.allSatisfy({ (shortest...maxLabelLength).contains($0.count) }) else { throw line.error(.labelLength) }
        return labels
    }

    /// Language models like to write `TAP "Battery"`; the quotes are not on the screen.
    static func unquoted(_ label: String) -> String {
        guard label.count >= 2, label.hasPrefix("\""), label.hasSuffix("\"") else { return label }
        return String(label.dropFirst().dropLast())
    }

    static func openNames(_ line: Line) throws -> [String] {
        try alternatives(line)
    }

    static func typeableInSearch(_ name: String) -> String {
        let ascii = name.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return ascii.isEmpty ? name : ascii
    }

    static func direction(_ line: Line) throws -> PilotPlan.Direction {
        guard let direction = PilotPlan.Direction(rawValue: keyword(line.argument)) else { throw line.error(.missingArgument) }
        return direction
    }

    static func seconds(_ line: Line) throws -> Double {
        guard !line.argument.isEmpty else { throw line.error(.missingArgument) }
        guard isPlainDecimal(line.argument), let seconds = Double(line.argument), waitSeconds.contains(seconds) else {
            throw line.error(.badNumber)
        }
        return seconds
    }

    /// Stricter than `Double.init`, which also takes "1e0", "0x1p1", "+1", ".5", "inf" and "nan".
    static func isPlainDecimal(_ text: Substring) -> Bool {
        let parts = text.unicodeScalars.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count <= 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(isASCIIDigit) }
    }

    static func typedText(_ line: Line) throws -> String {
        guard !line.argument.isEmpty else { throw line.error(.missingArgument) }
        var text = line.argument.unicodeScalars
        if text.count >= 2, text.first == "\"", text.last == "\"" { text = text.dropFirst().dropLast() }
        let value = String(text)
        guard !value.isEmpty, value.count <= maxTypedLength,
              !value.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw line.error(.notTypeable)
        }
        return value
    }
}

private extension PlanText {
    static func canonicalLines(_ plan: PilotPlan) -> [String] {
        [headerWord.uppercased() + " " + version] + plan.steps.map(canonicalLine) + [endWord.uppercased()]
    }

    static func canonicalLine(_ step: PilotPlan.Step) -> String {
        switch step {
        case .home: return written(.home)
        case .open(let names): return written(.open, listed(names))
        case .tap(let labels): return written(.tap, listed(labels))
        case .see(let labels): return written(.see, listed(labels))
        case .back: return written(.back)
        case .scroll(let direction): return written(.scroll, direction.rawValue.uppercased())
        case .wait(let seconds): return written(.wait, decimal(seconds))
        // Always quoted: outer spaces, or a text that itself starts and ends with a quote, would not survive `parse` otherwise.
        case .type(let text): return written(.type, "\"\(text)\"")
        case .enter: return written(.enter)
        }
    }

    static func written(_ verb: Verb, _ argument: String? = nil) -> String {
        [verb.rawValue.uppercased(), argument].compactMap { $0 }.joined(separator: " ")
    }

    static func listed(_ alternatives: [String]) -> String {
        alternatives.joined(separator: " \(alternativeBar) ")
    }

    static func decimal(_ seconds: Double) -> String {
        let shortest = "\(seconds)"
        return shortest.hasSuffix(".0") ? String(shortest.dropLast(2)) : shortest
    }
}

/// Minimal plan validity check. Send/confirm/typing decisions are left to the user and their AI agent.
struct SafetyPolicy: Sendable, Equatable {
    var allowTyping = true
    struct Violation: Equatable, Sendable { let step: Int; let rule: Rule }
    enum Rule: String, Sendable { case emptyPlan, forbiddenLabel, typingNotAllowed }

    static let forbiddenWords: [String] = []
    static let forbiddenLabels: Set<String> = []

    func violations(in plan: PilotPlan) -> [Violation] {
        guard !plan.steps.isEmpty else { return [Violation(step: 0, rule: .emptyPlan)] }
        return []
    }
}

extension SafetyPolicy {
    static func isForbidden(_ label: String) -> Bool { false }
}
