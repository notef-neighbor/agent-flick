import Foundation
import CoreGraphics

/// A piece of on-screen text: its folded text and its box in screen fractions (origin top-left, 0...1).
struct TextBox: Sendable, Equatable {
    let text: String
    let rect: CGRect
    /// The line on screen spelled the label exactly. False when it was only recognised through a tolerance
    /// (an icon read as a stray letter, a label cut short with "…"); such a box may be looked at but not clicked.
    let exact: Bool
    /// What the line showed in front of the label: nothing, what the reader makes of an icon (one stray letter, or a
    /// symbol), or more than that.
    enum Front: Sendable, Equatable { case nothing, icon, more }
    let front: Front
    /// How many other text lines sit to its left on the same row. Return in the search opens the first card of the
    /// Top Hit row, so a name with something before it on its row is not necessarily what Return opens.
    let rowLead: Int
    /// A click here could press something a plan may never ask for: one of the reader's guesses at the line spells
    /// such a word ("Send", which a second guess read as "Sender"), or the line is a piece of a longer label that
    /// does ("Account" under "Delete"). Such a box may be looked at but not clicked.
    let risky: Bool
    init(_ text: String, _ rect: CGRect, exact: Bool = true, front: Front = .nothing, rowLead: Int = 0, risky: Bool = false) {
        self.text = ScreenText.fold(text); self.rect = rect; self.exact = exact; self.front = front
        self.rowLead = rowLead; self.risky = risky
    }
}

/// One text line of a frame as the reader gave it: its guesses at the spelling, best first.
struct ReadLine: Sendable {
    let spellings: [String]
    let rect: CGRect
}

/// What the screen reader hands out for one captured frame.
/// Only the boxes of labels that were asked for leave the reader; everything else is a count.
struct ScreenReading: Sendable {
    /// Capture time of the frame that was read (host clock seconds, same clock as `PilotClock.now`).
    let frameAt: Double
    /// No newer frame had arrived when this reading was produced.
    let isNewest: Bool
    let hits: [TextBox]
    let others: Int
    /// Downscaled luminance of the same frame, for finding the pointer and measuring how much changed.
    let grid: ProbeLogic.Grid?
}

extension ScreenReading {
    /// Two readings show the same screen at rest: the asked-for labels sit where they were and the picture barely differs.
    /// A phone screen is rarely perfectly still (the pointer pulses, a caret blinks), so agreement stands in for stillness.
    func agrees(with other: ScreenReading) -> Bool {
        guard hits.count == other.hits.count else { return false }
        for hit in hits {
            // 0.008: twice the jitter seen between two readings of an unchanged label.
            guard other.hits.contains(where: { $0.text == hit.text && abs($0.rect.midX - hit.rect.midX) < 0.008
                && abs($0.rect.midY - hit.rect.midY) < 0.008 }) else { return false }
        }
        guard let mine = grid, let theirs = other.grid else { return true }
        // 0.012: the pointer alone changes well under 1 % of the picture; a moving page changes far more.
        return ScreenRules.changed(mine, theirs) <= 0.012
    }
}

@MainActor
protocol PilotClock: AnyObject {
    var now: Double { get }
    func sleep(_ seconds: Double) async
}

/// The Cardputer: one text command at a time, answered or thrown.
@MainActor
protocol PilotHands: AnyObject {
    func send(_ command: String) async throws
}

/// The on-device screen reader.
@MainActor
protocol PilotEyes: AnyObject {
    /// The capture is still running. When false every reading is stale and nothing may be clicked.
    var alive: Bool { get }
    /// Which folded labels to report from now on. Takes effect on the frame already held, without waiting for a new one.
    func want(_ labels: Set<String>)
    func latest() -> ScreenReading?
    /// A reading of a frame captured after `stamp`; nil when none arrives within `timeout`.
    func reading(newerThan stamp: Double, timeout: Double) async -> ScreenReading?
    /// A reading of the screen at rest: either no new frame for `quiet` seconds, or two readings in a row, both taken
    /// after the call, that agree. On `timeout` the latest reading is returned as it is; nil when there is none.
    func settled(quiet: Double, timeout: Double) async -> ScreenReading?
}

enum ScreenText {
    /// Case, width and spacing are folded so that OCR output and labels from a plan compare equal.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The line without the marks an icon leaves at its ends. An icon next to a label is read as a pictograph or a
    /// bullet stuck in front of it ("♥ポインタ") and a row's chevron as ">" after it ("General >"). Only those go:
    /// "…" means the label was cut short, and "+", "!" or "#" belong to names ("Calculator+" is another app).
    static func withoutEdgeSymbols(_ line: String) -> String {
        var text = Substring(line)
        while let first = text.first, first.isWhitespace || isPictograph(first) || leadingMarks.contains(first) { text = text.dropFirst() }
        while let last = text.last, last.isWhitespace || trailingMarks.contains(last) { text = text.dropLast() }
        return text.isEmpty ? line : String(text)
    }

    private static let leadingMarks: Set<Character> = ["•", "·", "∙", "◦", "‣", ">", "›", "»", "*"]
    private static let trailingMarks: Set<Character> = [">", "›", "»", "→", "〉"]

    private static func isPictograph(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { $0.properties.generalCategory == .otherSymbol || $0.properties.generalCategory == .format }
            && character.unicodeScalars.contains { $0.properties.generalCategory == .otherSymbol }
    }

    /// The asked-for labels among the text lines of one frame, and how many lines were something else.
    /// A label wrapped onto two lines (a tile, a narrow button) is found as one box around both.
    static func hits(in lines: [TextBox], wanted: Set<String>) -> (hits: [TextBox], others: Int) {
        var hits = [TextBox]()
        var used = Set<Int>()
        // Lines whose middles are less than half a line apart in height share a row.
        func lead(_ rect: CGRect) -> Int {
            lines.filter { abs($0.rect.midY - rect.midY) < max($0.rect.height, rect.height) / 2 && $0.rect.maxX <= rect.minX }.count
        }
        for (index, line) in lines.enumerated() {
            let bare = withoutEdgeSymbols(line.text)
            if wanted.contains(line.text) {
                hits.append(TextBox(line.text, line.rect, rowLead: lead(line.rect), risky: line.risky))
                used.insert(index)
            } else if wanted.contains(bare) {
                // A mark taken off the end ("General >") is not in front of the label.
                hits.append(TextBox(bare, line.rect, front: line.text.hasPrefix(bare) ? .nothing : .icon,
                                    rowLead: lead(line.rect), risky: line.risky))
                used.insert(index)
            } else if let label = label(for: line.text, among: wanted) {
                hits.append(TextBox(label, line.rect, exact: false, front: front(of: line.text, before: label),
                                    rowLead: lead(line.rect), risky: line.risky))
                used.insert(index)
            }
        }
        for (i, upper) in lines.enumerated() where !used.contains(i) {
            for (j, lower) in lines.enumerated() where j != i && !used.contains(j) {
                guard wraps(upper.rect, onto: lower.rect) else { continue }
                // Words wrap at a space. Only text without word spaces (Japanese, Chinese) is joined directly:
                // "Sign" over "Out" must never read as "signout", a label the forbidden-word rule would let through.
                let spaceless = upper.text.unicodeScalars.last.map { !$0.isASCII } ?? false
                    && lower.text.unicodeScalars.first.map { !$0.isASCII } ?? false
                let joined = spaceless ? [upper.text + lower.text, upper.text + " " + lower.text] : [upper.text + " " + lower.text]
                guard let label = joined.first(where: wanted.contains) else { continue }
                hits.append(TextBox(label, upper.rect.union(lower.rect), risky: upper.risky || lower.risky))
                used.insert(i); used.insert(j)
                break
            }
        }
        return (hits, lines.count - used.count)
    }

    /// What a line that was matched through a tolerance has in front of the label; a label cut short has nothing.
    private static func front(of line: String, before label: String) -> TextBox.Front {
        guard line.hasSuffix(" " + label) else { return .nothing }
        return line.count - label.count - 1 == 1 ? .icon : .more
    }

    /// The second line sits right under the first (less than a line apart) and is left-aligned or centred with it.
    static func wraps(_ upper: CGRect, onto lower: CGRect) -> Bool {
        let gap = lower.minY - upper.maxY
        return gap > -upper.height * 0.3 && gap < upper.height * 0.9
            && (abs(upper.minX - lower.minX) < 0.02 || abs(upper.midX - lower.midX) < 0.03)
    }

    /// For each line, whether a click on it could press something a plan may never ask for (see `TextBox.risky`).
    /// Every guess of the reader counts, and so do the lines a label continues on: a button reads "Delete" over
    /// "Account" or "Sign" beside "Out", and each of those pieces can look harmless alone.
    static func risky(_ lines: [ReadLine]) -> [Bool] {
        let alone = lines.map { $0.spellings.contains(where: SafetyPolicy.isForbidden) }
        var risky = alone
        for i in lines.indices {
            for j in lines.indices where j != i && continues(lines[i].rect, lines[j].rect) {
                if alone[i] || alone[j] || spellsForbidden(lines[i].spellings, then: lines[j].spellings) {
                    risky[i] = true; risky[j] = true
                }
            }
        }
        return risky
    }

    /// The reader's three best guesses at each piece: every frame is gone through, and a page of running text has a
    /// pair of lines to try for each of its lines.
    private static func spellsForbidden(_ first: [String], then second: [String]) -> Bool {
        first.prefix(3).contains { a in second.prefix(3).contains { b in SafetyPolicy.isForbidden(a + " " + b) || SafetyPolicy.isForbidden(a + b) } }
    }

    /// The second box may carry on the first one's label: wrapped under it, or after it on the same row.
    private static func continues(_ first: CGRect, _ second: CGRect) -> Bool {
        if wraps(first, onto: second) { return true }
        let sameRow = abs(first.midY - second.midY) < max(first.height, second.height) / 2
        let gap = second.minX - first.maxX
        return sameRow && gap > -sameLabelGap && gap < sameLabelGap
    }

    /// Widest gap (fraction of the screen width, about 20 pt on a phone) between two boxes of one label on a row.
    /// A word space is 4...8 pt; two buttons side by side are 40 pt and more apart.
    private static let sameLabelGap: CGFloat = 0.05
}
