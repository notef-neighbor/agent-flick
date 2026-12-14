import XCTest

/// Device tests: the phone operates itself through the Cardputer while this runner only starts the app, accepts the
/// system's screen-sharing sheet and checks the outcome against what the system reports (not what the app claims).
/// Run through `Scripts/device.sh uitest PilotUITests/<test>`. The Cardputer must be on and paired.
final class PilotUITests: XCTestCase {
    private let environment = ProcessInfo.processInfo.environment
    private lazy var app = XCUIApplication(bundleIdentifier: environment["ADVPILOT_BUNDLE_ID"] ?? "")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    private let batteryPlan = "ADVPILOT 1; OPEN Settings | 設定; TAP Battery | バッテリー; SEE Low Power Mode | View All Battery Usage | 低電力モード | バッテリーの状態; END"

    override func setUp() {
        continueAfterFailure = false
        XCTAssertNotNil(environment["ADVPILOT_BUNDLE_ID"], "ADVPILOT_BUNDLE_ID is not set")
    }

    override func tearDown() {
        // Reading the status leaves the app as the owner left it.
        if !name.contains("testReadStatus") { app.terminate() }
    }

    func testPrepareAndClickTest() {
        launch(autorun: "prepare")
        XCTAssertTrue(wait(60) { self.text("note").contains("準備できました") }, "not prepared: \(text("note"))")
        let link = app.buttons["クリックテスト"]
        for _ in 0..<5 where !link.exists { app.swipeUp() }
        link.tap()
        app.buttons["click-test-run"].tap()
        XCTAssertTrue(wait(20) { self.text("click-test-note").contains("成功") }, "click test: \(text("click-test-note"))")
        note("click test: \(text("click-test-note"))")
    }

    func testBatteryFromSettingsRoot() {
        settingsToRoot()
        XCUIDevice.shared.press(.home)
        runAndExpectBattery()
    }

    func testBatteryFromDeepSettingsPage() {
        settingsToRoot()
        settings.staticTexts["General"].firstMatch.tap()
        settings.staticTexts["About"].firstMatch.tap()
        XCUIDevice.shared.press(.home)
        runAndExpectBattery()
    }

    /// Brings Adv Pilot to the front as it is (no relaunch) and prints its own status lines: for diagnosing what
    /// the owner sees, without changing anything.
    /// Whether the board's moves reach the screen at all (debug autorun "pointer"; its result is in autorun.txt).
    func testPointerProbe() {
        launch(autorun: "pointer")
        _ = wait(25) { false }
    }

    /// Reads (never changes) the AssistiveTouch switch in Settings: the board's mouse moves nothing while it is off.
    func testReadAssistiveTouch() {
        let cell = openTouchSettings()
        note("assistivetouch cell: exists=\(cell.exists) value=\(String(describing: cell.value)) label=\(cell.label)")
        settings.terminate()
    }

    /// One AssistiveTouch custom action (ADVPILOT_AT_ACTION, default "Single-Tap"): prints what it is set to and
    /// whether Adv Pilot's shortcut is offered. Changes it only when ADVPILOT_AT_SET names the option to choose.
    func testAssistiveTouchAction() {
        let action = environment["ADVPILOT_AT_ACTION"] ?? "Single-Tap"
        let assistive = openTouchSettings()
        XCTAssertTrue(assistive.exists, "no AssistiveTouch row")
        assistive.tap()
        let row = settings.cells.containing(.staticText, identifier: action).firstMatch
        for _ in 0..<4 where !(row.exists && row.isHittable) { settings.swipeUp() }
        XCTAssertTrue(row.exists, "no \(action) row")
        note("\(action) before: \(rowTexts(row))")
        row.tap()
        _ = wait(1.5) { false }
        let selected = settings.descendants(matching: .any).matching(NSPredicate(format: "selected == true")).firstMatch
        note("selected: \(selected.exists ? "\(selected.elementType.rawValue):\(selected.label)" : "-")")
        // iOS groups the options (Shortcuts, System, …) on pages of their own.
        if let group = environment["ADVPILOT_AT_GROUP"] {
            let entry = settings.staticTexts[group].firstMatch
            for _ in 0..<6 where !(entry.exists && entry.isHittable) { settings.swipeUp() }
            XCTAssertTrue(entry.exists, "no group \(group)")
            entry.tap()
            _ = wait(1.5) { false }
        }
        if environment["ADVPILOT_AT_DUMP"] != nil {
            let texts = settings.staticTexts.allElementsBoundByIndex.prefix(80).compactMap { $0.exists ? $0.label : nil }
            note("texts: \(texts.joined(separator: " / "))")
            note("nav: \(settings.navigationBars.allElementsBoundByIndex.map { $0.identifier }.joined(separator: " / "))")
        }
        // The options are plain texts, not cells, on the group pages.
        let ours = settings.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "アバター", "話しかける")).firstMatch
        for _ in 0..<3 where !(ours.exists && ours.isHittable) { settings.swipeUp() }
        note("offered: \(ours.exists ? ours.label : "(not found)")")
        guard let choice = environment["ADVPILOT_AT_SET"], !choice.isEmpty else {
            settings.terminate()
            return
        }
        let option = settings.staticTexts.matching(NSPredicate(format: "label == %@", choice)).firstMatch
        for _ in 0..<3 where !(option.exists && option.isHittable) { settings.swipeUp() }
        XCTAssertTrue(option.exists, "no option \(choice)")
        option.tap()
        _ = wait(1.5) { false }
        settings.navigationBars.buttons.firstMatch.tap()
        let after = settings.cells.containing(.staticText, identifier: action).firstMatch
        _ = after.waitForExistence(timeout: 5)
        note("\(action) after: \(rowTexts(after))")
        settings.terminate()
    }

    private func rowTexts(_ row: XCUIElement) -> String {
        row.staticTexts.allElementsBoundByIndex.compactMap { $0.exists ? $0.label : nil }.joined(separator: " | ")
    }

    private func openTouchSettings() -> XCUIElement {
        settingsToRoot()
        let accessibility = settings.staticTexts["Accessibility"].firstMatch
        for _ in 0..<6 where !(accessibility.exists && accessibility.isHittable) { settings.swipeUp() }
        accessibility.tap()
        let touch = settings.staticTexts["Touch"].firstMatch
        for _ in 0..<4 where !touch.isHittable { settings.swipeUp() }
        touch.tap()
        let cell = settings.cells.containing(.staticText, identifier: "AssistiveTouch").firstMatch
        _ = cell.waitForExistence(timeout: 5)
        return cell
    }

    /// Presses the AssistiveTouch button over Adv Pilot, as the owner does, and waits: whatever the button runs
    /// (a shortcut) runs while Adv Pilot is in front.
    func testPressAssistiveTouch() {
        app.activate()
        _ = app.navigationBars["Adv Pilot"].waitForExistence(timeout: 15)
        let hosts = [springboard, XCUIApplication(bundleIdentifier: "com.apple.AssistiveTouch")]
        let named = NSPredicate(format: "label CONTAINS[c] %@ OR identifier CONTAINS[c] %@", "AssistiveTouch", "AssistiveTouch")
        guard let button = hosts.lazy.map({ $0.descendants(matching: .any).matching(named).firstMatch }).first(where: { $0.exists }) else {
            note("no AssistiveTouch button found")
            return
        }
        note("pressing: \(button.elementType.rawValue) \(button.label)")
        button.tap()
        _ = wait(Double(environment["ADVPILOT_WAIT"] ?? "20") ?? 20) { false }
        note("app state: \(app.state.rawValue) | bubble: \(talkText("bubble-status"))")
    }

    /// The one-button turn as a person takes it: "話しかける", the sharing sheet, the pointer adjustment, then
    /// listening. Someone (or the Mac's speaker) has to say something once it listens; the outcome is printed.
    func testTalkByButton() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Adv Pilot"].waitForExistence(timeout: 15))
        app.buttons["talk"].tap()
        acceptSharing()
        var last = ""
        let started = Date()
        let done = wait(180) {
            let now = self.talkText("talk-status")
            if now != last { last = now; self.note(String(format: "t=%.0f %@", Date().timeIntervalSince(started), now)) }
            return now.contains("答えました") || now.contains("できません") || now.contains("聞き取れません") || now.contains("返事がありません")
        }
        XCTAssertTrue(done, "the turn did not finish: \(last)")
    }

    /// The floating agent: "アバターを出す", the sharing sheet and the pointer adjustment, then home. The agent's
    /// window has to stay over the home screen; with ADVPILOT_PIP_TALK=1 its ▶ starts a turn there (someone, or the
    /// Mac's speaker, says something) and the outcome is read back in the app.
    func testAvatarBubble() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Adv Pilot"].waitForExistence(timeout: 15))
        for _ in 0..<4 where !app.buttons["bubble"].exists { app.swipeUp() }
        app.buttons["bubble"].tap()
        acceptSharing()
        var last = ""
        let started = Date()
        let floating = wait(120) {
            let now = self.text("bubble-status") + " | " + self.text("phase")
            if now != last {
                last = now
                self.note(String(format: "t=%.0f %@ | %@", Date().timeIntervalSince(started), now, self.text("note")))
            }
            return ((now.contains("浮かんで") || now.contains("移ると")) && now.contains("指示を待っています"))
                || now.contains("出せません") || now.contains("できませんでした") || now.contains("停止中")
        }
        XCTAssertTrue(floating && !last.contains("停止中"), "the agent is not ready to float: \(last)")
        XCUIDevice.shared.press(.home)
        _ = wait(3) { false }
        let pip = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'picture' OR identifier CONTAINS[c] 'pip' OR label CONTAINS[c] 'play' OR label CONTAINS[c] 'pause'"))
        note("over home: \(pip.allElementsBoundByIndex.prefix(10).compactMap { $0.exists ? "\($0.elementType.rawValue):\($0.identifier):\($0.label)" : nil }.joined(separator: " | "))")
        guard environment["ADVPILOT_PIP_TALK"] == "1" else { return }
        let window = springboard.otherElements.matching(NSPredicate(format: "identifier CONTAINS[c] 'pip' OR label CONTAINS[c] 'picture'")).firstMatch
        if window.exists { window.tap() }
        _ = wait(1) { false }
        let play = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Play", "再生"])).firstMatch
        note("play button: \(play.exists)")
        guard play.waitForExistence(timeout: 3) else { return }
        play.tap()
        note("pressed ▶ at t=\(Int(Date().timeIntervalSince(started)))")
        _ = wait(60) { false }
        app.activate()
        note("talk-status: \(talkText("talk-status")) | bubble: \(talkText("bubble-status"))")
    }

    /// Step by step through the Shortcuts app (exploration): prints only the buttons of the screen it is on.
    func testShortcutsExplore() {
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        shortcuts.terminate()
        shortcuts.activate()
        _ = wait(3) { false }
        let steps = (environment["ADVPILOT_SC_STEPS"] ?? "").split(separator: "|").map(String.init)
        for step in steps {
            if step.hasPrefix("type:") {
                let field = shortcuts.searchFields.firstMatch.exists ? shortcuts.searchFields.firstMatch : shortcuts.textFields.firstMatch
                guard field.waitForExistence(timeout: 4) else { note("no field for \(step)"); break }
                field.tap()
                field.typeText(String(step.dropFirst(5)))
                note("typed: \(step)")
                _ = wait(1.5) { false }
                continue
            }
            if step.hasPrefix("rename:") {
                let field = shortcuts.textFields.firstMatch
                guard field.waitForExistence(timeout: 4) else { note("no field for \(step)"); break }
                let old = (field.value as? String) ?? ""
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count + 2) + String(step.dropFirst(7)) + "\n")
                note("renamed: \(old) -> \(step.dropFirst(7))")
                _ = wait(1.5) { false }
                continue
            }
            if step == "swipeup" { shortcuts.swipeUp(); _ = wait(1) { false }; continue }
            if step.hasPrefix("wait:"), let seconds = Double(step.dropFirst(5)) { _ = wait(seconds) { false }; continue }
            if let colon = step.firstIndex(of: ":"), ["text", "long", "left", "switch", "has"].contains(String(step[..<colon])) {
                let kind = String(step[..<colon]), label = String(step[step.index(after: colon)...])
                let any = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
                let containing = shortcuts.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
                let target = kind == "text" ? shortcuts.staticTexts[label].firstMatch : kind == "switch" ? shortcuts.switches[label].firstMatch
                    : kind == "has" ? containing : any
                guard target.waitForExistence(timeout: 4) else { note("step not found: \(step)"); break }
                switch kind {
                case "long": target.press(forDuration: 1.2)
                case "left": target.swipeLeft()
                // A switch row's middle is its title; only the knob at the right end flips it.
                case "switch": target.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
                default: target.tap()
                }
                note("tapped: \(step)")
                _ = wait(1.5) { false }
                if kind == "switch" { note("switch now: \(target.value ?? "-")") }
                continue
            }
            let button = shortcuts.buttons[step].firstMatch
            let cell = shortcuts.cells.containing(.staticText, identifier: step).firstMatch
            let text = shortcuts.staticTexts[step].firstMatch
            if button.waitForExistence(timeout: 4) { button.tap() }
            else if cell.exists { cell.tap() }
            else if text.exists { text.tap() }
            else { note("step not found: \(step)"); break }
            note("tapped: \(step)")
            _ = wait(1.5) { false }
        }
        _ = wait(2) { false }
        let names = shortcuts.buttons.allElementsBoundByIndex.prefix(60).compactMap { button -> String? in
            guard button.exists, !button.label.isEmpty else { return nil }
            let value = (button.value as? String) ?? (button.isSelected ? "selected" : "")
            return value.isEmpty ? button.label : "\(button.label)=\(value)"
        }
        note("buttons: \(names.joined(separator: " / "))")
        let cells = shortcuts.cells.allElementsBoundByIndex.prefix(40).compactMap { $0.exists ? $0.label : nil }.filter { !$0.isEmpty }
        note("cells: \(cells.joined(separator: " / "))")
        if environment["ADVPILOT_SC_FIND"] != nil { _ = wait(4) { false } }
        if let find = environment["ADVPILOT_SC_FIND"] {
            let any = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", find))
            note("find \(find): \(any.count) — \(any.allElementsBoundByIndex.prefix(5).compactMap { $0.exists ? "\($0.elementType.rawValue):\($0.label) value=\(String(describing: $0.value)) selected=\($0.isSelected)" : nil }.joined(separator: " | "))")
        }
        let texts = shortcuts.staticTexts.allElementsBoundByIndex.prefix(30).compactMap { $0.exists ? $0.label : nil }
            .filter { !$0.isEmpty && (environment["ADVPILOT_SC_TEXTS"] != nil) }
        if !texts.isEmpty { note("texts: \(texts.joined(separator: " / "))") }
        let fields = (shortcuts.searchFields.allElementsBoundByIndex + shortcuts.textFields.allElementsBoundByIndex)
            .compactMap { $0.exists ? "\($0.label)|\($0.placeholderValue ?? "")" : nil }
        if !fields.isEmpty { note("fields: \(fields.joined(separator: " / "))") }
        let switches = shortcuts.switches.allElementsBoundByIndex.compactMap { $0.exists ? "\($0.label)=\($0.value ?? "")" : nil }
        if !switches.isEmpty { note("switches: \(switches.joined(separator: " / "))") }
        let navs = shortcuts.navigationBars.allElementsBoundByIndex.map { $0.identifier }
        note("nav: \(navs.joined(separator: " / "))")
    }

    func testReadStatus() {
        app.activate()
        _ = app.navigationBars["Adv Pilot"].waitForExistence(timeout: 10)
        for text in app.staticTexts.allElementsBoundByIndex.prefix(30) where text.exists {
            note("ui: \(text.identifier.isEmpty ? "-" : text.identifier) | \(text.label)")
        }
        for _ in 0..<3 where !app.staticTexts["note"].exists { app.swipeUp() }
        for id in ["phase", "note", "talk-status"] {
            let element = app.staticTexts[id].firstMatch
            note("ui: \(id) = \(element.exists ? element.label : "(not on screen)")")
        }
    }

    /// The path a person takes: the main button, the sharing sheet, the pointer adjustment, waiting, and "止める".
    func testWaitByButton() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Adv Pilot"].waitForExistence(timeout: 15))
        app.buttons["primary-action"].tap()
        acceptSharing()
        XCTAssertTrue(wait(60) { self.text("phase").contains("指示を待っています") }, "not waiting: \(text("phase")) / \(text("note"))")
        app.buttons["primary-action"].tap()
        XCTAssertTrue(wait(10) { self.text("phase") == "停止中" }, "did not stop: \(text("phase"))")
    }

    /// "止める" and "準備して待機する" in one breath: what the first wait leaves behind (ending the capture, telling the
    /// relay) must be over before the second one starts, or it would take the second one's capture down with it.
    func testWaitAgainRightAfterStopping() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Adv Pilot"].waitForExistence(timeout: 15))
        app.buttons["primary-action"].tap()
        acceptSharing()
        XCTAssertTrue(wait(60) { self.text("phase").contains("指示を待っています") }, "not waiting: \(text("phase")) / \(text("note"))")
        app.buttons["primary-action"].tap()
        app.buttons["primary-action"].tap()
        acceptSharing()
        XCTAssertTrue(wait(60) { self.text("phase").contains("指示を待っています") }, "not waiting again: \(text("phase")) / \(text("note"))")
        _ = wait(6) { false }
        XCTAssertTrue(text("phase").contains("指示を待っています"), "the second wait did not last: \(text("phase")) / \(text("note"))")
        app.buttons["primary-action"].tap()
        XCTAssertTrue(wait(10) { self.text("phase") == "停止中" }, "did not stop: \(text("phase"))")
    }

    /// The "バッテリー画面を開く" button, with nothing prepared beforehand.
    func testBatteryByButton() {
        settingsToRoot()
        XCUIDevice.shared.press(.home)
        app.launch()
        XCTAssertTrue(app.navigationBars["Adv Pilot"].waitForExistence(timeout: 15))
        let button = app.buttons["run-battery"]
        for _ in 0..<5 where !button.isHittable { app.swipeUp() }
        button.tap()
        acceptSharing()
        let reached = wait(120) { self.settings.state == .runningForeground && self.settings.navigationBars["Battery"].exists }
        _ = wait(8) { false }
        report()
        XCTAssertTrue(reached, "the Battery screen did not open")
        XCTAssertTrue(text("note").contains("完了しました"), "the app concluded: \(text("note"))")
    }

    /// Waiting for an instruction from the paired relay: the poll has to go through (no error line) and "止める" has to end it.
    func testWaitingAsksTheRelay() {
        launch(autorun: "wait")
        XCTAssertTrue(wait(60) { self.text("phase").contains("指示を待っています") }, "not waiting: \(text("phase")) / \(text("note"))")
        _ = wait(6) { false }
        let problem = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "連携サービス:")).firstMatch
        note("relay: " + (problem.exists ? problem.label : "polling without errors"))
        XCTAssertFalse(problem.exists, "the relay could not be asked")
        app.buttons["primary-action"].tap()
        XCTAssertTrue(wait(10) { self.text("phase") == "停止中" }, "did not stop: \(text("phase"))")
    }

    /// Brings Adv Pilot into background-ready waiting mode and holds for ADVPILOT_HOLD_SECONDS (default 240 s)
    /// so external debug/Muse commands can drive the phone through Cardputer without relaunching.
    func testHoldWaiting() {
        launch(autorun: "wait", allowTyping: true)
        XCTAssertTrue(wait(60) { self.text("phase").contains("指示を待っています") }, "not waiting: \(text("phase")) / \(text("note"))")
        note("READY_WAITING")
        let hold = Double(environment["ADVPILOT_HOLD_SECONDS"] ?? "") ?? 240
        _ = wait(hold) { false }
    }

    /// Verifies Adv Pilot imports the staged Muse pairing credentials and completes the live Noise XX link to Muse.
    func testCheckMuse() {
        launch(autorun: "wait", allowTyping: true)
        XCTAssertTrue(wait(60) { self.text("phase").contains("指示を待っています") }, "not waiting: \(text("phase")) / \(text("note"))")
        let connected = wait(25) {
            self.app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Muse に接続済み")).firstMatch.exists
        }
        let allTexts = app.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
        note("muse_connected=\(connected) texts=\(allTexts.prefix(12).joined(separator: " | "))")
        XCTAssertTrue(connected, "Muse did not connect: \(allTexts.prefix(12).joined(separator: " | "))")
    }

    /// Any plan: ADVPILOT_PLAN, then the app (ADVPILOT_EXPECT_APP, bundle id) and navigation title (ADVPILOT_EXPECT_TITLE)
    /// it must end on, and/or what the app must conclude (ADVPILOT_EXPECT_NOTE). The run is watched for
    /// ADVPILOT_SETTLE_SECONDS (default 60) and judged by where the phone is at the end, not by what it passed through:
    /// bringing the app back early would put it in front of the screen the plan is still working on.
    func testPlanFromEnvironment() throws {
        let plan = try XCTUnwrap(environment["ADVPILOT_PLAN"], "ADVPILOT_PLAN is not set")
        XCUIDevice.shared.press(.home)
        launch(autorun: "plan:" + plan, allowTyping: environment["ADVPILOT_ALLOW_TYPING"] == "1")
        let target = environment["ADVPILOT_EXPECT_APP"].map { XCUIApplication(bundleIdentifier: $0) }
        let title = environment["ADVPILOT_EXPECT_TITLE"]
        var last = ""
        let started = Date()
        _ = wait(Double(environment["ADVPILOT_SETTLE_SECONDS"] ?? "") ?? 60) {
            var now = "app=\(self.app.state.rawValue)" + (target.map { " target=\($0.state.rawValue)" } ?? "")
            if let target, target.state == .runningForeground { now += " title='\(target.navigationBars.firstMatch.identifier)'" }
            if now != last { last = now; self.note(String(format: "t=%.1f %@", Date().timeIntervalSince(started), now)) }
            return false
        }
        let ended = target.map { $0.state == .runningForeground && (title.map { $0 == target!.navigationBars.firstMatch.identifier } ?? true) }
        report()
        if let expected = environment["ADVPILOT_EXPECT_NOTE"] {
            XCTAssertTrue(text("note").contains(expected), "the app concluded: \(text("note"))")
        }
        if let ended { XCTAssertTrue(ended, "the plan did not end where expected") }
    }

    // MARK: Helpers

    private func runAndExpectBattery() {
        launch(autorun: "plan:" + batteryPlan)
        var last = ""
        let started = Date()
        let reached = wait(120) {
            // Which app is in front and which Settings page: the timeline a failed run is diagnosed from.
            var now = "app=\(self.app.state.rawValue) settings=\(self.settings.state.rawValue)"
            if self.settings.state == .runningForeground { now += " title='\(self.settings.navigationBars.firstMatch.identifier)'" }
            if now != last { last = now; self.note(String(format: "t=%.1f %@", Date().timeIntervalSince(started), now)) }
            return self.settings.state == .runningForeground && self.settings.navigationBars["Battery"].exists
        }
        if reached {
            // The plan still has its last check to make; bringing the app to the front now would interrupt it.
            _ = wait(8) { false }
            let known = ["Battery Health", "Low Power Mode", "Battery Percentage", "Power Mode", "Charging", "Battery Usage", "Last Charged", "Battery Level"]
            note("battery page shows: " + known.filter { self.settings.staticTexts[$0].exists }.joined(separator: ", "))
        }
        report()
        XCTAssertTrue(reached, "the Battery screen did not open")
    }

    /// Brings the app back and prints what it concluded (reason codes only).
    private func report() {
        app.activate()
        // The list may have been scrolled to reach a button; the status lines are at its top.
        for _ in 0..<4 where !app.staticTexts["note"].exists { app.swipeDown() }
        _ = wait(30) { self.finished }
        note("app says: \(text("note"))")
    }

    private var finished: Bool {
        let phase = text("phase")
        return phase == "停止中" || phase == "準備完了"
    }

    private func launch(autorun: String, allowTyping: Bool = false) {
        app.launchEnvironment["ADVPILOT_AUTORUN"] = autorun
        if allowTyping { app.launchEnvironment["ADVPILOT_ALLOW_TYPING"] = "1" }
        app.launch()
        XCTAssertTrue(app.navigationBars["Adv Pilot"].waitForExistence(timeout: 15))
        acceptSharing()
    }

    private func acceptSharing() {
        let share = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Share Entire Screen", "画面全体を共有"])).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 40), "the screen sharing sheet did not appear: \(text("phase")) / \(text("note"))")
        share.tap()
        // The sheet stays up after sharing has started; a tap outside closes it.
        let stop = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Stop Sharing", "共有を停止"])).firstMatch
        _ = stop.waitForExistence(timeout: 5)
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93)).tap()
    }

    private func settingsToRoot() {
        settings.terminate()
        settings.launch()
        for _ in 0..<6 where !settings.navigationBars["Settings"].exists {
            let back = settings.navigationBars.buttons.firstMatch
            guard back.exists else { break }
            back.tap()
        }
        XCTAssertTrue(settings.navigationBars["Settings"].waitForExistence(timeout: 5), "Settings is not at its first page")
    }

    private func text(_ identifier: String) -> String {
        let element = app.staticTexts[identifier].firstMatch
        // The list builds its rows as they scroll in: a line further down may need a swipe to exist.
        for _ in 0..<3 where !element.exists { app.swipeUp() }
        return element.exists ? element.label : ""
    }

    private func talkText(_ identifier: String) -> String {
        let element = app.staticTexts[identifier].firstMatch
        for _ in 0..<3 where !element.exists { app.swipeDown() }
        return element.exists ? element.label : ""
    }

    private func wait(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            // Application state changes reach this process through its run loop; a plain sleep would never see them.
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        return condition()
    }

    private func note(_ line: String) { print("ADVPILOT-NOTE \(line)") }
}
