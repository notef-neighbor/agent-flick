import Foundation
import CoreGraphics

private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
private func ocr(_ line: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> TextBox { TextBox(line, rect(x, y, w, h)) }
private func header(_ text: String, x: Double = 0.036, midY: Double) -> TextBox { ocr(text, x, midY - 0.011, 0.144, 0.022) }
private func row(_ text: String, x: Double = 0.2, midY: Double) -> TextBox { ocr(text, x, midY - 0.008, 0.154, 0.016) }
/// The name under the icon of an app's Top Hit card, as wide as the App Store's and centred where that one was read (0.164).
private func card(_ text: String, x: Double = 0.087, midY: Double) -> TextBox { row(text, x: x, midY: midY) }
/// A box without extent: its left edge and its centre are the given numbers to the last digit.
private func mark(_ text: String, x: Double, y: Double) -> TextBox { ocr(text, x, y, 0, 0) }
/// The hit as the reader reports it when its line did not spell the label out.
private func guessed(_ hit: TextBox) -> TextBox { TextBox(hit.text, hit.rect, exact: false) }

/// The reader's own pass over the OCR lines, so that every hit says whether its line spelled the label out.
private func reported(_ lines: [TextBox], wanting labels: [String] = []) -> [TextBox] {
    ScreenText.hits(in: lines, wanted: ScreenRules.systemLabels.union(labels.map(ScreenText.fold))).hits
}
private func appHit(_ lines: [TextBox], _ names: String...) -> ScreenRules.AppHit {
    ScreenRules.appHit(reported(lines, wanting: names), names: names)
}
private func isTopHit(_ hit: ScreenRules.AppHit) -> Bool { if case .topHit = hit { return true } else { return false } }

/// OCR lines measured on the test device (iPhone 14, iOS 27.2.1, English UI, Japanese input source active).
private enum Measured {
    static let homeScreen = [ocr("q search", 0.431, 0.827, 0.144, 0.014)]
    static let spotlightOpened = [
        ocr("siri suggestions", 0.036, 0.073, 0.308, 0.021), ocr("show more", 0.748, 0.073, 0.216, 0.021),
        ocr("settings", 0.322, 0.201, 0.135, 0.016), ocr("adv pilot", 0.097, 0.201, 0.139, 0.015),
        ocr("q search", 0.051, 0.551, 0.221, 0.028),
    ]
    static let topHit = ocr("top hit", 0.036, 0.073, 0.144, 0.022)
    static let settingsCard = ocr("settings", 0.102, 0.201, 0.129, 0.016)
    static let webHeader = ocr("suggestions", 0.041, 0.265, 0.236, 0.017)
    static let settingsWebRow = ocr("settings", 0.138, 0.317, 0.181, 0.021)
    static let candidateBar = [ocr("settings", 0.025, 0.625, 0.197, 0.024), ocr("settings", 0.261, 0.625, 0.191, 0.024),
                               ocr("settings", 0.492, 0.625, 0.246, 0.022)]
    static let settingsTyped = [topHit, settingsCard, webHeader, settingsWebRow] + candidateBar
    static let appStoreCard = ocr("app store", 0.087, 0.201, 0.154, 0.015)
    static let appStoreTyped = [
        ocr("top hit", 0.036, 0.073, 0.144, 0.019), appStoreCard, ocr("suggestions", 0.041, 0.265, 0.231, 0.017),
        ocr("app store", 0.035, 0.514, 0.196, 0.021), ocr("q appstore", 0.055, 0.555, 0.264, 0.025),
        ocr("- app store", 0.348, 0.557, 0.222, 0.020),
    ]
    static let developerPage = [ocr("developer", 0.400, 0.075, 0.211, 0.020)]
}

// MARK: An OCR line against a wanted label

expect(ScreenText.matches(line: "search", label: "search"), "equal")
expect(ScreenText.matches(line: "q search", label: "search"), "icon read as a letter")
expect(ScreenText.matches(line: "- app store", label: "app store"), "separator in front of the label")
expect(ScreenText.matches(line: "qo search", label: "search"), "icon read as two characters")
expect(!ScreenText.matches(line: "the search", label: "search"), "three characters are a word, not a stray glyph")
expect(!ScreenText.matches(line: "research", label: "search"), "research")
expect(!ScreenText.matches(line: "search results", label: "search"), "search results")
expect(!ScreenText.matches(line: "q search results", label: "search"), "text after the label")
expect(!ScreenText.matches(line: "q q search", label: "search"), "two stray tokens")
expect(!ScreenText.matches(line: "search q", label: "search"), "token after the label")
expect(!ScreenText.matches(line: "q appstore", label: "app store"), "the typed query is not the app's label")
expect(ScreenText.matches(line: "battery hea…", label: "battery health"), "cut short with an ellipsis")
expect(ScreenText.matches(line: "battery hea...", label: "battery health"), "cut short with three dots")
expect(ScreenText.matches(line: "batt…", label: "battery health"), "four characters left")
expect(!ScreenText.matches(line: "bat…", label: "battery health"), "three characters left")
expect(!ScreenText.matches(line: "battery hex…", label: "battery health"), "what is left is not the label's start")
expect(!ScreenText.matches(line: "battery hea", label: "battery health"), "label's start without an ellipsis")
expect(!ScreenText.matches(line: "battery health", label: "battery"), "line longer than the label")
expect(ScreenText.matches(line: "battery health…", label: "battery health"), "whole label before the ellipsis")
expect(ScreenText.matches(line: "バッテリーの…", label: "バッテリーの状態"), "cut short, Japanese")
expect(!ScreenText.matches(line: "バッテ…", label: "バッテリーの状態"), "three characters left, Japanese")
expect(!ScreenText.matches(line: "q batt…", label: "battery"), "stray glyph and cut do not combine")
expect(!ScreenText.matches(line: "", label: ""), "an empty label matches nothing")
expect(!ScreenText.matches(line: "q ", label: ""), "an empty label behind a glyph")
expect(!ScreenText.matches(line: " search", label: "search"), "nothing in front of the space is not a stray glyph")
expect(ScreenText.matches(line: ScreenText.fold("Ｑ　Ｓｅａｒｃｈ"), label: ScreenText.fold("Search")), "folded on both sides")
expect(ScreenText.matches(line: ScreenText.fold("Battery Hea…"), label: ScreenText.fold("Battery Health")),
       "folding keeps the ellipsis")

private let wanted = ScreenRules.systemLabels.union(["app store", "battery", "battery health", "more…", "more information"])
expectEqual(ScreenText.label(for: "q search", among: wanted), "search", "stray glyph")
expectEqual(ScreenText.label(for: "siri suggestions", among: wanted), "siri suggestions", "not the shorter header")
expectEqual(ScreenText.label(for: "- app store", among: wanted), "app store", "completion in the search field")
expectEqual(ScreenText.label(for: "q appstore", among: wanted), nil, "typed query")
expectEqual(ScreenText.label(for: "adv pilot", among: wanted), nil, "unwanted line")
expectEqual(ScreenText.label(for: "more…", among: wanted), "more…", "exact equality wins over a longer label")
expectEqual(ScreenText.label(for: "battery…", among: wanted), "battery health", "longest label")
expectEqual(ScreenText.label(for: "batt…", among: ["battles", "battery"]), "battery", "same length: alphabetical")
// A set iterates in another order in every run. An answer taken from that order would pass one draw of sixteen once in
// 16 runs, so there are eight draws.
private func sixteen(_ word: String) -> Set<String> { Set((10..<26).map { "\(word) \($0)" }) }
for word in ["page", "item", "note", "card", "list", "song", "file", "task"] {
    expectEqual(ScreenText.label(for: "\(word)…", among: sixteen(word)), "\(word) 10", "sixteen equally long labels: the first by alphabet")
}
expectEqual(ScreenText.label(for: "page…", among: sixteen("page").union(["page", "page 1", "page 100"])), "page 100", "the longest of many")
expectEqual(ScreenText.label(for: "search", among: []), nil, "nothing wanted")
expectEqual(ScreenText.label(for: "", among: [""]), nil, "empty label")
for line in ["q search", "search", "battery…", "batt…", "more…", "- app store", "q appstore", "the search", "q q search", ""] {
    let fitting = wanted.filter { ScreenText.matches(line: line, label: $0) }
    let chosen = ScreenText.label(for: line, among: wanted)
    expect(chosen.map(fitting.contains) ?? fitting.isEmpty, "label(for:) agrees with matches")
}

// MARK: Vocabulary

private let headerSets = [ScreenRules.topHitHeaders, ScreenRules.suggestionHeaders, ScreenRules.webHeaders,
                          ScreenRules.settingsHeaders, ScreenRules.appHeaders]
expectEqual(ScreenRules.topHitHeaders, ["top hit", "トップヒット", "最佳匹配", "最佳搜索结果", "最佳搜尋結果", "상위 히트"], "top hit")
expectEqual(ScreenRules.suggestionHeaders, ["siri suggestions", "siriからの提案", "siri の提案", "siriの提案",
                                            "siri 建议", "siri建议", "siri 建議", "siri建議"], "suggestions")
expectEqual(ScreenRules.webHeaders, ["suggestions", "候補", "建议", "建議", "제안"], "web")
expectEqual(ScreenRules.settingsHeaders, ["settings", "設定", "设置"], "settings")
expectEqual(ScreenRules.appHeaders, ["applications", "apps", "アプリ", "アプリケーション"], "apps")
expectEqual(ScreenRules.searchWords, ["search", "検索"], "search")
expectEqual(ScreenRules.systemLabels,
            headerSets.reduce(ScreenRules.searchWords) { $0.union($1) }.union(["show more", "cancel", "キャンセル"]), "system labels")
expectEqual(headerSets.reduce(0) { $0 + $1.count }, headerSets.reduce(Set<String>()) { $0.union($1) }.count,
            "a header word is of one kind")
for label in ScreenRules.systemLabels { expectEqual(ScreenText.fold(label), label, "stored folded") }

// MARK: Spotlight and the Home Screen

private let developer = reported(Measured.developerPage, wanting: ["Developer"])
expectEqual(ScreenRules.spotlight(reported(Measured.homeScreen)), .closed, "home screen")
expectEqual(ScreenRules.spotlight(reported(Measured.spotlightOpened)), .suggesting, "just opened")
expectEqual(ScreenRules.spotlight(reported(Measured.settingsTyped)), .results, "Settings typed")
expectEqual(ScreenRules.spotlight(reported(Measured.appStoreTyped)), .results, "AppStore typed")
expectEqual(ScreenRules.spotlight(developer), .closed, "Settings sub page")
expectEqual(ScreenRules.spotlight([]), .closed, "nothing read")
expectEqual(ScreenRules.spotlight([header("suggestions", x: 0.041, midY: 0.274)]), .results, "web suggestions alone")
expectEqual(ScreenRules.spotlight([header("トップヒット", midY: 0.084)]), .results, "Japanese Top Hit")
expectEqual(ScreenRules.spotlight([header("top hit", x: 0.14, midY: 0.084)]), .results, "header starting at 0.14")
expectEqual(ScreenRules.spotlight([header("top hit", x: 0.16, midY: 0.084)]), .closed, "header word starting at 0.16")
expectEqual(ScreenRules.spotlight([header("top hit", midY: 0.49)]), .results, "Top Hit at 0.49")
expectEqual(ScreenRules.spotlight([header("top hit", midY: 0.51)]), .closed, "Top Hit at 0.51")
expectEqual(ScreenRules.spotlight([header("siri suggestions", midY: 0.19)]), .suggesting, "Siri Suggestions at 0.19")
expectEqual(ScreenRules.spotlight([header("siri suggestions", midY: 0.21)]), .closed, "Siri Suggestions at 0.21")
expectEqual(ScreenRules.spotlight([header("siri suggestions", x: 0.16, midY: 0.084)]), .closed, "Siri Suggestions off the margin")
expectEqual(ScreenRules.spotlight(reported(Measured.spotlightOpened) + [header("top hit", midY: 0.3)]), .results,
            "results beat suggestions")
expectEqual(ScreenRules.spotlight([header("settings", midY: 0.274), header("applications", midY: 0.4)]), .closed,
            "only Top Hit and web headers mean results")
expectEqual(ScreenRules.spotlight([mark("top hit", x: 0.15, y: 0.084)]), .closed, "a header word starting at 0.15 is no header")
expectEqual(ScreenRules.spotlight([mark("top hit", x: 0.15.nextDown, y: 0.084)]), .results, "starting a hair left of 0.15")
expectEqual(ScreenRules.spotlight([mark("top hit", x: 0.036, y: 0.5)]), .closed, "Top Hit at 0.5")
expectEqual(ScreenRules.spotlight([mark("top hit", x: 0.036, y: 0.5.nextDown)]), .results, "Top Hit a hair above 0.5")
expectEqual(ScreenRules.spotlight([mark("suggestions", x: 0.041, y: 0.5)]), .closed, "web suggestions at 0.5")
expectEqual(ScreenRules.spotlight([mark("suggestions", x: 0.041, y: 0.5.nextDown)]), .results, "web suggestions a hair above 0.5")
expectEqual(ScreenRules.spotlight([mark("siri suggestions", x: 0.036, y: 0.2)]), .closed, "Siri Suggestions at 0.2")
expectEqual(ScreenRules.spotlight([mark("siri suggestions", x: 0.036, y: 0.2.nextDown)]), .suggesting,
            "Siri Suggestions a hair above 0.2")
expectEqual(ScreenRules.spotlight([guessed(header("top hit", midY: 0.084))]), .results,
            "a header is only looked at, so a guessed one counts")

/// The Search button as the reader reports it: the word behind its magnifier, which is read as a letter. Where and how
/// large it was measured, unless told otherwise.
private func search(midX: Double = 0.503, midY: Double = 0.834, width: Double = 0.144, height: Double = 0.014) -> [TextBox] {
    reported([ocr("q search", midX - width / 2, midY - height / 2, width, height)])
}
expect(ScreenRules.isHomeScreen(reported(Measured.homeScreen)), "home screen")
expect(!ScreenRules.isHomeScreen(reported(Measured.spotlightOpened)), "Spotlight's own search field")
expect(!ScreenRules.isHomeScreen(reported(Measured.settingsTyped)), "Settings typed")
expect(!ScreenRules.isHomeScreen(reported(Measured.appStoreTyped)), "AppStore typed")
expect(!ScreenRules.isHomeScreen(developer), "Settings sub page")
expect(!ScreenRules.isHomeScreen([]), "nothing read")
expect(ScreenRules.isHomeScreen(reported([ocr("q 検索", 0.45, 0.827, 0.1, 0.014)])), "Japanese Search button")
expect(ScreenRules.isHomeScreen(search(midX: 0.47, midY: 0.81)), "top left of the button's zone")
expect(ScreenRules.isHomeScreen(search(midX: 0.53, midY: 0.86)), "bottom right of the button's zone")
expect(!ScreenRules.isHomeScreen(search(midX: 0.39, midY: 0.83)), "left of the zone")
expect(!ScreenRules.isHomeScreen(search(midX: 0.61, midY: 0.83)), "right of the zone")
expect(!ScreenRules.isHomeScreen(search(midX: 0.50, midY: 0.77)), "above the zone")
expect(!ScreenRules.isHomeScreen(search(midX: 0.50, midY: 0.89)), "below the zone")
expect(!ScreenRules.isHomeScreen([guessed(ocr("settings", 0.431, 0.827, 0.144, 0.014))]), "another word in the zone")
expect(!ScreenRules.isHomeScreen(reported(Measured.homeScreen) + [header("siri suggestions", midY: 0.084)]), "Spotlight suggesting")
expect(!ScreenRules.isHomeScreen(reported(Measured.homeScreen) + [header("top hit", midY: 0.084)]), "Spotlight results")

// What an app shows in the button's place must not pass for it: the keys sent next would go to that app.
private let bareWord = ocr("search", 0.431, 0.827, 0.144, 0.014)
expect(!ScreenRules.isHomeScreen(reported([bareWord])), "the bare word: only the Home Screen's button is read with a magnifier in front")
expect(!ScreenRules.isHomeScreen([guessed(bareWord)]), "the same box, read through a tolerance that put nothing in front of it")
private func inButton(_ line: String) -> [TextBox] { reported([ocr(line, 0.431, 0.827, 0.144, 0.014)]) }
expect(ScreenRules.isHomeScreen(inButton("Q Search")), "the magnifier read as a capital letter")
expect(ScreenRules.isHomeScreen(inButton("🔍 Search")), "the magnifier read as a symbol")
expect(ScreenRules.isHomeScreen(inButton("🔍検索")), "a symbol stuck to the Japanese word")
for line in ["Sear…", "Sear...", "my search", "ai search", "Search >", "the search"] {
    expect(!ScreenRules.isHomeScreen(inButton(line)), "\(line) in the button's place: no icon in front of the word")
}
expect(!ScreenRules.isHomeScreen(reported([ocr("検索", 0.45, 0.827, 0.1, 0.014)])), "the bare Japanese word")
expect(!ScreenRules.isHomeScreen(search(height: 20.0 / 844)), "a Search 20 pt tall on a screen of 844 pt")
expect(!ScreenRules.isHomeScreen(reported([ocr("sear…", 0.431, 0.822, 0.144, 20.0 / 844)])), "a word of that height, cut short")
expect(!ScreenRules.isHomeScreen(search(height: 0.028)), "as tall as the text of Spotlight's own search field")
expect(!ScreenRules.isHomeScreen(search(width: 0.221)), "as wide as the text of Spotlight's own search field")

expect(ScreenRules.isHomeScreen(search(width: 0.08)), "a button 0.08 wide")
expect(!ScreenRules.isHomeScreen(search(width: 0.08.nextDown)), "a hair narrower than 0.08")
expect(ScreenRules.isHomeScreen(search(width: 0.20)), "a button 0.20 wide")
expect(!ScreenRules.isHomeScreen(search(width: 0.20.nextUp)), "a hair wider than 0.20")
expect(ScreenRules.isHomeScreen(search(height: 0.022)), "a button 0.022 tall")
expect(!ScreenRules.isHomeScreen(search(height: 0.022.nextUp)), "a hair taller than 0.022")
/// The button in a box whose sizes are binary fractions, which halve and add back without rounding: its centre is the
/// given point to the last digit.
private func searchCentred(_ x: Double, _ y: Double) -> Bool {
    ScreenRules.isHomeScreen(search(midX: x, midY: y, width: 0.125, height: 0.015625))
}
expect(searchCentred(0.46, 0.80), "top left corner of the button's zone")
expect(searchCentred(0.54, 0.87), "bottom right corner of the button's zone")
expect(!searchCentred(0.46.nextDown, 0.80), "a hair left of the zone")
expect(!searchCentred(0.46, 0.80.nextDown), "a hair above the zone")
expect(!searchCentred(0.54.nextUp, 0.87), "a hair right of the zone")
expect(!searchCentred(0.54, 0.87.nextUp), "a hair below the zone")

// MARK: The app among Spotlight's results

expectEqual(appHit(Measured.settingsTyped, "Settings", "設定"), .topHit(Measured.settingsCard.rect), "Settings typed")
expectEqual(appHit(Measured.settingsTyped.filter { $0 != Measured.settingsCard }, "Settings", "設定"), .webOnly,
            "without the card: the web row counts, the candidate bar does not")
expectEqual(appHit([Measured.topHit, Measured.webHeader] + Measured.candidateBar, "Settings", "設定"), .absent, "candidate bar alone")
expectEqual(appHit([header("top hit", midY: 0.45)] + Measured.candidateBar, "Settings", "設定"), .absent,
            "candidate bar close under a Top Hit header")
expectEqual(appHit([Measured.topHit, Measured.settingsWebRow], "Settings", "設定"), .absent,
            "web row whose own header was not read is too far under Top Hit")
private let listRowUnderTopHit = TextBox("settings", Measured.settingsWebRow.rect
    .offsetBy(dx: 0, dy: Measured.topHit.rect.midY - Measured.webHeader.rect.midY))
expectEqual(appHit([Measured.topHit, listRowUnderTopHit], "Settings", "設定"), .absent,
            "a row as close under Top Hit as the web row is under its header: a web site or a contact, not an app's card")
expectEqual(appHit(Measured.spotlightOpened, "Settings", "設定"), .absent, "suggestion grid")
expectEqual(appHit(Measured.spotlightOpened, "Adv Pilot"), .absent, "suggestion grid, first column")
expectEqual(appHit([header("siri suggestions", midY: 0.084), Measured.settingsCard], "Settings", "設定"), .absent,
            "suggested app where the Top Hit card would be")
expectEqual(appHit(Measured.appStoreTyped, "App Store"), .topHit(Measured.appStoreCard.rect), "AppStore typed")
expectEqual(appHit(Measured.appStoreTyped.filter { $0 != Measured.appStoreCard }, "App Store"), .absent,
            "candidate bar and search field")
expectEqual(appHit(Measured.appStoreTyped, "ＡＰＰ  store"), .topHit(Measured.appStoreCard.rect), "names are folded")
expectEqual(appHit(Measured.appStoreTyped, "Settings", "設定"), .absent, "another app is the Top Hit")
expectEqual(ScreenRules.appHit(reported(Measured.appStoreTyped, wanting: ["App Store"]), names: []), .absent, "no names")
expectEqual(appHit(Measured.homeScreen, "Settings", "設定"), .absent, "home screen")
expectEqual(appHit([header("トップヒット", midY: 0.084), ocr("設定", 0.13, 0.201, 0.07, 0.016)], "Settings", "設定"),
            .topHit(rect(0.13, 0.201, 0.07, 0.016)), "Japanese UI")
expectEqual(appHit([Measured.topHit, header("settings", x: 0.041, midY: 0.274)], "Settings", "設定"), .absent,
            "the section of Settings pages is not the app")
expectEqual(appHit([Measured.topHit, header("settings", x: 0.041, midY: 0.274), row("settings", midY: 0.33)], "Settings", "設定"),
            .absent, "a row in the section of Settings pages")

private let top = header("top hit", midY: 0.084)
// Just inside either end of where a card's name may sit under its header; the measured ones are 0.125 and 0.126 under it.
private let near = card("app store", midY: 0.184), far = card("app store", midY: 0.244)
expectEqual(appHit([top, near], "App Store"), .topHit(near.rect), "its centre 0.10 under the header's")
expectEqual(appHit([top, far], "App Store"), .topHit(far.rect), "its centre 0.16 under the header's")
expectEqual(appHit([top, card("app store", midY: 0.174)], "App Store"), .absent, "its centre 0.09 under the header's")
expectEqual(appHit([top, card("app store", midY: 0.254)], "App Store"), .absent, "its centre 0.17 under the header's")
expectEqual(appHit([top, card("app store", midY: 0.114)], "App Store"), .absent, "0.03 under the header: no card has its name there")
expectEqual(appHit([top, card("app store", midY: 0.274)], "App Store"), .absent, "0.19 under the header: no card has its name there")
expectEqual(appHit([top, row("app store", midY: 0.099)], "App Store"), .absent, "0.015 under the header")
expectEqual(appHit([top, row("app store", midY: 0.294)], "App Store"), .absent, "0.21 under the header")
expectEqual(appHit([top, far, near], "App Store"), .topHit(near.rect), "top-most row under the header")
expectEqual(appHit([top, row("app store", midY: 0.099), far], "App Store"), .absent, "only the top-most row can be the Top Hit")
private let secondCard = card("app store", x: 0.313, midY: 0.184)
expectEqual(appHit([top, secondCard, near], "App Store"), .topHit(near.rect), "left one of a pair")
expectEqual(appHit([top, secondCard], "App Store"), .absent, "the name on the second card of the row: Return opens the first")
// No header on the screen is 0.095 above a row at the top of the results area, so an app section shows that end.
expectEqual(appHit([header("applications", midY: 0.05), row("app store", midY: 0.085)], "App Store"), .absent, "above the results area")
expectEqual(appHit([header("applications", midY: 0.05), row("app store", midY: 0.095)], "App Store"),
            .listed(row("app store", midY: 0.095).rect), "top of the results area")
expectEqual(appHit([header("top hit", midY: 0.37), card("app store", midY: 0.49)], "App Store"),
            .topHit(card("app store", midY: 0.49).rect), "bottom of the results area")
expectEqual(appHit([header("top hit", midY: 0.37), card("app store", midY: 0.51)], "App Store"), .absent, "below the results area")
expectEqual(appHit([header("top hit", x: 0.14, midY: 0.084), near], "App Store"), .topHit(near.rect), "header starting at 0.14")
expectEqual(appHit([header("top hit", x: 0.16, midY: 0.084), near], "App Store"), .absent, "header word starting at 0.16")
expectEqual(appHit([top, ocr("settings", 0.322, 0.14, 0.135, 0.016), far], "App Store"), .topHit(far.rect),
            "a header word in the grid's second column heads nothing")
expectEqual(appHit([top, ocr("settings", 0.041, 0.14, 0.135, 0.016), far], "App Store"), .absent,
            "the same word at the margin heads the rows under it")
expectEqual(appHit([near, header("top hit", midY: 0.30)], "App Store"), .absent, "row above every header")
expectEqual(appHit([near], "App Store"), .absent, "row without a header")

/// For hits made by hand, which do not pass through the reader.
private func appStore(among hits: [TextBox]) -> ScreenRules.AppHit { ScreenRules.appHit(hits, names: ["App Store"]) }
private func rowCentred(at y: Double, x: Double = 0.164, headerAt headerY: Double, header: String = "top hit") -> ScreenRules.AppHit {
    appStore(among: [mark(header, x: 0.036, y: headerY), mark("app store", x: x, y: y)])
}
expectEqual(rowCentred(at: 0.09, headerAt: 0.05, header: "applications"), .listed(rect(0.164, 0.09, 0, 0)),
            "a row at 0.09 is in the results area")
expectEqual(rowCentred(at: 0.09.nextDown, headerAt: 0.05, header: "applications"), .absent, "a hair above the results area")
expect(isTopHit(rowCentred(at: 0.50, headerAt: 0.40)), "a row at 0.50 is in the results area")
expectEqual(rowCentred(at: 0.50.nextUp, headerAt: 0.40), .absent, "a hair below the results area")
// Under a header centred at 0.1 the two centres are apart by each bound to the last digit; under the measured 0.084
// they fall a hair short of both.
expect(isTopHit(rowCentred(at: 0.195, headerAt: 0.1)), "0.095 under the header")
expectEqual(rowCentred(at: 0.195.nextDown, headerAt: 0.1), .absent, "a hair less than 0.095 under the header")
expect(isTopHit(rowCentred(at: 0.265, headerAt: 0.1)), "0.165 under the header")
expectEqual(rowCentred(at: 0.265.nextUp, headerAt: 0.1), .absent, "a hair more than 0.165 under the header")
expect(isTopHit(rowCentred(at: 0.209, x: 0.13, headerAt: 0.084)), "a name centred at 0.13 is on the first card")
expectEqual(rowCentred(at: 0.209, x: 0.13.nextDown, headerAt: 0.084), .absent, "a hair left of 0.13")
expect(isTopHit(rowCentred(at: 0.209, x: 0.20, headerAt: 0.084)), "a name centred at 0.20 is on the first card")
expectEqual(rowCentred(at: 0.209, x: 0.20.nextUp, headerAt: 0.084), .absent, "a hair right of 0.20")

private func settingsWord(startingAt x: Double) -> TextBox { ocr("settings", x, 0.201, 0.20, 0.016) }
for word in [0.069, 0.07.nextDown].map(settingsWord(startingAt:)) {
    expectEqual(appHit([Measured.topHit, word], "Settings", "設定"), .absent,
                "a wanted name that is also a header word: left of 0.07 it is the header")
}
for word in [0.07, 0.071].map(settingsWord(startingAt:)) {
    expectEqual(appHit([Measured.topHit, word], "Settings", "設定"), .topHit(word.rect),
                "a wanted name that is also a header word: from 0.07 on it is the app's name")
}

/// The answer for two headers at one height; nil when it follows the order they are reported in.
private func tied(_ one: String, _ other: String) -> ScreenRules.AppHit? {
    let a = header(one, midY: 0.084), b = header(other, x: 0.10, midY: 0.084)
    let answers = [[a, b, near], [b, a, near], [near, b, a]].map(appStore(among:))
    return answers.allSatisfy { $0 == answers[0] } ? answers[0] : nil
}
expectEqual(tied("top hit", "suggestions"), .webOnly, "Top Hit and web suggestions at one height: no Return")
expectEqual(tied("top hit", "applications"), .listed(near.rect), "Top Hit and an app section at one height: a click, no Return")
expectEqual(tied("top hit", "siri suggestions"), .absent, "Top Hit and Siri Suggestions at one height")
expectEqual(tied("top hit", "settings"), .absent, "Top Hit and the section of Settings pages at one height")
expectEqual(tied("applications", "suggestions"), .webOnly, "an app section and web suggestions at one height: no click")
expectEqual(tied("applications", "settings"), .absent, "an app section and the section of Settings pages at one height")
expectEqual(tied("suggestions", "siri suggestions"), .absent, "web suggestions and Siri Suggestions at one height")

private let web = [header("suggestions", x: 0.041, midY: 0.274), row("app store", x: 0.138, midY: 0.328)]
private let listed = row("app store", midY: 0.41)
private let apps = [header("applications", midY: 0.36), row("app store", midY: 0.46), listed]
expectEqual(appHit(web, "App Store"), .webOnly, "web suggestion only")
expectEqual(appHit([top] + web, "App Store"), .webOnly, "the nearest header above decides")
expectEqual(appHit([Measured.webHeader, ocr("app store", 0.5, 0.265, 0.2, 0.017)], "App Store"), .absent,
            "a row on a header's own line is not under it")
expectEqual(appHit(apps, "App Store"), .listed(listed.rect), "top-most row of an app section")
expectEqual(appHit([header("アプリ", midY: 0.36), listed], "App Store"), .listed(listed.rect), "Japanese app section")
expectEqual(appHit(web + apps, "App Store"), .listed(listed.rect), "an app row beats a web suggestion")
expectEqual(appHit([top, near] + web + apps, "App Store"), .topHit(near.rect), "the Top Hit beats both")

// MARK: Only a name the screen spelled out is opened

private let otherApp = ocr("YT Music", 0.087, 0.201, 0.154, 0.015), wantedApp = ocr("Music", 0.102, 0.201, 0.129, 0.016)
expectEqual(appHit([Measured.topHit, otherApp, Measured.webHeader], "Music", "ミュージック"), .absent,
            "the Top Hit is another app: two stray letters, then the wanted name")
expectEqual(appHit([Measured.topHit, ocr("Google M…", 0.087, 0.201, 0.154, 0.015), Measured.webHeader], "Google Maps"), .absent,
            "the Top Hit's name is cut short")
expectEqual(appHit([Measured.topHit, ocr("Calculator", 0.087, 0.201, 0.154, 0.015), header("Applications", midY: 0.31),
                    ocr("Mi Home", 0.2, 0.36, 0.15, 0.016)], "Home", "ホーム"), .absent, "another app in the app section")
expectEqual(appHit([Measured.topHit, wantedApp, Measured.webHeader], "Music", "ミュージック"), .topHit(wantedApp.rect),
            "the wanted app itself is the Top Hit")
expectEqual(appHit([Measured.topHit, otherApp, ocr("Music", 0.2, 0.262, 0.1, 0.016)], "Music", "ミュージック"), .absent,
            "Return opens the card on top, not the wanted app under it")
expectEqual(appHit([Measured.topHit, wantedApp, ocr("q Music", 0.09, 0.262, 0.2, 0.016)], "Music", "ミュージック"),
            .topHit(wantedApp.rect), "a guess under the card is not what Return opens")

expectEqual(appStore(among: [top, guessed(near), far]), .absent, "a guessed card, the name spelled out under it")
expectEqual(appStore(among: [top, near, guessed(far)]), .topHit(near.rect), "the card spelled out, a guess under it")
expectEqual(appStore(among: [guessed(top), near]), .topHit(near.rect),
            "nothing is sent to a header, so a guessed one still heads its rows")
// Two cards of one line, as the grid's labels were measured: one top edge, heights 0.015 and 0.016. Either centre may be
// the higher one.
for (leftHeight, rightHeight) in [(0.015, 0.016), (0.016, 0.015)] {
    let left = ocr("app store", 0.097, 0.201, 0.139, leftHeight), right = ocr("app store", 0.322, 0.201, 0.135, rightHeight)
    expectEqual(appStore(among: [top, left]), .topHit(left.rect), "the first card of a line")
    expectEqual(appStore(among: [top, right]), .absent, "the second card of a line")
    let both = appStore(among: [top, left, right])
    expect(both == .topHit(left.rect) || both == .absent, "two spelled-out cards on one line: the first or none, never the second")
    expectEqual(appStore(among: [top, guessed(left), right]), .absent, "a guess left of the name on its line")
    expectEqual(appStore(among: [top, left, guessed(right)]), .absent, "a guess right of the name on its line")
}
expectEqual(appStore(among: [top, ocr("app store", 0.097, 0.201, 0.139, 0.015), ocr("app store", 0.322, 0.201, 0.135, 0.016)]),
            .topHit(rect(0.097, 0.201, 0.139, 0.015)), "two spelled-out cards as they were measured: the first")
private func guess(startingAt y: Double) -> TextBox { guessed(ocr("app store", 0.4, y, 0.154, 0.016)) }
expectEqual(appStore(among: [top, near, guess(startingAt: near.rect.maxY)]), .absent,
            "a guess that touches the card from below is not clear of its line")
expectEqual(appStore(among: [top, near, guess(startingAt: near.rect.maxY.nextUp)]), .topHit(near.rect),
            "a guess wholly below the card")
expectEqual(appStore(among: [top, guessed(near), header("top hit", midY: 0.30), card("app store", midY: 0.425)]), .absent,
            "a guessed card further up, under a header of its own, is still the first card")

private let appSection = header("applications", midY: 0.36), lower = row("app store", midY: 0.46)
expectEqual(appStore(among: [appSection, guessed(listed)]), .absent, "a guessed row of an app section is not clicked")
expectEqual(appStore(among: [appSection, guessed(listed), lower]), .listed(lower.rect), "the top-most row that spells the name out")
expectEqual(appStore(among: [appSection, guessed(row("app store", x: 0.5, midY: 0.41)), listed]), .listed(listed.rect),
            "a click lands on its own row, whatever stands beside it")
expectEqual(appStore(among: [web[0], guessed(web[1])]), .webOnly, "a guess is enough to see that only the web has the name")

// MARK: A label on the screen

private let whole = rect(0, 0, 1, 1)
private func battery(midX: Double = 0.3, midY: Double) -> TextBox { ocr("battery", midX - 0.1, midY - 0.01, 0.2, 0.02) }
private func found(_ hits: [TextBox], within region: CGRect = whole) -> ScreenRules.LabelMatch {
    ScreenRules.label(hits, labels: ["Battery", "バッテリー"], within: region)
}
private let first = battery(midY: 0.30), kana = ocr("バッテリー", 0.2, 0.29, 0.2, 0.02)
expectEqual(found([first]), .one(first.rect), "one")
expectEqual(found([]), ScreenRules.LabelMatch.none, "nothing read")
expectEqual(found([ocr("wi-fi", 0.2, 0.29, 0.2, 0.02)]), ScreenRules.LabelMatch.none, "another label")
expectEqual(found([kana]), .one(kana.rect), "any alternative")
expectEqual(found([first, battery(midY: 0.60)]), .many(2), "two places")
expectEqual(found([first, battery(midX: 0.308, midY: 0.305)]), .one(first.rect), "read twice, 0.009 apart")
expectEqual(found([battery(midX: 0.308, midY: 0.305), first]), .one(first.rect), "the upper of the two, whatever the order")
expectEqual(found([battery(midX: 0.309, midY: 0.30), first]), .one(first.rect), "the left of the two, whatever the order")
expectEqual(found([first, battery(midY: 0.313)]), .many(2), "0.013 apart")
expectEqual(found([first, battery(midX: 0.31, midY: 0.31)]), .many(2), "0.010 on each axis is 0.014 apart")
// From a centre at 0 the distance to the other one is that one's own coordinate, with nothing rounded.
private let onTopEdge = mark("battery", x: 0.5, y: 0), onLeftEdge = mark("battery", x: 0, y: 0.5)
expectEqual(found([onTopEdge, mark("battery", x: 0.5, y: 0.012)]), .one(onTopEdge.rect), "0.012 apart is one sighting")
expectEqual(found([onLeftEdge, mark("battery", x: 0.012, y: 0.5)]), .one(onLeftEdge.rect), "0.012 apart, side by side")
expectEqual(found([onTopEdge, mark("battery", x: 0.5, y: 0.012.nextUp)]), .many(2), "a hair more than 0.012 apart")
expectEqual(found([battery(midY: 0.32), first, battery(midY: 0.31)]), .one(first.rect), "sightings chain")
expectEqual(found([guessed(first)]), .one(first.rect), "a guess is a sighting too: what may be clicked is the caller's to say")
expectEqual(found([first, guessed(battery(midX: 0.308, midY: 0.305))]), .one(first.rect), "one line read both ways is one sighting")
expectEqual(ScreenRules.label(reported(Measured.homeScreen), labels: ["Search"], within: whole), .one(Measured.homeScreen[0].rect),
            "the Search button, read with its magnifier")
expectEqual(found([first, kana]), .many(2), "two texts in one place")
expectEqual(ScreenRules.label([first], labels: ["  ＢＡＴＴＥＲＹ "], within: whole), .one(first.rect), "labels are folded")
expectEqual(found([first], within: rect(0, 0, 1, 0.295)), ScreenRules.LabelMatch.none, "box reaches in, centre is outside")
expectEqual(found([first], within: rect(0, 0, 1, 0.305)), .one(first.rect), "centre inside")
expectEqual(ScreenRules.label(developer, labels: ["Developer"], within: whole), .one(Measured.developerPage[0].rect),
            "page title")
private let typed = reported(Measured.settingsTyped)
expectEqual(ScreenRules.label(typed, labels: ["Settings"], within: whole), .many(5), "card, web row, candidate bar")
expectEqual(ScreenRules.label(typed, labels: ["Settings"], within: rect(0, 0.09, 1, 0.41)), .many(2), "results area")
expectEqual(ScreenRules.label(typed, labels: ["Settings"], within: rect(0, 0.09, 1, 0.16)), .one(Measured.settingsCard.rect), "card")

// MARK: How much of the picture changed

private func grid(_ width: Int, _ height: Int, rows: Range<Int> = 0..<0, columns: Range<Int>? = nil, gray: UInt8 = 200) -> ProbeLogic.Grid {
    var cells = [UInt8](repeating: 100, count: width * height)
    for y in rows { for x in columns ?? 0..<width { cells[y * width + x] = gray } }
    return ProbeLogic.Grid(width: width, height: height, gray: cells)
}
private let plain = grid(10, 100)
expectEqual(ScreenRules.changed(plain, plain), 0, "same picture")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 0..<100)), 1, "everything")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 0..<6)), 0, "status bar only")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 96..<100)), 0, "home bar only")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 6..<7)), 1.0 / 90, "first row under the status bar")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 95..<96)), 1.0 / 90, "last row above the home bar")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 6..<51)), 0.5, "half of what is compared")
expectEqual(ScreenRules.changed(grid(10, 100, rows: 6..<51), plain), 0.5, "either order")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 0..<100, gray: 115)), 0, "15 levels brighter")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 0..<100, gray: 116)), 1, "16 levels brighter")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 0..<100, gray: 85)), 0, "15 levels darker")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 0..<100, gray: 84)), 1, "16 levels darker")
expectEqual(ScreenRules.changed(plain, grid(10, 99)), 1, "other height")
expectEqual(ScreenRules.changed(plain, grid(9, 100)), 1, "other width")
expectEqual(ScreenRules.changed(plain, grid(20, 50)), 1, "other shape with as many cells")
expectEqual(ScreenRules.changed(plain, ProbeLogic.Grid(width: 20, height: 100, gray: plain.gray)), 1, "claims another width")
expectEqual(ScreenRules.changed(plain, ProbeLogic.Grid(width: 10, height: 50, gray: plain.gray)), 1, "claims another height")
private let torn = ProbeLogic.Grid(width: 10, height: 100, gray: [100, 100, 100])
expectEqual(ScreenRules.changed(plain, torn), 1, "cells missing on one side")
expectEqual(ScreenRules.changed(torn, torn), 1, "cells missing on both sides")
expectEqual(ScreenRules.changed(grid(0, 0), grid(0, 0)), 1, "nothing to compare")
expectEqual(ScreenRules.changed(grid(0, 100), grid(0, 100)), 1, "no columns")
expectEqual(ScreenRules.changed(grid(10, 0), grid(10, 0)), 1, "no rows")
expectEqual(ScreenRules.changed(grid(10, 2), grid(10, 2, rows: 0..<1)), 0.5, "a picture of two rows is compared whole")

private let capture = grid(96, 207)
expectEqual(ScreenRules.changed(capture, grid(96, 207, rows: 0..<12)), 0, "the twelve rows inside the top 6 %")
expectEqual(ScreenRules.changed(capture, grid(96, 207, rows: 12..<13)), 1.0 / 187, "row 12 only reaches into the top 6 %")
expectEqual(ScreenRules.changed(capture, grid(96, 207, rows: 199..<207)), 0, "the eight rows inside the bottom 4 %")
expectEqual(ScreenRules.changed(capture, grid(96, 207, rows: 198..<199)), 1.0 / 187, "row 198 only reaches into the bottom 4 %")

private let inverted = ProbeLogic.Grid(width: -1, height: -1, gray: [0])
expectEqual(ScreenRules.changed(inverted, inverted), 1, "claims a negative size")
private let boundless = ProbeLogic.Grid(width: Int.max, height: 2, gray: [])
expectEqual(ScreenRules.changed(boundless, boundless), 1, "claims more cells than Int can count")
private let wrapped = ProbeLogic.Grid(width: 1 << 32, height: 1 << 32, gray: [])
expectEqual(ScreenRules.changed(wrapped, wrapped), 1, "the claimed size wraps round to the number of cells it has")

// MARK: How much of a band of the picture changed

expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 25..<75), band: 0.25...0.75), 1, "all of the band and nothing else")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 30..<40), band: 0.25...0.75), 0.2, "ten of the band's fifty rows")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 0..<25), band: 0.25...0.75), 0, "everything above the band")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 75..<100), band: 0.25...0.75), 0, "everything below the band")
expectEqual(ScreenRules.changed(grid(10, 100, rows: 30..<40), plain, band: 0.25...0.75), 0.2, "either order")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 0..<6), band: 0...1), 0.06, "a band that takes the status bar in compares it")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 96..<100), band: 0...1), 0.04, "a band that takes the home bar in compares it")
expectEqual(ScreenRules.changed(capture, grid(96, 207, rows: 102..<103), band: 0.5...0.7), 0, "row 102 ends above the band")
expectEqual(ScreenRules.changed(capture, grid(96, 207, rows: 103..<104), band: 0.5...0.7), 1.0 / 42, "row 103 straddles the band's top")
expectEqual(ScreenRules.changed(capture, grid(96, 207, rows: 144..<145), band: 0.5...0.7), 1.0 / 42, "row 144 straddles the band's bottom")
expectEqual(ScreenRules.changed(capture, grid(96, 207, rows: 145..<146), band: 0.5...0.7), 0, "row 145 starts below the band")

private let repainted = grid(10, 100, rows: 0..<100)
expectEqual(ScreenRules.changed(plain, repainted, band: 0.5...0.5), 0, "a band without height between two rows holds none")
expectEqual(ScreenRules.changed(plain, repainted, band: 0.505...0.505), 1, "a band without height inside a row holds that row")
expectEqual(ScreenRules.changed(plain, repainted, band: 1.2...1.5), 0, "a band below the picture")
expectEqual(ScreenRules.changed(plain, repainted, band: -0.5...(-0.2)), 0, "a band above the picture")
expectEqual(ScreenRules.changed(plain, repainted, band: -1...2), 1, "a band that reaches beyond the picture ends with it")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 0..<10), band: -3...0.05), 1, "a band from above the picture down to 0.05")
expectEqual(ScreenRules.changed(plain, grid(10, 100, rows: 90..<100), band: 0.95...3), 1, "a band from 0.95 to below the picture")

// MARK: What changed around a label

/// On the capture the row this label is on, 0.478...0.522 of the height, is rows 98 to 108; a list row is twelve high.
private let target = battery(midY: 0.5).rect
private func cellsChanged(in after: ProbeLogic.Grid, except spots: [CGPoint] = []) -> Int? {
    ScreenRules.changedCells(capture, after, around: target, except: spots)
}
expectEqual(cellsChanged(in: capture), 0, "same picture")
expectEqual(cellsChanged(in: grid(96, 207, rows: 80..<207)), 11 * 94, "a row inserted above the label: all from there down has moved")
expectEqual(cellsChanged(in: grid(96, 207, rows: 98..<110)), 11 * 94, "the label's own row")
expectEqual(cellsChanged(in: grid(96, 207, rows: 86..<98)), 0, "the row above the label")
expectEqual(cellsChanged(in: grid(96, 207, rows: 110..<122)), 0, "the row below the label")
expectEqual(cellsChanged(in: grid(96, 207, rows: 97..<98)), 0, "row 97 ends above 0.478")
expectEqual(cellsChanged(in: grid(96, 207, rows: 98..<99)), 94, "row 98 straddles 0.478")
expectEqual(cellsChanged(in: grid(96, 207, rows: 108..<109)), 94, "row 108 straddles 0.522")
expectEqual(cellsChanged(in: grid(96, 207, rows: 109..<110)), 0, "row 109 starts below 0.522")
expectEqual(ScreenRules.changedCells(grid(96, 207, rows: 98..<110), capture, around: target, except: []), 11 * 94, "either order")
expectEqual(cellsChanged(in: grid(96, 207, rows: 98..<110, gray: 115)), 0, "15 levels brighter")
expectEqual(cellsChanged(in: grid(96, 207, rows: 98..<110, gray: 116)), 11 * 94, "16 levels brighter")
expectEqual(cellsChanged(in: grid(96, 207, rows: 98..<110, gray: 85)), 0, "15 levels darker")
expectEqual(cellsChanged(in: grid(96, 207, rows: 98..<110, gray: 84)), 11 * 94, "16 levels darker")

// The pointer's picture, eight cells across: on the label, where it is now, and further right, where it was.
private let pointer = CGPoint(x: 0.3, y: 0.5), formerPointer = CGPoint(x: 0.72, y: 0.5)
private let dot = grid(96, 207, rows: 100..<108, columns: 25..<33), formerDot = grid(96, 207, rows: 100..<108, columns: 65..<73)
private let bothDots = ProbeLogic.Grid(width: 96, height: 207, gray: zip(dot.gray, formerDot.gray).map(max))
expectEqual(cellsChanged(in: dot, except: [pointer]), 0, "the pointer's own picture")
expectEqual(cellsChanged(in: dot), 64, "the same cells when no pointer is known to be there")
expectEqual(cellsChanged(in: formerDot, except: [pointer]), 64, "the same change away from the pointer")
expectEqual(cellsChanged(in: bothDots, except: [pointer, formerPointer]), 0, "where the pointer is and where it was")
expectEqual(cellsChanged(in: bothDots, except: [formerPointer]), 64, "each spot covers its own surroundings only")
// A spot in the middle of cell (49, 103): the cells whose middles are five cells away at most, on both axes, are 11 x 11.
// The label here is a tile several lines tall, so that all of them are in its rows.
private let midCell = CGPoint(x: 0.515625, y: 0.5), tile = rect(0.2, 0.44, 0.3, 0.12)
private func cellsChangedOnTile(in after: ProbeLogic.Grid, except spots: [CGPoint]) -> Int? {
    ScreenRules.changedCells(capture, after, around: tile, except: spots)
}
private let withinReach = grid(96, 207, rows: 98..<109, columns: 44..<55), oneCellFurther = grid(96, 207, rows: 97..<110, columns: 43..<56)
expectEqual(cellsChangedOnTile(in: withinReach, except: [midCell]), 0, "five cells from the spot")
expectEqual(cellsChangedOnTile(in: oneCellFurther, except: [midCell]), 13 * 13 - 11 * 11, "the ring six cells from the spot")
expectEqual(cellsChangedOnTile(in: withinReach, except: [CGPoint(x: 0.515625.nextUp, y: 0.5)]), 11, "the left column, a hair beyond five cells")
expectEqual(cellsChangedOnTile(in: withinReach, except: [CGPoint(x: 0.515625, y: 0.5.nextUp)]), 11, "the top row, a hair beyond five cells")

private func cellsRepainted(around label: CGRect) -> Int? {
    ScreenRules.changedCells(capture, grid(96, 207, rows: 0..<207), around: label, except: [])
}
expectEqual(cellsRepainted(around: rect(0.2, 0, 0.2, 0.02)), 7 * 94, "a label on the top edge: rows 0 to 6")
expectEqual(cellsRepainted(around: rect(0.2, 0.98, 0.2, 0.02)), 7 * 94, "a label on the bottom edge: rows 200 to 206")
expectEqual(cellsRepainted(around: rect(0.2, -1e300, 0.2, 0.02)), 0, "a label impossibly far above the picture")
expectEqual(cellsRepainted(around: rect(0.2, 1e300, 0.2, 0.02)), 0, "a label impossibly far below the picture")
expectEqual(cellsRepainted(around: CGRect.null), nil, "a box that is nowhere")
// The scroll bar at the right edge comes and goes on its own after a list has moved.
expectEqual(cellsChanged(in: grid(96, 207, rows: 98..<110, columns: 94..<96)), 0, "the last two columns: the scroll bar")
expectEqual(cellsChanged(in: grid(96, 207, rows: 98..<110, columns: 93..<96)), 11, "the column before them counts")
expectEqual(cellsRepainted(around: rect(0.2, -0.5, 0.2, 0.02)), 0, "a label above the picture")
expectEqual(cellsRepainted(around: rect(0.2, 1.5, 0.2, 0.02)), 0, "a label below the picture")
expectEqual(cellsRepainted(around: rect(0, -1, 1, 3)), 207 * 94, "a box taller than the picture")

for (a, b) in [(capture, grid(96, 206)), (capture, grid(95, 207)), (capture, grid(46, 432)), (plain, torn), (torn, torn),
               (grid(0, 0), grid(0, 0)), (inverted, inverted), (boundless, boundless), (wrapped, wrapped)] {
    let sizes = "\(a.width) x \(a.height) with \(a.gray.count) cells against \(b.width) x \(b.height) with \(b.gray.count)"
    expectEqual(ScreenRules.changedCells(a, b, around: target, except: []), nil, "no count for grids that cannot be compared: \(sizes)")
    expectEqual(ScreenRules.changed(a, b, band: 0.25...0.75), 1, "a band of grids that cannot be compared: \(sizes)")
    expectEqual(ScreenRules.changed(a, b, band: 0.5...0.5), 1, "even a band that holds no row: \(sizes)")
}

finish("ScreenRules")
