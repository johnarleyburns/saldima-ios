// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// Takes the pictures for the App Store and the website, with a made-up book.
/// `scripts/screenshots.sh` runs it; the tap tests leave it out.
@MainActor
final class StoreScreens: XCTestCase {
    private func picture(_ name: String) {
        // Whatever still moves comes to rest.
        Thread.sleep(forTimeInterval: 1.5)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func tap(_ words: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let found = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        if !found.waitForExistence(timeout: 15) || !found.isHittable {
            for _ in 0..<6 where !(found.exists && found.isHittable) { app.swipeUp(velocity: .slow) }
        }
        guard found.exists else {
            picture("missing \(words)")
            return XCTFail("nothing to tap says \"\(words)\"", file: file, line: line)
        }
        found.tap()
    }

    private func expect(_ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        guard !app.navigationBars[title].waitForExistence(timeout: 15) else { return }
        picture("missing \(title)")
        XCTFail("\"\(title)\" did not open", file: file, line: line)
    }

    private func back(_ app: XCUIApplication) {
        let named = app.buttons["BackButton"]
        (named.exists ? named : app.navigationBars.buttons.element(boundBy: 0)).firstMatch.tap()
    }

    /// The tab bar is at the bottom of an iPhone and at the top of an iPad.
    private func tab(_ name: String, in app: XCUIApplication) {
        let below = app.tabBars.buttons[name]
        (below.exists ? below : app.buttons[name].firstMatch).tap()
    }

    func testPictures() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tap-tests", "-showcase", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let copy = app.alerts.buttons["Only a copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 90), "the book did not open")
        copy.tap()
        let later = app.buttons["Not now"].firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 20))
        later.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Net worth'")).firstMatch.waitForExistence(timeout: 20))
        // The next offer: a backup.
        if later.waitForExistence(timeout: 5) { later.tap() }
        picture("01-accounts")

        tap("Net worth", in: app)
        expect("Balance sheet", in: app)
        picture("04-balance-sheet")
        back(app)
        tap("Net profit", in: app)
        expect("Income statement", in: app)
        picture("05-income-statement")
        back(app)
        tap("Show all accounts", in: app)
        picture("08-all-accounts")
        tap("Business Checking", in: app)
        expect("Business Checking", in: app)
        picture("06-register")
        back(app)
        back(app)

        tab("Review", in: app)
        app.buttons["Import statements"].firstMatch.tap()
        expect("Import statements", in: app)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Account' AND label != 'Accounts'")).firstMatch.tap()
        tap("Business Checking", in: app)
        app.navigationBars["Import statements"].buttons["Add"].tap()
        let done = app.navigationBars["Import statements"].buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 15))
        done.tap()
        XCTAssertTrue(app.buttons["Record payment, Marlow Cycles"].waitForExistence(timeout: 15))
        picture("02-review")

        tab("Accounts", in: app)
        tap("Invoices and bills", in: app)
        expect("Invoices and bills", in: app)
        picture("03-invoices")
        tap("Tidewater Yoga", in: app)
        expect("Invoice 1040", in: app)
        picture("07-invoice")
    }
}
