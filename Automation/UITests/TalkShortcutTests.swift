import XCTest

final class TalkShortcutTests: XCTestCase {
    private static let bundle = ProcessInfo.processInfo.environment["ADVPILOT_BUNDLE_ID"] ?? ""
    private let pilot = XCUIApplication(bundleIdentifier: TalkShortcutTests.bundle)
    private let pad = XCUIApplication(bundleIdentifier: TalkShortcutTests.bundle + ".testpad")
    private let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    func testMeasurePicker() throws {
        continueAfterFailure = false
        addTeardownBlock { [pilot] in pilot.terminate() }
        let env = ProcessInfo.processInfo.environment
        let share = env["PICKER_SHARE"] ?? "Share Entire Screen"
        let stop = env["PICKER_STOP"] ?? "Stop Sharing"
        XCTAssertFalse(share.isEmpty || stop.isEmpty || share == stop)
        pilot.terminate()
        pad.launch()
        XCTAssertEqual(pad.state, .runningForeground)
        pilot.launchEnvironment = ["ADVPILOT_AUTORUN": "measure-picker", "PICKER_RUN": UUID().uuidString]
        pilot.launch()
        let buttons = board.buttons.matching(NSPredicate(format: "label == %@", share))
        let button = buttons.firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertEqual(buttons.count, 1)
        XCTAssertTrue(button.isHittable)
        let frame = button.frame
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(buttons.count, 1)
        XCTAssertEqual(button.frame, frame)
        XCTAssertTrue(button.isHittable)
        print("ADVPILOT-NOTE measured \(frame)")
        pilot.terminate()
        XCTAssertTrue(button.waitForNonExistence(timeout: 5))
        pilot.launchEnvironment["PICKER_FRAME"] = String(decoding: try JSONEncoder().encode(frame), as: UTF8.self)
        pilot.launchEnvironment["PICKER_STOP"] = stop
        pilot.launch()
        let saved = pilot.staticTexts.matching(NSPredicate(format: "label == %@", "picker saved")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 6))
    }

    func testColdTalk() throws {
        continueAfterFailure = false
        pilot.terminate()
        pad.launch()
        XCTAssertEqual(pilot.state, .notRunning)
        try press()
        XCTAssertTrue(pilot.wait(for: .runningForeground, timeout: 8))
        let share = board.buttons["Share Entire Screen"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 15))
        print("ADVPILOT-NOTE share \(share.frame)")
        XCTAssertTrue(share.waitForNonExistence(timeout: 8))
        // A cold press talks in Adv Pilot: the home bar cannot lead back to the home screen.
        Thread.sleep(forTimeInterval: 6)
        XCTAssertFalse(board.buttons["Stop Sharing"].firstMatch.exists)
        XCTAssertEqual(pilot.state, .runningForeground)
    }

    func testWarmTalk() throws {
        continueAfterFailure = false
        // The pair's last test: ending Adv Pilot stops the sharing and waiting that the cold test left running.
        addTeardownBlock { [pilot] in pilot.terminate() }
        XCTAssertNotEqual(pilot.state, .notRunning)
        pad.activate()
        XCTAssertTrue(pilot.wait(for: .runningBackground, timeout: 5))
        try press()
        for _ in 0..<12 {
            XCTAssertEqual(pad.state, .runningForeground)
            XCTAssertNotEqual(pilot.state, .runningForeground)
            XCTAssertFalse(board.buttons["Share Entire Screen"].firstMatch.exists)
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertEqual(pad.state, .runningForeground)
    }

    private func press() throws {
        XCTAssertEqual(pad.state, .runningForeground)
        XCTAssertEqual(pad.frame.size, CGSize(width: 390, height: 844))
        // This device only: centre of the floating button over the inert pad, never search other apps.
        pad.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: 500)).tap()
    }
}
