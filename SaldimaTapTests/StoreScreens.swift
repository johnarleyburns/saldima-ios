// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// Takes the pictures for the App Store and the website, with a made-up book.
/// `scripts/screenshots.sh` runs it; the tap tests leave it out.
@MainActor
final class StoreScreens: XCTestCase {
    private static let language = ProcessInfo.processInfo.environment["STORE_LANGUAGE"] ?? "en"

    /// The catalog of the app, read where the source is: the simulator runs on the same Mac.
    private static let words: [String: String] = {
        struct Catalog: Decodable {
            struct Entry: Decodable { let localizations: [String: Translation]? }
            struct Translation: Decodable { let stringUnit: Unit? }
            struct Unit: Decodable { let value: String }
            let strings: [String: Entry]
        }
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Saldima/Resources/Localizable.xcstrings")
        guard let data = try? Data(contentsOf: file), let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else { return [:] }
        return catalog.strings.compactMapValues { $0.localizations?[language]?.stringUnit?.value }
    }()

    /// What the app shows for this English text.
    private func t(_ english: String) -> String { Self.words[english] ?? english }

    private func picture(_ name: String) {
        // Whatever still moves comes to rest.
        Thread.sleep(forTimeInterval: 1.5)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// With `exactly` the list is looked through for the very words: in Japanese "Net worth" is a part of "Equity statement".
    private func tap(_ english: String, exactly: Bool = false, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let words = t(english)
        let same = app.buttons.matching(NSPredicate(format: "label == %@", words)).firstMatch
        if exactly { for _ in 0..<6 where !same.waitForExistence(timeout: 2) { app.swipeUp(velocity: .slow) } }
        let found = same.waitForExistence(timeout: 3) ? same : app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        // The tab bar covers the end of the screen.
        func isInSight() -> Bool { found.exists && found.frame.midY > 0 && found.frame.midY < app.frame.height * 0.88 }
        if !found.waitForExistence(timeout: 15) || !isInSight() {
            for _ in 0..<6 where !isInSight() { app.swipeUp(velocity: .slow) }
        }
        guard found.exists else {
            picture("missing \(words)")
            return XCTFail("nothing to tap says \"\(words)\"", file: file, line: line)
        }
        // A row in Arabic is there, and is said not to be hittable.
        if found.isHittable { found.tap() } else { found.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap() }
    }

    private func expect(_ english: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let title = t(english)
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
        let below = app.tabBars.buttons[t(name)]
        (below.exists ? below : app.buttons[t(name)].firstMatch).tap()
    }

    func testPictures() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tap-tests", "-showcase", "-AppleLanguages", "(\(Self.language))", "-AppleLocale", ProcessInfo.processInfo.environment["STORE_LOCALE"] ?? "en_US"]
        app.launch()
        let copy = app.alerts.buttons[t("Only a copy")]
        XCTAssertTrue(copy.waitForExistence(timeout: 90), "the book did not open")
        copy.tap()
        let later = app.buttons[t("Not now")].firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 20))
        later.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", t("Net worth"))).firstMatch.waitForExistence(timeout: 20))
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
        tap("Reports", in: app)
        expect("Reports", in: app)
        tap("Net worth", exactly: true, in: app)
        expect("Net worth", in: app)
        picture("09-net-worth")
        back(app)
        back(app)
        tab("More", in: app)
        expect("More", in: app)
        picture("10-more")

        tab("Review", in: app)
        app.buttons[t("Import statements")].firstMatch.tap()
        expect("Import statements", in: app)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", t("Account"), t("Choose"))).firstMatch.tap()
        tap("Business Checking", in: app)
        app.navigationBars[t("Import statements")].buttons[t("Add")].tap()
        let done = app.navigationBars[t("Import statements")].buttons[t("Done")]
        XCTAssertTrue(done.waitForExistence(timeout: 15))
        done.tap()
        // In parts: from right to left, iOS puts invisible marks around the name.
        let payment = t("Record payment, %@").components(separatedBy: "%@").first ?? ""
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", payment, "Marlow Cycles"))
            .firstMatch.waitForExistence(timeout: 15))
        picture("02-review")

        tab("Accounts", in: app)
        tap("Invoices and bills", in: app)
        expect("Invoices and bills", in: app)
        picture("03-invoices")
        tap("Tidewater Yoga", in: app)
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS %@", "1040")).firstMatch.waitForExistence(timeout: 15))
        picture("07-invoice")
    }
}
