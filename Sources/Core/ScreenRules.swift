import Foundation
import CoreGraphics

extension ScreenText {
    /// Both arguments are expected folded. Equality alone would miss two things the reader runs into: an icon read as a stray
    /// token in front of the label (the Home Screen's Search button reads "q search") and a label the screen cut short.
    static func matches(line: String, label: String) -> Bool {
        Line(line).shows(label)
    }

    /// An exact label wins; otherwise the longest one, as the most specific reading of the line. Equally long ones go by
    /// alphabet, so that the answer never depends on the order a set happens to iterate in.
    static func label(for line: String, among wanted: Set<String>) -> String? {
        let seen = Line(line)
        if wanted.contains(line), seen.shows(line) { return line }
        return wanted.filter(seen.shows).max { ($0.count, $1) < ($1.count, $0) }
    }

    /// An OCR line taken apart once, so that many labels can be tried against it.
    private struct Line {
        /// An icon or a separator is read as one or two characters ("q search", "- app store"); a longer token is a word of
        /// the text itself.
        static let strayGlyphLength = 1...2
        /// Fewer characters in front of the ellipsis say too little about which label was cut.
        static let cutStemMinLength = 4

        let text: String
        let afterStrayGlyph: String?
        let cutStem: Substring?

        init(_ text: String) {
            self.text = text
            if let space = text.firstIndex(of: " "), Self.strayGlyphLength.contains(text[..<space].count) {
                afterStrayGlyph = String(text[text.index(after: space)...])
            } else {
                afterStrayGlyph = nil
            }
            if let ellipsis = ["…", "..."].first(where: { text.hasSuffix($0) }),
               text.count - ellipsis.count >= Self.cutStemMinLength {
                cutStem = text.dropLast(ellipsis.count)
            } else {
                cutStem = nil
            }
        }

        func shows(_ label: String) -> Bool {
            guard !label.isEmpty else { return false }
            return text == label || afterStrayGlyph == label || cutStem.map { label.hasPrefix($0) } == true
        }
    }
}

enum ScreenRules {
    static let topHitHeaders: Set<String> = ["top hit", "トップヒット", "最佳匹配", "最佳搜索结果", "最佳搜尋結果", "상위 히트"]
    static let suggestionHeaders: Set<String> = ["siri suggestions", "siriからの提案", "siri の提案", "siriの提案",
                                                 "siri 建议", "siri建议", "siri 建議", "siri建議"]
    /// Web search suggestions: a row under them opens the browser.
    static let webHeaders: Set<String> = ["suggestions", "候補", "建议", "建議", "제안"]
    /// Spotlight's section of pages inside the Settings app.
    static let settingsHeaders: Set<String> = ["settings", "設定", "设置"]
    static let appHeaders: Set<String> = ["applications", "apps", "アプリ", "アプリケーション"]
    static let searchWords: Set<String> = ["search", "検索"]
    /// Everything the functions below need the reader to report, besides the labels of the step at hand.
    static let systemLabels: Set<String> = headerWords.union(searchWords).union(["show more", "cancel", "キャンセル"])

    /// The Home Screen is told by its Search button as it was measured: small, above the dock, and read together with
    /// its magnifier, which the reader makes a letter of ("q search") or a symbol. Never the bare word, a word cut
    /// short or a longer phrase: an app's own "Search" at the same height must not pass, because taking an app for
    /// the Home Screen would send what follows into that app.
    static func isHomeScreen(_ hits: [TextBox]) -> Bool {
        let showsSearchButton = hits.contains {
            searchWords.contains($0.text) && $0.front == .icon
                && homeSearchWidth.contains($0.rect.width) && $0.rect.height <= homeSearchMaxHeight
                && homeSearchX.contains($0.rect.midX) && homeSearchY.contains($0.rect.midY)
        }
        return showsSearchButton && spotlight(hits) == .closed
    }

    enum Spotlight: Equatable, Sendable { case closed, suggesting, results }

    static func spotlight(_ hits: [TextBox]) -> Spotlight {
        let headers = hits.filter { isHeader($0) }
        func has(_ words: Set<String>, above limit: CGFloat) -> Bool {
            headers.contains { words.contains($0.text) && $0.rect.midY < limit }
        }
        if has(topHitHeaders, above: resultHeaderMaxY) || has(webHeaders, above: resultHeaderMaxY) { return .results }
        if has(suggestionHeaders, above: suggestionHeaderMaxY) { return .suggesting }
        return .closed
    }

    enum AppHit: Equatable, Sendable { case topHit(CGRect), listed(CGRect), webOnly, absent }

    /// `.topHit` is the one row that Return opens. A name seen only among the suggestions is `.absent`: the results have not
    /// replaced them yet.
    ///
    /// Return and a click open whatever really is there, so only a row whose line spelled the name out is offered for
    /// either. A name read through a tolerance still shows that the web has it (`.webOnly`), and it withholds `.topHit`
    /// from every row that is not wholly above it: Return opens the first card, and two cards side by side are read a hair
    /// apart in height, either one the higher. So the hits have to arrive unfiltered: with the guessed card on top taken
    /// out, a spelled-out row under it would pass for the Top Hit.
    static func appHit(_ hits: [TextBox], names: [String]) -> AppHit {
        let rows = resultRows(hits, named: Set(names.map(ScreenText.fold)))
        func isTopOfItsSection(_ row: ResultRow) -> Bool { rows.first { $0.header == row.header } == row }
        func mayComeAfterAGuess(_ row: ResultRow) -> Bool {
            rows.contains { !$0.box.exact && $0.box.rect.minY <= row.box.rect.maxY }
        }
        // An app's Top Hit is a card with the name centred under its icon. A contact, a web site or a second card
        // sits elsewhere, and Return on those opens something the plan did not name.
        let topHit = rows.first {
            topHitHeaders.contains($0.header.text) && isTopOfItsSection($0) && !mayComeAfterAGuess($0)
                && topHitGap.contains($0.box.rect.midY - $0.header.rect.midY) && firstCardX.contains($0.box.rect.midX)
        }
        if let topHit { return .topHit(topHit.box.rect) }
        let listed = rows.first { appHeaders.contains($0.header.text) && $0.box.exact }
        if let listed { return .listed(listed.box.rect) }
        return rows.contains { webHeaders.contains($0.header.text) } ? .webOnly : .absent
    }

    enum LabelMatch: Equatable, Sendable { case one(CGRect), none, many(Int) }

    static func label(_ hits: [TextBox], labels: [String], within region: CGRect) -> LabelMatch {
        let wanted = Set(labels.map(ScreenText.fold))
        let found = distinctSightings(hits.filter {
            wanted.contains($0.text) && region.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY))
        })
        switch found.count {
        case 0: return .none
        case 1: return .one(found[0].rect)
        default: return .many(found.count)
        }
    }

    /// Callers take a small share as proof that the screen still is what was read from it. So grids that cannot be compared
    /// count as fully changed, and a row that only reaches into an ignored band is compared.
    /// `band` narrows the comparison to a part of the height (fractions); without it the status bar and the home bar are left out.
    static func changed(_ a: ProbeLogic.Grid, _ b: ProbeLogic.Grid, band: ClosedRange<Double>? = nil) -> Double {
        guard comparable(a, b) else { return 1 }
        var rows = (a.height * ignoredTopPercent / 100)..<(a.height - a.height * ignoredBottomPercent / 100)
        if let band {
            let top = max(0, min(a.height, Int(band.lowerBound * Double(a.height))))
            rows = top..<max(top, min(a.height, Int((band.upperBound * Double(a.height)).rounded(.up))))
        }
        guard !rows.isEmpty else { return 0 }
        let cells = (rows.lowerBound * a.width)..<(rows.upperBound * a.width)
        let differing = cells.lazy.filter { abs(Int(a.gray[$0]) - Int(b.gray[$0])) >= changedGrayStep }.count
        return Double(differing) / Double(cells.count)
    }

    /// How many cells changed in the row a label is on (its own height and a little above and below, across the
    /// screen up to the scroll bar), not counting those next to `spots`, where the pointer is or was. A share of the
    /// whole picture overlooks a single row that moved or was replaced; this count does not, and what goes on in the
    /// rows next to it (a spinner, a clock) stays out of it. nil when the grids cannot be compared.
    static func changedCells(_ a: ProbeLogic.Grid, _ b: ProbeLogic.Grid, around rect: CGRect, except spots: [CGPoint]) -> Int? {
        guard comparable(a, b), rect.minY.isFinite, rect.maxY.isFinite else { return nil }
        func row(_ height: Double) -> Double { max(0, min(1, height)) * Double(a.height) }
        let top = Int(row(rect.minY - rowMargin)), bottom = Int(row(rect.maxY + rowMargin).rounded(.up))
        guard top < bottom else { return 0 }
        let marks = spots.map { (x: $0.x * Double(a.width), y: $0.y * Double(a.height)) }
        var count = 0
        for y in top..<bottom {
            for x in 0..<max(0, a.width - scrollBarColumns) where abs(Int(a.gray[y * a.width + x]) - Int(b.gray[y * a.width + x])) >= changedGrayStep {
                let nearPointer = marks.contains { abs($0.x - (Double(x) + 0.5)) <= pointerReach && abs($0.y - (Double(y) + 0.5)) <= pointerReach }
                if !nearPointer { count += 1 }
            }
        }
        return count
    }

    private static func comparable(_ a: ProbeLogic.Grid, _ b: ProbeLogic.Grid) -> Bool {
        let claimed = a.width.multipliedReportingOverflow(by: a.height)
        return a.width == b.width && a.height == b.height && a.width > 0 && a.height > 0
            && !claimed.overflow && a.gray.count == claimed.partialValue && b.gray.count == a.gray.count
    }

    // MARK: Headers and rows

    private static let headerWords = topHitHeaders.union(suggestionHeaders).union(webHeaders)
        .union(settingsHeaders).union(appHeaders)

    private static func isHeader(_ hit: TextBox, amongNames names: Set<String> = []) -> Bool {
        headerWords.contains(hit.text) && hit.rect.minX < (names.contains(hit.text) ? nameAsHeaderMaxX : headerMaxX)
    }

    private struct ResultRow: Equatable { let box: TextBox; let header: TextBox }

    private static func resultRows(_ hits: [TextBox], named names: Set<String>) -> [ResultRow] {
        // Nearest first. Position cannot tell which of two headers at one height the rows below belong to, so they go to
        // the one that leads to less; left to the order of the report, one screen would get two answers.
        let headers = hits.filter { isHeader($0, amongNames: names) }
            .sorted { ($1.rect.midY, consequence(of: $0)) < ($0.rect.midY, consequence(of: $1)) }
        return hits
            .filter { names.contains($0.text) && resultsArea.contains($0.rect.midY) && !isHeader($0, amongNames: names) }
            .sorted { ($0.rect.midY, $0.rect.minX) < ($1.rect.midY, $1.rect.minX) }
            .compactMap { row in headers.first { $0.rect.midY < row.rect.midY }.map { ResultRow(box: row, header: $0) } }
    }

    /// How far the answer goes that a row under the header can bring about: none, `.webOnly`, `.listed` (a click on that
    /// row), `.topHit` (Return).
    private static func consequence(of header: TextBox) -> Int {
        [webHeaders, appHeaders, topHitHeaders].firstIndex { $0.contains(header.text) }.map { $0 + 1 } ?? 0
    }

    /// Reading order, so that the sighting that stands for a text read twice is the same in every frame, whatever order the
    /// reader reports in.
    private static func distinctSightings(_ hits: [TextBox]) -> [TextBox] {
        var remaining = hits.sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
        var distinct: [TextBox] = []
        while let first = remaining.first {
            distinct.append(first)
            remaining.removeFirst()
            var chain = [first]
            while let link = chain.popLast() {
                chain += remaining.filter { isSameSighting($0, link) }
                remaining.removeAll { isSameSighting($0, link) }
            }
        }
        return distinct
    }

    private static func isSameSighting(_ a: TextBox, _ b: TextBox) -> Bool {
        a.text == b.text && hypot(a.rect.midX - b.rect.midX, a.rect.midY - b.rect.midY) <= sameSightingDistance
    }

    // MARK: Tuned on the test device (iPhone 14, iOS 27.2.1). Screen fractions, origin top-left.

    /// Section headers start at the left margin (0.036...0.041); the second column of the suggestion grid starts at 0.322.
    /// Safe range 0.05...0.30.
    private static let headerMaxX: CGFloat = 0.15
    /// "settings" is the app's name and also the header of Spotlight's section of Settings pages. When a header word is one of
    /// the wanted names only the margin tells the two apart: the name under the Top Hit icon starts at 0.087...0.102 and a web
    /// suggestion row at 0.138. Safe range 0.05...0.08.
    private static let nameAsHeaderMaxX: CGFloat = 0.07
    /// The Search button above the dock; its text was read at (0.431, 0.827) with size 0.144 x 0.014, centre (0.503, 0.834).
    /// The Japanese word is shorter, hence the lower width; a button's 20 pt "Search" is taller than 0.022.
    private static let homeSearchX: ClosedRange<CGFloat> = 0.46...0.54
    private static let homeSearchY: ClosedRange<CGFloat> = 0.80...0.87
    private static let homeSearchWidth: ClosedRange<CGFloat> = 0.08...0.20
    private static let homeSearchMaxHeight: CGFloat = 0.022
    /// Result headers were read at 0.084 and 0.274; the search field and the keyboard's candidate bar lie below 0.5.
    private static let resultHeaderMaxY: CGFloat = 0.5
    /// "Siri Suggestions" heads the sheet at 0.084.
    private static let suggestionHeaderMaxY: CGFloat = 0.2
    /// From under the first header's line (0.084) down to above the candidate bar, which repeats the typed name (0.52...0.64).
    private static let resultsArea: ClosedRange<CGFloat> = 0.09...0.50
    /// How far the name on an app's Top Hit card sits below its header: 0.125 (Settings) and 0.126 (App Store) on a
    /// 844 pt tall screen; the card is laid out in points, so shorter and taller screens give 0.157 and 0.113.
    private static let topHitGap: ClosedRange<CGFloat> = 0.095...0.165
    /// The name is centred under the card's icon: 0.164...0.167 for the first card of a row, 0.39 for a second one.
    private static let firstCardX: ClosedRange<CGFloat> = 0.13...0.20
    /// A label's text is 0.020 of the height and its list row 0.052 and more, so this much above and below the text
    /// (10 pt) stays inside the row.
    private static let rowMargin = 0.012
    /// A list's scroll bar shows for a moment after the list moved and then fades: 20 cells of a row changed that
    /// way between reading a label and clicking it. It is 3 pt wide, 3 pt in from the right edge: the last two of 96 columns.
    private static let scrollBarColumns = 2
    /// Cells from a pointer spot that its picture can reach (it measured up to 8 cells across).
    private static let pointerReach = 5.0
    /// Less than the height of a line of text (0.014...0.028), so only a second reading of the same line comes this close.
    private static let sameSightingDistance: CGFloat = 0.012
    /// Of 255 gray levels; the pointer detection counts a cell as changed from the same step on.
    private static let changedGrayStep = 16
    /// The status bar's clock and recording indicator, and the home bar, change on their own.
    private static let ignoredTopPercent = 6, ignoredBottomPercent = 4
}
