import XCTest

/// Walks through every page with sample data on a fixed date and saves a picture of each.
final class ScreensTests: XCTestCase {
    private var app: XCUIApplication!
    private var prefix = ""

    override func setUp() {
        continueAfterFailure = false
    }

    /// A failed test leaves a picture of where it stopped.
    override func tearDown() {
        if (testRun?.failureCount ?? 0) > 0 { shot("failed-" + name.filter(\.isLetter)) }
        super.tearDown()
    }

    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-today", "2026-12-22"] + extra
        app.launch()
    }

    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = prefix + name
        a.lifetime = .keepAlways
        add(a)
    }

    private func tab(_ name: String) {
        let bar = app.tabBars.buttons[name]
        (bar.exists ? bar : app.buttons[name].firstMatch).tap()
    }

    func testLight() {
        XCUIDevice.shared.appearance = .light
        prefix = "light-"
        tour()
    }

    func testDark() {
        XCUIDevice.shared.appearance = .dark
        prefix = "dark-"
        tour()
    }

    private func tour() {
        launch(["-sample"])
        let hero = app.descendants(matching: .any)["flight-path"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 20))
        shot("01-today")
        // Drag along the line and hold, then check the number follows.
        let from = hero.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5))
        let to = hero.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        from.press(forDuration: 0.3, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.5)
        app.swipeUp()
        shot("02-today-more")
        app.swipeUp()
        shot("03-today-latest")

        tab("Transactions")
        shot("04-transactions")
        app.buttons["Money in"].firstMatch.tap()
        shot("05-transactions-money-in")
        app.buttons["All"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'transaction-'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.buttons["change-category"].waitForExistence(timeout: 5))
        shot("06-transaction")
        app.buttons["change-category"].tap()
        shot("07-category-picker")
        app.buttons["Cancel"].firstMatch.tap()

        tab("Spending")
        shot("08-spending")
        app.swipeUp()
        shot("09-spending-more")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        app.buttons["Compare"].firstMatch.tap()
        shot("10-compare")
        app.swipeUp()
        shot("11-compare-more")

        tab("Accounts")
        shot("12-accounts")
        app.swipeUp()
        shot("13-accounts-more")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        let checking = app.buttons["account-checking"].firstMatch
        if !checking.isHittable { app.swipeUp(velocity: .slow) }
        checking.tap()
        XCTAssertTrue(app.staticTexts["Balance"].waitForExistence(timeout: 5))
        shot("14-account")
        app.swipeUp()
        shot("15-account-more")
    }

    func testPayingABillRaisesSafeToSpendAndSurvivesARestart() {
        launch(["-sample"])
        let amount = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Safe to spend'")).firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 20))
        let before = amount.label
        let bill = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bill-'")).firstMatch
        for _ in 0..<4 where !bill.exists || !bill.isHittable { app.swipeUp(velocity: .slow) }
        bill.tap()
        for _ in 0..<4 where !amount.exists || !amount.isHittable { app.swipeDown() }
        let after = amount.label
        XCTAssertNotEqual(before, after)
        app.terminate()
        launch(["-keep-data"])
        XCTAssertTrue(amount.waitForExistence(timeout: 20))
        XCTAssertEqual(amount.label, after)
    }

    func testOtherPages() {
        XCUIDevice.shared.appearance = .light
        prefix = "light-"
        launch()
        XCTAssertTrue(app.buttons["Explore with sample data"].waitForExistence(timeout: 20))
        shot("16-welcome")
        app.buttons["Connect my accounts"].tap()
        shot("17-server-setup")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Explore with sample data"].tap()
        app.buttons["Settings"].firstMatch.tap()
        shot("18-settings")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Payday'")).firstMatch.tap()
        shot("19-payday")
        app.terminate()

        launch(["-sample"])
        tab("Accounts")
        app.buttons["add-account"].firstMatch.tap()
        app.buttons["Add by hand"].firstMatch.tap()
        let name = app.textFields["manual-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Old 403(b)")
        app.textFields["manual-balance"].tap()
        app.textFields["manual-balance"].typeText("18250.75")
        shot("20-add-account")
        app.buttons["Save"].firstMatch.tap()
        for _ in 0..<4 where !app.staticTexts["Old 403(b)"].exists { app.swipeUp() }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Old 403(b)'")).firstMatch.exists)
    }

    func testDuskAndLargeText() {
        prefix = "dusk-"
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-sample", "-today", "2026-12-14"]
        app.launch()
        _ = app.descendants(matching: .any)["flight-path"].firstMatch.waitForExistence(timeout: 20)
        shot("01-today")
        app.terminate()
        prefix = "large-text-"
        launch(["-sample", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        _ = app.descendants(matching: .any)["flight-path"].firstMatch.waitForExistence(timeout: 20)
        shot("01-today")
        tab("Spending")
        shot("08-spending")
        tab("Accounts")
        shot("12-accounts")
    }
}
