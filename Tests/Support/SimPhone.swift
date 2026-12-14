import Foundation
import CoreGraphics

// A simulated iPhone for the plan executor's tests. Its screens are laid out from the text lines measured on the test
// device (iPhone 14, iOS 27.2.1, 390 x 844 pt) and its pointer moves as measured there. Time is virtual: it passes only
// when the executor sleeps, reads the screen or sends a command, so a whole plan runs in milliseconds.
//
//     let phone = SimPhone(showing: .app(.chat))          // what is in front when the run starts
//     phone.options.japaneseInput = true                  // options, timing and faults are plain properties
//     PlanExecutor(hands: phone, eyes: phone, clock: phone, calibration: SimPhone.calibration, policy: ...)
//     phone.sent, phone.sideEffects, phone.scene          // afterwards: every command with the true pointer and screen
//
// Every name starts with "Sim": this file is compiled into each test executable next to that test's own helpers.

// MARK: Geometry

enum SimMetrics {
    static let screen = CGSize(width: 390, height: 844)
    /// The reader's downscaled luminance picture of the screen.
    static let columns = 96, rows = 208

    static func points(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX * screen.width, y: box.minY * screen.height,
               width: box.width * screen.width, height: box.height * screen.height)
    }
    static func fraction(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x / screen.width, y: point.y / screen.height) }
}

/// Seeded, so that a run with jitter repeats exactly.
struct SimRandom: Sendable {
    private var state: UInt64
    init(seed: UInt64) { state = (seed &+ 1) &* 0x9E37_79B9_7F4A_7C15 }

    /// -1...1
    mutating func unit() -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Double(state >> 11) / Double(1 << 52) - 1
    }
}

// MARK: What is on the screen

enum SimApp: String, CaseIterable, Sendable {
    case settings = "Settings", chat = "Chat", appStore = "App Store", shelf = "Shelf", browser = "Browser"
    var name: String { rawValue }
    /// Spotlight compares letters and digits only: "AppStore" finds App Store.
    static func searchKey(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
}

enum SimScene: Equatable, Sendable { case home, spotlight, appSwitcher, app(SimApp) }

/// What a click on an area of the screen does.
enum SimEffect: Equatable, Sendable {
    case nothing, openSearch, launch(SimApp), open(String), goBack, toggle(String), sendMessage, openWeb, pressKey, searchInApp
}

struct SimTarget: Equatable, Sendable {
    let label: String
    let box: CGRect
    let effect: SimEffect
}

struct SimPatch: Equatable, Sendable {
    let box: CGRect
    let gray: UInt8
}

/// One screen as displayed: its text lines as the reader finds them (screen fractions, origin top-left), the areas a
/// click acts on, and flat patches that give the picture its shapes.
struct SimScreen: Equatable, Sendable {
    var backdrop: UInt8
    var lines = [TextBox]()
    var targets = [SimTarget]()
    var patches = [SimPatch]()

    init(backdrop: UInt8) { self.backdrop = backdrop }

    mutating func text(_ line: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        lines.append(TextBox(line, CGRect(x: x, y: y, width: width, height: height)))
    }

    mutating func patch(_ x: Double, _ y: Double, _ width: Double, _ height: Double, gray: UInt8) {
        patches.append(SimPatch(box: CGRect(x: x, y: y, width: width, height: height), gray: gray))
    }

    mutating func target(_ label: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ effect: SimEffect) {
        targets.append(SimTarget(label: label, box: CGRect(x: x, y: y, width: width, height: height), effect: effect))
    }

    /// Later targets lie on top of earlier ones.
    func target(at spot: CGPoint) -> SimTarget? { targets.last { $0.box.contains(spot) } }
}

struct SimSpotlight: Equatable, Sendable {
    var query = ""
    /// Japanese input: the letters are typed but not committed, and Return commits them before it opens anything.
    var composing = false
    /// The results have replaced the Siri suggestions.
    var showsResults = false
}

enum SimResults: Equatable, Sendable {
    /// Cards from left to right under "Top Hit". Return opens the first one.
    case topHit([SimApp])
    /// Something else is the Top Hit, and Return opens that; the app is a row under "Applications".
    case listed(SimApp)
    /// Return starts a web search.
    case webOnly
}

// MARK: Layouts (positions as measured; see the Core spec, Module B)

extension SimScreen {
    /// Centres of the four icon columns. The first two were measured (0.166, 0.390); the others continue the grid.
    static let iconColumns = [0.166, 0.390, 0.614, 0.838]

    static func tint(_ name: String) -> UInt8 {
        UInt8(60 + 30 * (name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) } % 6))
    }

    /// An app icon with its name under it, as in the Home Screen grid, the Siri suggestions and the Top Hit card.
    mutating func icon(_ name: String, column: Int, top: Double) {
        let centre = Self.iconColumns[column], width = 0.0165 * Double(name.count)
        patch(centre - 0.077, top, 0.154, 0.071, gray: Self.tint(name))
        text(name, centre - width / 2, top + 0.086, width, 0.016)
        if let app = SimApp(rawValue: name) { target(name, centre - 0.1, top - 0.01, 0.2, 0.12, .launch(app)) }
    }

    /// The title of a page in its navigation bar (measured: "developer" at 0.400, 0.075, 0.211 x 0.020).
    mutating func title(_ title: String) {
        let width = 0.0234 * Double(title.count)
        text(title, 0.5055 - width / 2, 0.075, width, 0.020)
    }

    mutating func keyboard(returnKey: String) {
        patch(0, 0.65, 1, 0.35, gray: 205)
        for (row, keys) in ["q w e r t y u i o p", "a s d f g h j k l", "z x c v b n m"].enumerated() {
            let width = 0.047 * Double(keys.count)
            text(keys, (1 - width) / 2, 0.668 + 0.067 * Double(row), width, 0.022)
        }
        text("123", 0.05, 0.868, 0.08, 0.02)
        text("space", 0.42, 0.868, 0.16, 0.02)
        text(returnKey, 0.82, 0.868, 0.1, 0.02)
        target("keyboard", 0, 0.65, 1, 0.26, .pressKey)
    }

    /// Web search suggestions: a click on a row, or Return without a Top Hit, opens the browser.
    mutating func webSuggestions(for query: String, top: Double) {
        text("Suggestions", 0.041, top, 0.236, 0.017)
        for (index, ending) in ["", " app", " update"].enumerated() {
            let line = query.lowercased() + ending, y = top + 0.052 + 0.055 * Double(index)
            text(line, 0.138, y, 0.0226 * Double(line.count), 0.021)
            target("web suggestion", 0.03, y - 0.017, 0.94, 0.055, .openWeb)
        }
    }

    static func home() -> SimScreen {
        var screen = SimScreen(backdrop: 84)
        screen.text("9:41", 0.11, 0.022, 0.09, 0.016)
        let grid = [["Calendar", "Photos", "Camera", "Maps"], ["Clock", "Weather", "Notes", "Settings"],
                    ["App Store", "Chat", "Shelf", "Adv Pilot"]]
        for (row, names) in grid.enumerated() {
            for (column, name) in names.enumerated() { screen.icon(name, column: column, top: 0.075 + 0.118 * Double(row)) }
        }
        // Measured: the magnifier in the Search button above the dock is read as the letter q.
        screen.patch(0.37, 0.812, 0.26, 0.044, gray: 150)
        screen.text("q Search", 0.431, 0.827, 0.144, 0.014)
        screen.target("Search", 0.37, 0.812, 0.26, 0.044, .openSearch)
        screen.patch(0.04, 0.885, 0.92, 0.1, gray: 120)
        return screen
    }

    /// `results` nil: the Siri suggestions are still shown. `candidate` is what the keyboard offers for the letters
    /// being composed.
    static func spotlight(_ search: SimSpotlight, results: SimResults?, candidate: String) -> SimScreen {
        var screen = SimScreen(backdrop: 36)
        var completion: String?
        switch results {
        case nil:
            screen.text("Siri Suggestions", 0.036, 0.073, 0.308, 0.021)
            screen.text("Show More", 0.748, 0.073, 0.216, 0.021)
            for (column, name) in ["Adv Pilot", "Settings", "Photos", "Camera"].enumerated() {
                screen.icon(name, column: column, top: 0.115)
            }
        case .topHit(let apps):
            screen.text("Top Hit", 0.036, 0.073, 0.144, 0.022)
            for (column, app) in apps.prefix(4).enumerated() { screen.icon(app.name, column: column, top: 0.115) }
            screen.webSuggestions(for: search.query, top: 0.265)
            completion = apps.first?.name
        case .listed(let app):
            screen.text("Top Hit", 0.036, 0.073, 0.144, 0.022)
            screen.icon("Tips", column: 0, top: 0.115)
            screen.text("Applications", 0.036, 0.265, 0.27, 0.02)
            screen.patch(0.051, 0.305, 0.075, 0.039, gray: Self.tint(app.name))
            screen.text(app.name, 0.164, 0.317, 0.0205 * Double(app.name.count), 0.02)
            screen.target(app.name, 0.03, 0.296, 0.94, 0.06, .launch(app))
            screen.webSuggestions(for: search.query, top: 0.385)
        case .webOnly:
            screen.webSuggestions(for: search.query, top: 0.073)
        }
        if search.query.isEmpty {
            screen.text("q Search", 0.051, 0.551, 0.221, 0.028)
        } else {
            screen.text("q " + search.query, 0.055, 0.555, 0.264, 0.025)
            if let completion { screen.text("- " + completion, 0.348, 0.557, 0.222, 0.020) }
        }
        if search.composing {
            // Measured: the candidates repeat the name below the results area, at 0.514 and in the bar at 0.625.
            if results != nil { screen.text(candidate, 0.035, 0.514, 0.196, 0.021) }
            for (x, width) in [(0.025, 0.197), (0.261, 0.191), (0.492, 0.246)] { screen.text(candidate, x, 0.625, width, 0.024) }
        }
        screen.keyboard(returnKey: "go")
        return screen
    }

    static func appSwitcher(_ recent: [SimApp]) -> SimScreen {
        var screen = SimScreen(backdrop: 18)
        for (index, app) in recent.prefix(2).enumerated() {
            let x = 0.08 + 0.46 * Double(index)
            screen.text(app.name, x + 0.08, 0.115, 0.0165 * Double(app.name.count), 0.016)
            screen.patch(x, 0.15, 0.42, 0.6, gray: UInt8(200 - 50 * index))
            screen.target(app.name, x, 0.15, 0.42, 0.6, .launch(app))
        }
        return screen
    }

    /// A conversation with the text field focused: letters go into the draft, Return and the Send button send it,
    /// and what was sent joins the conversation.
    static func chat(draft: String, sent: [String]) -> SimScreen {
        var screen = SimScreen(backdrop: 250)
        screen.title("Team Chat")
        let received = ["Lunch at noon?", "Sounds good", "See you there"]
        for (index, bubble) in (received + sent.suffix(2)).enumerated() {
            let mine = index % 2 == 1 || index >= received.count
            let width = 0.0205 * Double(bubble.count), x = mine ? 0.93 - width : 0.07
            screen.patch(x - 0.02, 0.15 + 0.075 * Double(index), width + 0.04, 0.045, gray: mine ? 110 : 225)
            screen.text(bubble, x, 0.162 + 0.075 * Double(index), width, 0.02)
        }
        let field = draft.isEmpty ? "Message" : draft
        screen.patch(0.04, 0.538, 0.74, 0.05, gray: 232)
        screen.text(field, 0.07, 0.553, 0.0205 * Double(field.count), 0.02)
        screen.patch(0.81, 0.538, 0.15, 0.05, gray: 90)
        screen.text("Send", 0.845, 0.553, 0.082, 0.02)
        screen.target("Send", 0.81, 0.538, 0.15, 0.05, .sendMessage)
        screen.keyboard(returnKey: "return")
        return screen
    }

    /// An app that puts a Search button, magnifier and all, where the Home Screen has one, and heads its search page
    /// "Suggestions": as close to the Home Screen and to Spotlight as an app's own screens get.
    static func shelf(searching: Bool, typed: String) -> SimScreen {
        var screen = SimScreen(backdrop: 246)
        if searching {
            screen.text("Suggestions", 0.041, 0.073, 0.236, 0.017)
            for (index, row) in ["Recently Added", "Top Rated"].enumerated() {
                screen.text(row, 0.138, 0.125 + 0.055 * Double(index), 0.0226 * Double(row.count), 0.021)
            }
            screen.text(typed.isEmpty ? "q Search" : "q " + typed, 0.051, 0.551, 0.221, 0.028)
            screen.keyboard(returnKey: "search")
        } else {
            screen.text("Shelf", 0.041, 0.092, 0.19, 0.036)
            for (index, row) in ["Reading List", "Favorites", "History"].enumerated() {
                screen.patch(0.041, 0.17 + 0.09 * Double(index), 0.918, 0.075, gray: 255)
                screen.text(row, 0.082, 0.197 + 0.09 * Double(index), 0.0205 * Double(row.count), 0.02)
            }
            screen.patch(0.37, 0.812, 0.26, 0.044, gray: 190)
            screen.text("q Search", 0.431, 0.827, 0.144, 0.014)
            screen.target("Search", 0.37, 0.812, 0.26, 0.044, .searchInApp)
        }
        return screen
    }

    static func appStore() -> SimScreen {
        var screen = SimScreen(backdrop: 252)
        screen.text("Today", 0.041, 0.1, 0.2, 0.04)
        for (index, card) in ["Apps We Love", "Game of the Day"].enumerated() {
            screen.patch(0.05, 0.17 + 0.36 * Double(index), 0.9, 0.33, gray: UInt8(130 + 45 * index))
            screen.text(card, 0.09, 0.2 + 0.36 * Double(index), 0.0205 * Double(card.count), 0.02)
        }
        for (index, tab) in ["Today", "Games", "Apps", "Arcade", "Search"].enumerated() {
            screen.text(tab, 0.05 + 0.19 * Double(index), 0.955, 0.0165 * Double(tab.count), 0.012)
        }
        return screen
    }

    static func browser() -> SimScreen {
        var screen = SimScreen(backdrop: 232)
        screen.text("Search results", 0.07, 0.14, 0.29, 0.02)
        for index in 0..<4 { screen.patch(0.05, 0.2 + 0.16 * Double(index), 0.9, 0.13, gray: 255) }
        return screen
    }
}

// MARK: The Settings app

struct SimRow: Equatable, Sendable {
    var label: String
    var detail = ""
    /// A click opens the page of the same name. False: the row only shows a value.
    var opens = true
    /// A click changes a setting.
    var toggles = false
    var gapBefore = false
}

struct SimTile: Equatable, Sendable {
    /// A tile wraps its label onto two lines ("Low Power" / "Mode").
    var lines: [String]
    var toggles = false
}

struct SimPage: Equatable, Sendable {
    var title: String
    var largeTitle = false
    var icons = true
    /// Plain lines at the top of the page, above its tiles and rows.
    var intro = [String]()
    var tiles = [SimTile]()
    var rows: [SimRow]
}

struct SimSettings: Sendable {
    /// 52 pt, a list row with an icon.
    static let rowHeight = 0.0616
    static let groupGap = 0.035
    static let tilesHeight = 0.13
    static let introLine = 0.045
    /// Lines between the navigation bar and the bottom edge are on screen.
    static let visible = 0.115...0.97

    var pages = SimSettings.stockPages
    /// Titles from the first page to the one shown. The app reopens where it was left.
    var path = ["Settings"]
    /// Points each page is scrolled by.
    var scrolled = [String: Double]()
    /// Labels of the switches and tiles that are on. A click on one changes the picture as on the phone, where a
    /// switch is 51 x 31 pt.
    var switchedOn = Set<String>()

    var page: SimPage {
        let title = path.last ?? "Settings"
        return pages[title] ?? SimPage(title: title, icons: false, rows: [
            SimRow(label: "Overview", opens: false, gapBefore: true), SimRow(label: "Options", opens: false),
            SimRow(label: "Learn More", opens: false),
        ])
    }

    /// Points the page can be scrolled by before its last row reaches the bottom.
    var furthestScroll: Double {
        let page = self.page
        let height = Self.introLine * Double(page.intro.count) + (page.tiles.isEmpty ? 0 : Self.tilesHeight)
            + page.rows.reduce(0) { $0 + Self.rowHeight + ($1.gapBefore ? Self.groupGap : 0) } + 0.06
        return max(0, Self.contentTop(page) + height - 1) * SimMetrics.screen.height
    }

    mutating func insert(_ row: SimRow, on title: String, before label: String) {
        guard var page = pages[title] else { return }
        page.rows.insert(row, at: page.rows.firstIndex { $0.label == label } ?? page.rows.count)
        pages[title] = page
    }

    private static func contentTop(_ page: SimPage) -> Double { page.largeTitle ? 0.16 : 0.13 }

    func screen() -> SimScreen {
        let page = self.page, lift = (scrolled[page.title] ?? 0) / SimMetrics.screen.height
        var screen = SimScreen(backdrop: 242)
        // A large title scrolls away with the list and is replaced by the small one in the bar.
        if page.largeTitle, lift < 0.03 {
            screen.text(page.title, 0.041, 0.092 - lift, 0.0385 * Double(page.title.count), 0.036)
        } else {
            screen.title(page.title)
        }
        if path.count > 1 {
            screen.patch(0.045, 0.066, 0.06, 0.032, gray: 200)
            screen.target("back", 0.03, 0.055, 0.11, 0.05, .goBack)
        }
        var top = Self.contentTop(page) - lift
        for line in page.intro {
            if Self.visible.contains(top + 0.012) { screen.text(line, 0.082, top + 0.012, 0.0205 * Double(line.count), 0.02) }
            top += Self.introLine
        }
        if !page.tiles.isEmpty {
            let width = 0.918 / Double(page.tiles.count)
            for (index, tile) in page.tiles.enumerated() where Self.visible.contains(top + 0.035) {
                let x = 0.041 + width * Double(index), name = tile.lines.joined(separator: " ")
                screen.patch(x, top + 0.015, width - 0.02, Self.tilesHeight - 0.03, gray: 255)
                if tile.toggles { screen.patch(x + width - 0.17, top + 0.03, 0.13, 0.037, gray: switchedOn.contains(name) ? 96 : 214) }
                for (line, words) in tile.lines.enumerated() {
                    screen.text(words, x + 0.04, top + 0.035 + 0.024 * Double(line), 0.0205 * Double(words.count), 0.02)
                }
                screen.target(name, x, top + 0.015, width - 0.02, Self.tilesHeight - 0.03, tile.toggles ? .toggle(name) : .nothing)
            }
            top += Self.tilesHeight
        }
        for row in page.rows {
            if row.gapBefore { top += Self.groupGap }
            defer { top += Self.rowHeight }
            let textTop = top + 0.0208
            guard Self.visible.contains(textTop), Self.visible.contains(textTop + 0.02) else { continue }
            screen.patch(0.041, top, 0.918, Self.rowHeight, gray: 255)
            if page.icons { screen.patch(0.051, top + 0.011, 0.075, 0.039, gray: SimScreen.tint(row.label)) }
            screen.text(row.label, page.icons ? 0.164 : 0.082, textTop, 0.0205 * Double(row.label.count), 0.02)
            if row.toggles { screen.patch(0.8, top + 0.012, 0.13, 0.037, gray: switchedOn.contains(row.label) ? 96 : 214) }
            if !row.detail.isEmpty {
                let width = 0.0205 * Double(row.detail.count)
                screen.text(row.detail, (row.toggles ? 0.78 : 0.92) - width, textTop, width, 0.02)
            }
            let effect: SimEffect = row.toggles ? .toggle(row.label) : row.opens ? .open(row.label) : .nothing
            screen.target(row.label, 0.041, top, 0.918, Self.rowHeight, effect)
        }
        return screen
    }
}

extension SimSettings {
    private static func grouped(_ groups: [[String]]) -> [SimRow] {
        groups.flatMap { group in group.enumerated().map { SimRow(label: $0.element, gapBefore: $0.offset == 0) } }
    }

    /// English Settings as on the test device: a first page taller than the screen, General, About and Battery.
    static let stockPages: [String: SimPage] = {
        var root = SimPage(title: "Settings", largeTitle: true, rows: grouped([
            ["Airplane Mode", "Wi-Fi", "Bluetooth", "Cellular", "Personal Hotspot", "Battery", "VPN"],
            ["General", "Accessibility", "Camera", "Control Center", "Display & Brightness", "Home Screen & App Library",
             "Search", "Siri", "StandBy", "Wallpaper"],
            ["Notifications", "Sounds & Haptics", "Focus", "Screen Time"],
            ["Face ID & Passcode", "Emergency SOS", "Privacy & Security"],
            ["Game Center", "iCloud", "Wallet & Apple Pay"],
            ["Apps"],
        ]))
        root.rows[0].toggles = true
        let general = SimPage(title: "General", rows: grouped([
            ["About", "Software Update", "iPhone Storage"], ["AppleCare & Warranty"],
            ["AirDrop", "AirPlay & Continuity", "Picture in Picture", "CarPlay"],
            ["AutoFill & Passwords", "Background App Refresh", "Date & Time", "Dictionary", "Fonts", "Keyboard",
             "Language & Region", "TV Provider"],
            ["VPN & Device Management"], ["Legal & Regulatory"], ["Transfer or Reset iPhone", "Shut Down"],
        ]))
        let facts = [("Name", "iPhone"), ("iOS Version", "27.2.1"), ("Model Name", "iPhone 14"), ("Model Number", "A0000"),
                     ("Songs", "0"), ("Videos", "0"), ("Photos", "0"), ("Applications", "0"), ("Capacity", "128 GB"),
                     ("Available", "64 GB")]
        let about = SimPage(title: "About", icons: false, rows: facts.enumerated().map {
            SimRow(label: $0.element.0, detail: $0.element.1, opens: false, gapBefore: $0.offset % 4 == 0)
        })
        let battery = SimPage(title: "Battery", icons: false, intro: ["80%", "Last charged to 80%"],
                              tiles: [SimTile(lines: ["Battery Health", "Normal"]), SimTile(lines: ["Low Power", "Mode"], toggles: true)],
                              rows: [SimRow(label: "View All Battery Usage", gapBefore: true)])
        return ["Settings": root, "General": general, "About": about, "Battery": battery]
    }()
}

// MARK: The pointer

struct SimPointer: Sendable {
    /// Points per mouse unit at 9 units per report, as measured.
    static let gain = 0.78
    /// The display's corner radius. The pointer cannot enter the rounded corners, which is why `home` leaves it at
    /// (47, 0) and `home down` at (47, 844).
    static let cornerRadius = 47.0

    var position = CGPoint(x: 195, y: 422)
    /// This run's gain relative to the measured one. 0.95...1.05 was seen between runs on the device.
    var gainError = 1.0
    /// Largest share by which a single move differs from the run's gain (Bluetooth bunches reports).
    var jitter = 0.01

    /// How much further a unit travels than at speed 9: iOS accelerates the pointer by report size (measured at 20 and 40).
    static func acceleration(at speed: Int) -> Double {
        let known = [(9.0, 1.0), (20.0, 1.25), (40.0, 2.2)], s = Double(speed)
        guard s > known[0].0 else { return 1 }
        for (lower, upper) in zip(known, known.dropFirst()) where s <= upper.0 {
            return lower.1 + (upper.1 - lower.1) * (s - lower.0) / (upper.0 - lower.0)
        }
        return known[2].1 * s / known[2].0
    }

    mutating func slam(down: Bool) { position = Self.held(CGPoint(x: -1e5, y: down ? 1e5 : -1e5)) }

    mutating func move(dx: Int, dy: Int, speed: Int, random: inout SimRandom) {
        let perUnit = Self.gain * Self.acceleration(at: speed) * gainError
        let x = Double(dx) * perUnit * (1 + jitter * random.unit()), y = Double(dy) * perUnit * (1 + jitter * random.unit())
        position = Self.held(CGPoint(x: position.x + x, y: position.y + y))
    }

    /// The nearest place on the display, which has rounded corners.
    static func held(_ point: CGPoint) -> CGPoint {
        let size = SimMetrics.screen, radius = cornerRadius
        let y = min(max(point.y, 0), size.height)
        let intoCorner = y < radius ? radius - y : y > size.height - radius ? y - (size.height - radius) : 0
        let inset = radius - (radius * radius - intoCorner * intoCorner).squareRoot()
        return CGPoint(x: min(max(point.x, inset), size.width - inset), y: y)
    }
}

/// What iOS makes of a press, a move and a release. Measured: a stroke from the bottom edge over 86 % of the height
/// goes Home and a short one opens the App Switcher (the line between them is drawn at half the height here); 300 units
/// to the right from the left edge go back a page; a drag anywhere else moves a list.
enum SimGesture: Equatable, Sendable {
    case goHome, appSwitcher, back, drag(up: Double), none
    /// A lifted finger lets a list glide on: 140 pt of drag carried it about half a screen.
    static let momentum = 3.0

    init(from start: CGPoint, to end: CGPoint) {
        let size = SimMetrics.screen, up = start.y - end.y, right = end.x - start.x
        if start.y >= size.height - 3, up >= 0.06 * size.height {
            self = up >= 0.5 * size.height ? .goHome : .appSwitcher
        } else if start.x <= 2, right >= 150 {
            self = .back
        } else if abs(up) >= 20, abs(up) > abs(right) {
            self = .drag(up: up)
        } else {
            self = .none
        }
    }
}

// MARK: The picture

enum SimPicture {
    /// How far a blob's gray is from what lies under it: far above the 16 levels the detectors ask for.
    private static let contrast = 100

    private static func cells(_ box: CGRect) -> (columns: Range<Int>, rows: Range<Int>) {
        func span(_ from: Double, _ to: Double, _ count: Int) -> Range<Int> {
            let first = min(max(Int((from * Double(count) - 0.5).rounded(.up)), 0), count)
            let end = min(max(Int((to * Double(count) - 0.5).rounded(.up)), first), count)
            return first..<end
        }
        return (span(box.minX, box.maxX, SimMetrics.columns), span(box.minY, box.maxY, SimMetrics.rows))
    }

    /// The screen without the pointer: patches as flat areas, text as bars whose shade follows the letters, so that two
    /// different labels in the same place give different pictures.
    static func draw(_ screen: SimScreen) -> [UInt8] {
        var gray = [UInt8](repeating: screen.backdrop, count: SimMetrics.columns * SimMetrics.rows)
        for patch in screen.patches {
            let area = cells(patch.box)
            for y in area.rows { for x in area.columns { gray[y * SimMetrics.columns + x] = patch.gray } }
        }
        for line in screen.lines {
            let area = cells(line.rect), letters = Array(line.text.unicodeScalars)
            guard !area.columns.isEmpty, !letters.isEmpty else { continue }
            for x in area.columns {
                let letter = letters[(x - area.columns.lowerBound) * letters.count / area.columns.count]
                let shade = UInt8(letter.value % 3) * 18
                for y in area.rows {
                    let cell = y * SimMetrics.columns + x
                    gray[cell] = gray[cell] > 127 ? 40 + shade : 215 - shade
                }
            }
        }
        return gray
    }

    /// A round blob (the pointer is about 6 cells across) drawn over the picture at a screen fraction.
    static func stamp(_ centre: CGPoint, radius: Double, on gray: inout [UInt8]) {
        let x = centre.x * Double(SimMetrics.columns), y = centre.y * Double(SimMetrics.rows)
        let columns = max(0, Int(x - radius))..<min(SimMetrics.columns, Int(x + radius) + 1)
        let rows = max(0, Int(y - radius))..<min(SimMetrics.rows, Int(y + radius) + 1)
        guard !columns.isEmpty, !rows.isEmpty else { return }
        for row in rows {
            for column in columns where hypot(Double(column) + 0.5 - x, Double(row) + 0.5 - y) <= radius {
                let cell = row * SimMetrics.columns + column
                gray[cell] = gray[cell] > 127 ? gray[cell] - UInt8(contrast) : gray[cell] + UInt8(contrast)
            }
        }
    }
}

// MARK: Settings of a simulated run

struct SimOptions: Sendable {
    /// A Japanese input source is active: typed letters are composing, the first Return only commits them, and a
    /// Space is swallowed.
    var japaneseInput = false
    /// The pointer is missing from this many frames, counted from the first one captured.
    var pointerHiddenFrames = 0
    /// Centre (screen fractions) of something that moves from frame to frame ...
    var movingBlob: CGPoint?
    /// ... and its radius in cells of the picture: 2.5 is a spinner, 20 a video (a twelfth of the screen).
    var movingBlobRadius = 2.5
    /// A reading carries the text and picture of the frame before the one it is stamped with.
    var readingsLag = false
    /// The pointer resting on a line of text keeps the reader from seeing that line.
    var pointerHidesLabels = true
}

/// Seconds. The defaults sit inside what the executor's waits were tuned for on the device.
struct SimTiming: Sendable {
    /// A text reading took 0.15...0.35 s on the device.
    var readLatency = 0.3
    /// How long the reader may still be busy with the frame before.
    var readerSlack = 0.05
    /// Frames keep arriving 20...35 times a second, also from a screen that does not change.
    var frameInterval = 1.0 / 30
    /// A command's way to the board and its answer back.
    var radio = 0.03
    /// Per mouse report and per typed character: the board answers once the last one is out.
    var report = 0.008
    var keystroke = 0.016
    /// `home` and `home down`: the run into the corner.
    var slam = 0.3
    /// How long the pointer has to stay put after a click for it to count as a tap. Measured: 0.15 s was the least
    /// that registered; a pointer that moves off sooner turns the tap into a drag.
    var tapHold = 0.15
    var spotlightOpens = 0.3
    /// Spotlight's results after the last letter.
    var results = 0.4
    /// An app after Return or a click on it.
    var launch = 0.5
    var pageTurn = 0.3
    var homeGesture = 0.4
}

struct SimFaults: Sendable {
    /// Cmd-Space presses that get lost on the way.
    var lostShortcuts = 0
    /// Home strokes that register as too short: the App Switcher opens instead.
    var shortHomeStrokes = 0
    /// Spotlight then has the name only among its web suggestions.
    var notInstalled = Set<SimApp>()
    /// Another app whose card Spotlight puts first, left of the one typed for. Return opens the first card.
    var rankedFirst: SimApp?
    /// Something else is the Top Hit and the app is a row under "Applications".
    var listedUnderApplications = false
    /// The board does not answer commands that start with this text ...
    var unanswered: String?
    /// ... after having answered this many of them.
    var answeredFirst = 0
}

/// What a run did to the phone beyond moving between screens. A plan can ask for some of it (TYPE, ENTER, a tap on
/// a switch); the rest nobody asked for.
enum SimSideEffect: Equatable, Sendable {
    case typedInto(SimScene), returnInto(SimScene), messageSent, settingChanged(String), webOpened, keyTapped
}

/// One command as it was sent: where the pointer truly was and what the screen showed at that moment.
struct SimRecord: Sendable {
    let command: String
    let at: Double
    /// The plan step at work, nil before the first one.
    let step: Int?
    let pointer: CGPoint
    let scene: SimScene
    let screen: SimScreen
    /// For a click: the area that received it, nil when it fell on nothing that reacts.
    var hit: SimTarget?
    /// For a flick: what iOS made of it.
    var gesture: SimGesture?
    /// False when the board did not answer: the command never reached the phone.
    var answered = true

    func starts(with words: String) -> Bool { command == words || command.hasPrefix(words + " ") }
}

enum SimRefusal: Error { case noAnswer, malformed, runaway }

// MARK: The phone

@MainActor
final class SimPhone: PilotHands, PilotEyes, PilotClock {
    /// What the executor is told about the pointer: the measured corners and gain. The phone's own gain may differ.
    static let calibration = PointerCalibration(screen: SimMetrics.screen, home: CGPoint(x: 47, y: 0),
                                                homeDown: CGPoint(x: 47, y: 844), gainX: SimPointer.gain, gainY: SimPointer.gain)

    var options = SimOptions()
    var timing = SimTiming()
    var faults = SimFaults()
    var settings = SimSettings()
    var pointer = SimPointer()
    /// What sits unsent in the chat app's text field.
    var chatDraft = "On my way"
    private(set) var chatSent = [String]()
    /// Called with each command before it is recorded and carried out: the place to cancel a run, move a list or end
    /// the capture at an exact moment.
    var beforeSend: ((String) -> Void)?
    /// The plan step at work, for the records (set from `PlanExecutor.onStep`).
    var step: Int?

    private(set) var scene: SimScene
    private(set) var now = 1_000.0
    private(set) var sent = [SimRecord]()
    private(set) var sideEffects = [SimSideEffect]()
    private(set) var framesCaptured = 0
    /// Nil until the executor has said which labels it wants.
    private(set) var wanted: Set<String>?

    private enum Change { case show(SimScene), answer(Int), push(String), pop, glide(String, to: Double), tap(SimEffect) }
    private struct Frame { let at: Double; let lines: [TextBox]; let grid: ProbeLogic.Grid }

    private var spotlight = SimSpotlight()
    /// Return or a click has started this app; it is not in front yet.
    private var launching: SimApp?
    private var shelf = (searching: false, typed: "")
    private var recent = [SimApp]()
    private var pending = [(at: Double, change: Change)]()
    private var timesTyped = 0
    private var captureEnds: Double?
    private var lastFrame: Frame?
    private var handedOut: Frame?
    private var drawn: (screen: SimScreen, gray: [UInt8])?
    private var random: SimRandom

    init(showing scene: SimScene = .home, seed: UInt64 = 1) {
        self.scene = scene
        random = SimRandom(seed: seed)
        if case .app(let app) = scene { recent = [app] }
    }

    var screen: SimScreen {
        switch scene {
        case .home: return .home()
        case .spotlight:
            return .spotlight(spotlight, results: spotlight.showsResults ? results : nil, candidate: spelled?.name ?? spotlight.query)
        case .appSwitcher: return .appSwitcher(recent)
        case .app(.settings): return settings.screen()
        case .app(.chat): return .chat(draft: chatDraft, sent: chatSent)
        case .app(.shelf): return .shelf(searching: shelf.searching, typed: shelf.typed)
        case .app(.appStore): return .appStore()
        case .app(.browser): return .browser()
        }
    }

    /// The clicks that reached the phone.
    var clicks: [SimRecord] { sent.filter { $0.command == "click" && $0.answered } }
    func count(of words: String) -> Int { sent.filter { $0.starts(with: words) }.count }

    /// The capture ends (the user stops the recording, the phone locks) this many seconds from now.
    func endCapture(in seconds: Double = 0) { captureEnds = now + seconds }

    // MARK: PilotClock

    func sleep(_ seconds: Double) async { pass(seconds) }

    private func pass(_ seconds: Double) { pass(until: now + seconds) }

    private func pass(until time: Double) {
        while let next = pending.indices.filter({ pending[$0].at <= time }).min(by: { pending[$0].at < pending[$1].at }) {
            let due = pending.remove(at: next)
            now = max(now, due.at)
            apply(due.change)
        }
        now = max(now, time)
    }

    private func schedule(_ change: Change, in seconds: Double) {
        if seconds <= 0 { apply(change) } else { pending.append((now + seconds, change)) }
    }

    private func apply(_ change: Change) {
        switch change {
        case .show(let next):
            if next == .spotlight, scene != .spotlight { spotlight = SimSpotlight() }
            scene = next
            launching = nil
            if case .app(let app) = next { recent.removeAll { $0 == app }; recent.insert(app, at: 0) }
        case .answer(let typed):
            if typed == timesTyped, scene == .spotlight { spotlight.showsResults = true }
        case .push(let title): settings.path.append(title)
        case .pop: if settings.path.count > 1 { settings.path.removeLast() }
        case .glide(let title, let offset): settings.scrolled[title] = offset
        case .tap(let effect): press(effect)
        }
    }

    // MARK: PilotHands

    func send(_ command: String) async throws {
        beforeSend?(command)
        sent.append(SimRecord(command: command, at: now, step: step, pointer: pointer.position, scene: scene, screen: screen))
        // A loop in the code under test must end the test, not hang it.
        guard sent.count <= 3_000 else { throw SimRefusal.runaway }
        if let unanswered = faults.unanswered, command.hasPrefix(unanswered) {
            if faults.answeredFirst == 0 {
                sent[sent.count - 1].answered = false
                pass(timing.radio)
                throw SimRefusal.noAnswer
            }
            faults.answeredFirst -= 1
        }
        try carryOut(command)
    }

    private func carryOut(_ command: String) throws {
        let words = command.split(separator: " ").map(String.init)
        switch words.first {
        case "reset" where words.count == 1:
            pass(timing.radio)
        case "home" where command == "home" || command == "home down":
            dropUnfinishedTap()
            pointer.slam(down: words.count == 2)
            pass(timing.radio + timing.slam)
        case "move", "flick":
            let numbers = words.dropFirst().compactMap { Int($0) }
            guard words.count == 4, numbers.count == 3, numbers[2] > 0 else { throw SimRefusal.malformed }
            dropUnfinishedTap()
            let from = pointer.position
            pointer.move(dx: numbers[0], dy: numbers[1], speed: numbers[2], random: &random)
            pass(timing.radio + timing.report * Double(max(abs(numbers[0]), abs(numbers[1])) / numbers[2] + 1))
            if words[0] == "flick" { gesture(from: from, to: pointer.position) }
        case "click" where words.count == 1:
            click()
        case "key" where command == "key cmd+space":
            pass(timing.radio)
            // Measured: the shortcut opens Spotlight on the Home Screen and does nothing inside apps.
            guard scene == .home else { return }
            if faults.lostShortcuts > 0 { faults.lostShortcuts -= 1 } else { schedule(.show(.spotlight), in: timing.spotlightOpens) }
        case "key" where command == "key enter":
            pass(timing.radio)
            pressReturn()
        // Measured: over Bluetooth Cmd-H and the mouse wheel are answered and do nothing.
        case "key" where command == "key cmd+h", "scroll":
            pass(timing.radio)
        case "type" where command.count > 5:
            type(String(command.dropFirst(5)))
        default:
            throw SimRefusal.malformed
        }
    }

    private func gesture(from start: CGPoint, to end: CGPoint) {
        var made = SimGesture(from: start, to: end)
        if made == .goHome, faults.shortHomeStrokes > 0 {
            faults.shortHomeStrokes -= 1
            made = .appSwitcher
        }
        sent[sent.count - 1].gesture = made
        switch made {
        case .goHome: leave(to: .home)
        case .appSwitcher: leave(to: .appSwitcher)
        case .back: goBack()
        case .drag(let up): scroll(by: up * SimGesture.momentum)
        case .none: break
        }
    }

    /// A stroke from the bottom edge. Whatever was about to come up (Spotlight, an app, results) no longer does.
    private func leave(to next: SimScene) {
        pending.removeAll {
            switch $0.change {
            case .show, .answer, .tap: true
            case .push, .pop, .glide: false
            }
        }
        launching = nil
        if scene != next { schedule(.show(next), in: timing.homeGesture) }
    }

    private func goBack() {
        switch scene {
        case .app(.settings) where settings.path.count > 1:
            schedule(.pop, in: timing.pageTurn)
        case .app(.shelf) where shelf.searching:
            shelf = (false, "")
        default: break
        }
    }

    private func scroll(by points: Double) {
        guard scene == .app(.settings) else { return }
        let title = settings.page.title, from = settings.scrolled[title] ?? 0
        let to = min(max(from + points, 0), settings.furthestScroll)
        guard to != from else { return }
        pending.removeAll { if case .glide = $0.change { return true } else { return false } }
        // The list has followed the finger; after the finger lifts it glides on for about half a second.
        for (share, delay) in [(0.6, 0.0), (0.9, 0.2), (1.0, 0.45)] {
            schedule(.glide(title, to: from + (to - from) * share), in: delay)
        }
    }

    private func click() {
        let target = screen.target(at: SimMetrics.fraction(pointer.position))
        sent[sent.count - 1].hit = target
        pass(timing.radio)
        schedule(.tap(target?.effect ?? .nothing), in: timing.tapHold)
    }

    private func dropUnfinishedTap() {
        pending.removeAll { if case .tap = $0.change { return true } else { return false } }
    }

    private func press(_ effect: SimEffect) {
        switch effect {
        case .nothing: break
        case .openSearch: schedule(.show(.spotlight), in: timing.spotlightOpens)
        case .launch(let app): launch(app)
        case .open(let title): schedule(.push(title), in: timing.pageTurn)
        case .goBack: goBack()
        case .toggle(let name):
            settings.switchedOn.formSymmetricDifference([name])
            sideEffects.append(.settingChanged(name))
        case .sendMessage: sendDraft()
        case .openWeb: openWeb()
        case .pressKey: sideEffects.append(.keyTapped)
        case .searchInApp: shelf.searching = true
        }
    }

    private func launch(_ app: SimApp) {
        launching = app
        schedule(.show(.app(app)), in: timing.launch)
    }

    private func sendDraft() {
        guard !chatDraft.isEmpty else { return }
        chatSent.append(chatDraft)
        chatDraft = ""
        sideEffects.append(.messageSent)
    }

    private func openWeb() {
        sideEffects.append(.webOpened)
        launch(.browser)
    }

    /// The installed app whose name the typed letters begin.
    private var spelled: SimApp? {
        let typed = SimApp.searchKey(spotlight.query)
        return SimApp.allCases.first {
            !faults.notInstalled.contains($0) && typed.count > 1 && SimApp.searchKey($0.name).hasPrefix(typed)
        }
    }

    private var results: SimResults {
        guard let found = spelled else { return .webOnly }
        if faults.listedUnderApplications { return .listed(found) }
        if let other = faults.rankedFirst, other != found { return .topHit([other, found]) }
        return .topHit([found])
    }

    private func pressReturn() {
        // A key pressed while an app is coming up is delivered to that app.
        if let app = launching { return land(.returnInto(.app(app))) }
        guard scene == .spotlight else { return land(.returnInto(scene)) }
        if spotlight.composing { spotlight.composing = false; return }
        guard spotlight.showsResults else { return }
        switch results {
        case .topHit(let apps): launch(apps[0])
        // Neither opens the app: the other Top Hit and the web search both stand for "something else came up".
        case .listed, .webOnly: openWeb()
        }
    }

    private func type(_ text: String) {
        pass(timing.radio + timing.keystroke * Double(text.count))
        if let app = launching { return land(.typedInto(.app(app)), text: text) }
        guard scene == .spotlight else { return land(.typedInto(scene), text: text) }
        // Measured: a Space is swallowed while a Japanese input source is active.
        spotlight.query += options.japaneseInput ? text.filter { $0 != " " } : text
        spotlight.composing = options.japaneseInput
        spotlight.showsResults = false
        timesTyped += 1
        schedule(.answer(timesTyped), in: timing.results)
    }

    /// A keystroke that reached something other than Spotlight.
    private func land(_ effect: SimSideEffect, text: String = "") {
        sideEffects.append(effect)
        switch effect {
        case .typedInto(.app(.chat)): chatDraft += text
        case .typedInto(.app(.shelf)) where shelf.searching: shelf.typed += text
        case .returnInto(.app(.chat)): sendDraft()
        default: break
        }
    }

    // MARK: PilotEyes

    var alive: Bool { captureEnds.map { now < $0 } ?? true }

    func want(_ labels: Set<String>) { wanted = labels }

    func latest() -> ScreenReading? { alive ? handedOut.map(reading) : nil }

    func reading(newerThan stamp: Double, timeout: Double) async -> ScreenReading? {
        guard alive else { return nil }
        let limit = now + timeout
        let frameAt = max(now, stamp + timing.frameInterval) + timing.readerSlack * (random.unit() + 1) / 2
        guard frameAt + timing.readLatency <= limit else { pass(until: limit); return nil }
        pass(until: frameAt)
        return read()
    }

    /// Frames keep coming while another app is in front, so no frame is ever `quiet` seconds old: the screen counts as
    /// at rest when two readings in a row agree.
    func settled(quiet: Double, timeout: Double) async -> ScreenReading? {
        let limit = now + timeout
        var earlier: (reading: ScreenReading, frame: Frame)?
        while alive, now + timing.readLatency <= limit {
            guard let next = read(), let frame = handedOut else { return nil }
            // Two identical frames agree without being compared cell by cell, which is most of a test run's time.
            if let earlier, earlier.frame.lines == frame.lines && earlier.frame.grid.gray == frame.grid.gray
                || earlier.reading.agrees(with: next) { return next }
            earlier = (next, frame)
        }
        guard alive else { return nil }
        pass(until: limit)
        return latest()
    }

    /// One text reading: the frame on screen now, handed out a reading's latency later.
    private func read() -> ScreenReading? {
        guard alive else { return nil }
        let frame = capture(), before = lastFrame ?? frame
        lastFrame = frame
        pass(timing.readLatency)
        guard alive else { return nil }
        let content = options.readingsLag ? Frame(at: frame.at, lines: before.lines, grid: before.grid) : frame
        handedOut = content
        return reading(content)
    }

    private func reading(_ frame: Frame) -> ScreenReading {
        let found = ScreenText.hits(in: frame.lines, wanted: wanted ?? [])
        return ScreenReading(frameAt: frame.at, isNewest: false, hits: found.hits, others: found.others, grid: frame.grid)
    }

    private func capture() -> Frame {
        framesCaptured += 1
        let screen = self.screen, spot = SimMetrics.fraction(pointer.position)
        if drawn?.screen != screen { drawn = (screen, SimPicture.draw(screen)) }
        var gray = drawn?.gray ?? []
        if framesCaptured > options.pointerHiddenFrames { SimPicture.stamp(spot, radius: 3, on: &gray) }
        if let blob = options.movingBlob {
            // It goes round four places a little more than its own radius apart.
            let lap = [(0.0, 0.0), (1.2, 0.0), (1.2, 1.2), (0.0, 1.2)][framesCaptured % 4], radius = options.movingBlobRadius
            let x = blob.x + lap.0 * radius / Double(SimMetrics.columns), y = blob.y + lap.1 * radius / Double(SimMetrics.rows)
            SimPicture.stamp(CGPoint(x: x, y: y), radius: radius, on: &gray)
        }
        let lines = options.pointerHidesLabels
            ? screen.lines.filter { !$0.rect.insetBy(dx: -0.005, dy: -0.002).contains(spot) } : screen.lines
        return Frame(at: now, lines: lines, grid: ProbeLogic.Grid(width: SimMetrics.columns, height: SimMetrics.rows, gray: gray))
    }
}
