import XCTest

/// Shared launch and query helpers of the acceptance suites (the fixture newsroom, the launch
/// contract, the gotchas listed in ios/CLAUDE.md).
@MainActor
class AcceptanceTestCase: XCTestCase {
    /// Fixture ids (ios/Tests/Fixtures/api): the hero is story-a (rich blocks), the first row's
    /// extraction fails (422).
    let hero = "825452304de0"
    let row = "cd5d68db7c99"

    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
        // a test that rotated and then failed skips its `defer` (the failure unwinds past it): the
        // next one would start in landscape
        MainActor.assumeIsolated { XCUIDevice.shared.orientation = .portrait } // XCTest sets up on the main thread
    }

    /// Launches the app on the fixture newsroom and waits for `element` (default: the hero card).
    @discardableResult
    func launch(_ environment: [String: String] = [:],
                waitFor element: ((XCUIApplication) -> XCUIElement)? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [LaunchContract.uiTestMode]
        app.launchEnvironment[LaunchContract.Env.fixturesDir] = LaunchContract.fixturesDirectory()
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launch()
        let first = element?(app) ?? card(app, hero)
        XCTAssertTrue(first.waitForExistence(timeout: 20), "the app opens on the fixture newsroom")
        return app
    }

    func card(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)["card-\(id)"].firstMatch
    }

    func scroll(_ app: XCUIApplication, until element: XCUIElement, maxSwipes: Int = 40) -> Bool {
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable { return true }
            app.swipeUp(velocity: .fast)
        }
        return element.exists
    }

    /// Waits for a predicate on an element (XCTWaiter keeps the test case out of the closure).
    func eventually(_ format: String, _ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    /// A toast with this text (toasts carry the `toast` identifier, so the text is matched on the label).
    func toast(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.staticTexts.matching(identifier: "toast").matching(NSPredicate(format: "label == %@", text)).firstMatch
    }

    /// Makes sure a text field has keyboard focus (tap its text area, not a clear/mic button). Only
    /// when it has none: on iOS 27 a tap on the focused field opens the edit menu, which then takes
    /// the typing.
    func focus(_ field: XCUIElement) {
        for _ in 0..<3 {
            if hasKeyboardFocus(field) { return }
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 0.6)
        }
    }

    /// The field, its inner text view (the iPad's search field on iOS 27), or the keyboard it raised.
    private func hasKeyboardFocus(_ field: XCUIElement) -> Bool {
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { return true }
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        if field.descendants(matching: .any).matching(focused).firstMatch.exists { return true }
        return XCUIApplication().keyboards.firstMatch.exists
    }

    /// Taps a tab — on iPhone the bar may be minimised after scrolling, so scroll back up first
    /// (the bar expands again); on iPad the tabs are sidebar rows.
    func openTab(_ app: XCUIApplication, _ label: String) {
        for _ in 0..<6 where !app.tabBars.buttons[label].exists && !app.buttons[label].firstMatch.exists {
            app.swipeDown(velocity: .fast)
        }
        let tab = app.tabBars.buttons[label]
        if tab.exists {
            tab.tap()
        } else {
            XCTAssertTrue(app.buttons[label].firstMatch.waitForExistence(timeout: 5), "tab \(label)")
            app.buttons[label].firstMatch.tap()
        }
    }
}
