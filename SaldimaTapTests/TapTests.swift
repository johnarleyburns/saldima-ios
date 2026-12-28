// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// Taps through the app the way a person does. Each test starts the app again with
/// the demo book, in which one expense of $12.50 lies in Imbalance-USD.
@MainActor
final class TapTests: XCTestCase {
    private func start(picturesOffer: Bool = false, answersOffer: Bool = true, _ more: String...) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tap-tests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + more
        app.launch()
        let copy = app.alerts.buttons["Only a copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 60), "the book did not open")
        copy.tap()
        let later = app.buttons["Not now"].firstMatch
        XCTAssertTrue(app.staticTexts["Link your bank account"].waitForExistence(timeout: 20), "nobody asked for the bank")
        if picturesOffer { picture("20 link your bank") }
        if answersOffer { later.tap() }
        XCTAssertTrue(app.staticTexts["Balance sheet"].waitForExistence(timeout: 20))
        return app
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// The first thing with these words that can be tapped, further down if need be.
    private func tap(_ words: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let found = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        if !found.waitForExistence(timeout: 10) || !found.isHittable {
            for _ in 0..<6 where !(found.exists && found.isHittable) { app.swipeUp(velocity: .slow) }
        }
        guard found.exists else {
            picture("missing \(words)")
            return XCTFail("nothing to tap says \"\(words)\"", file: file, line: line)
        }
        found.tap()
    }

    /// The screen appears, and is still there a moment later.
    private func expect(_ title: String, in app: XCUIApplication, within seconds: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.navigationBars[title]
        guard bar.waitForExistence(timeout: seconds) else {
            picture("missing \(title)")
            return XCTFail("\"\(title)\" did not open", file: file, line: line)
        }
        // While a keyboard slides in, the bar can be missed for a moment, so it is looked for twice.
        if bar.waitForNonExistence(timeout: 2), !bar.waitForExistence(timeout: 2) {
            picture("missing \(title) closed")
            XCTFail("\"\(title)\" closed by itself", file: file, line: line)
        }
    }

    private func back(_ app: XCUIApplication) {
        let named = app.buttons["BackButton"]
        (named.exists ? named : app.navigationBars.buttons.element(boundBy: 0)).firstMatch.tap()
    }

    func testStatementsOpenAndSoDoTheirAccounts() {
        let app = start()
        picture("1 front page")
        tap("Net worth", in: app)
        expect("Balance sheet", in: app)
        XCTAssertTrue(app.staticTexts["Retained earnings"].exists || app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS 'Total assets'")).firstMatch.exists)
        picture("2 balance sheet")
        tap("Business Checking", in: app)
        expect("Business Checking", in: app)
        back(app)
        expect("Balance sheet", in: app)
        back(app)
        tap("Net profit", in: app)
        expect("Income statement", in: app)
        picture("3 income statement")
        back(app)
        tap("Reports", in: app)
        expect("Reports", in: app)
        picture("3a reports")
        tap("Trial balance", in: app)
        expect("Trial balance", in: app)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Debit'")).firstMatch.waitForExistence(timeout: 10))
        picture("3b trial balance")
        app.navigationBars["Trial balance"].buttons["Options"].tap()
        expect("Options", in: app)
        picture("3c options")
        app.navigationBars["Options"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Options"].waitForNonExistence(timeout: 10))
        app.navigationBars["Trial balance"].buttons["Share"].tap()
        tap("PDF", in: app)
        expect("Print or send", in: app)
        picture("3d report on paper")
        app.navigationBars["Print or send"].buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Print or send"].waitForNonExistence(timeout: 10))
        back(app)
        expect("Reports", in: app)
        tap("General ledger", in: app)
        expect("General ledger", in: app)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Before:'")).firstMatch.waitForExistence(timeout: 10))
        picture("3e general ledger")
        app.navigationBars["General ledger"].buttons["Options"].tap()
        expect("Options", in: app)
        picture("3f ledger options")
        app.navigationBars["Options"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Options"].waitForNonExistence(timeout: 10))
        back(app)
        expect("Reports", in: app)
        app.swipeUp()
        tap("Sales tax statement", in: app)
        expect("Sales tax statement", in: app)
        picture("3g tax statement")
        app.navigationBars["Sales tax statement"].buttons["Options"].tap()
        expect("Options", in: app)
        picture("3h tax options")
        app.navigationBars["Options"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Options"].waitForNonExistence(timeout: 10))
        back(app)
        expect("Reports", in: app)
        app.swipeUp()
        tap("Net worth", in: app)
        expect("Net worth", in: app)
        picture("3i net worth")
        back(app)
        expect("Reports", in: app)
        app.swipeUp()
        tap("Expenses", in: app)
        expect("Expenses", in: app)
        picture("3j expenses over time")
        app.navigationBars["Expenses"].buttons["Options"].tap()
        expect("Options", in: app)
        picture("3k chart options")
        tap("Show", in: app)
        tap("How it is divided", in: app)
        app.navigationBars["Options"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Options"].waitForNonExistence(timeout: 10))
        picture("3l expenses divided")
        back(app)
        expect("Reports", in: app)
        app.swipeUp()
        tap("Average balance", in: app)
        expect("Average balance", in: app)
        picture("3m average balance")
        back(app)
        expect("Reports", in: app)
        back(app)
        tap("Updated", in: app)
        expect("Update status", in: app)
        picture("4 update status")
        app.buttons["Done"].tap()
        expect("Accounts", in: app)
    }

    func testEveryAccountAndEntryOpens() {
        let app = start()
        tap("Show all accounts", in: app)
        expect("All accounts", in: app)
        picture("5 all accounts")
        tap("Business Checking", in: app)
        expect("Business Checking", in: app)
        picture("6 one account")
        app.navigationBars["Business Checking"].buttons["More"].tap()
        app.buttons["Print or export"].firstMatch.tap()
        expect("Account report", in: app)
        picture("6a account report")
        back(app)
        expect("Business Checking", in: app)
        tap("Unknown shop", in: app)
        expect("Unknown shop", in: app)
        picture("7 one entry")
        back(app)
        back(app)
        expect("All accounts", in: app)
    }

    func testImbalanceIsPlacedFromTheFrontPage() {
        let app = start()
        tap("Imbalance-USD", in: app)
        expect("Imbalance-USD", in: app)
        tap("Unknown shop", in: app)
        expect("Unknown shop", in: app)
        app.buttons["Edit"].tap()
        expect("Edit", in: app)
        picture("8 edit")
        tap("Category", in: app)
        expect("Category", in: app)
        picture("9 choose a category")
        tap("Supplies", in: app)
        expect("Edit", in: app)
        app.buttons["Save"].tap()
        expect("Unknown shop", in: app)
        back(app)
        back(app)
        expect("Accounts", in: app)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Imbalance'")).firstMatch.exists)
    }

    /// A field by its label, or by the grey words in it.
    private func fill(_ words: String, with text: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let named = NSPredicate(format: "label == %@ OR placeholderValue == %@ OR identifier == %@", words, words, words)
        let field = app.textFields.matching(named).firstMatch
        let found = field.waitForExistence(timeout: 5) ? field : app.textViews.matching(named).firstMatch
        guard found.waitForExistence(timeout: 2) else {
            picture("missing field \(words)")
            print(app.textFields.debugDescription)
            return XCTFail("there is no field \"\(words)\"", file: file, line: line)
        }
        found.tap()
        app.typeText(text)
    }

    /// A field by its label. SwiftUI has two kinds of them, which look the same.
    private func type(_ text: String, into label: String, in app: XCUIApplication) {
        let named = NSPredicate(format: "label == %@", label)
        let field = app.textFields.matching(named).firstMatch
        let found = field.waitForExistence(timeout: 5) ? field : app.textViews.matching(named).firstMatch
        found.tap()
        app.typeText(text)
    }

    func testAnExpenseIsEnteredAndDeleted() {
        let app = start()
        app.buttons["New entry"].firstMatch.tap()
        expect("New entry", in: app)
        type("42.17", into: "Amount", in: app)
        type("Tap test stamps", into: "Description", in: app)
        tap("Category", in: app)
        tap("Supplies", in: app)
        tap("Paid from", in: app)
        tap("Business Checking", in: app)
        picture("10 new entry")
        app.buttons["Save"].tap()
        expect("Accounts", in: app)
        tap("Show all accounts", in: app)
        tap("Business Checking", in: app)
        tap("Tap test stamps", in: app)
        expect("Tap test stamps", in: app)
        app.buttons["More"].tap()
        tap("Delete", in: app)
        picture("14 delete")
        app.buttons["Delete"].firstMatch.tap()
        expect("Business Checking", in: app)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tap test stamps'")).firstMatch.exists)
    }

    func testAPurchaseIsSplitCopiedAndVoided() {
        let app = start()
        tap("Show all accounts", in: app)
        tap("Business Checking", in: app)
        expect("Business Checking", in: app)
        app.buttons["New entry"].firstMatch.tap()
        expect("New entry", in: app)
        type("50", into: "Amount", in: app)
        type("Warehouse store", into: "Description", in: app)
        tap("Category", in: app)
        tap("Supplies", in: app)
        tap("Split", in: app)
        type("41.80", into: "Amount for Supplies", in: app)
        app.buttons["Choose"].firstMatch.tap()
        tap("Software", in: app)
        picture("15 split")
        app.buttons["Save"].tap()
        expect("Business Checking", in: app)
        tap("Warehouse store", in: app)
        expect("Warehouse store", in: app)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '8.20'")).firstMatch.exists)
        picture("16 split entry")

        app.buttons["More"].tap()
        tap("Copy", in: app)
        expect("New entry", in: app)
        app.buttons["Cancel"].tap()
        expect("Warehouse store", in: app)

        app.buttons["More"].tap()
        tap("Void", in: app)
        let reason = app.alerts.textFields.firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 10))
        reason.tap()
        app.typeText("Paid twice")
        app.alerts.buttons["Void"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'is voided'")).firstMatch.waitForExistence(timeout: 10))
        picture("17 voided")
        app.buttons["More"].tap()
        tap("Unvoid", in: app)
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
    }

    func testTheBankIsOfferedOnce() {
        let app = start(picturesOffer: true, answersOffer: false)
        XCTAssertTrue(app.buttons["Sign up with SimpleFIN"].exists || app.links["Sign up with SimpleFIN"].exists)
        tap("Your bank is in", in: app)
        tap("Germany", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["Sign up with Synci"].firstMatch.waitForExistence(timeout: 10))
        picture("21 a bank in Germany")
        // Off to sign up: the card keeps the place.
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        let link = app.buttons["Link my bank"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        picture("22 bank card")
        app.buttons["Not now"].firstMatch.tap()
        XCTAssertTrue(link.waitForNonExistence(timeout: 10))
    }

    func testAStatementIsImportedAndReconciled() {
        let app = start()
        app.tabBars.buttons["Review"].tap()
        expect("Review", in: app)
        app.buttons["Import statements"].firstMatch.tap()
        expect("Import statements", in: app)
        let total = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '$30.90' OR value CONTAINS '$30.90'"))
        let isRead = total.firstMatch.waitForExistence(timeout: 20)
        picture("23 import")
        XCTAssertTrue(isRead, "the file was not read")
        XCTAssertFalse(app.buttons["Add"].isEnabled, "no account was chosen")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Account' AND label != 'Accounts'")).firstMatch.tap()
        tap("Business Checking", in: app)
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '2 transactions to review'")).firstMatch
            .waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        // One is the expense that lies in Imbalance.
        tap("Match UNKNOWN SHOP", in: app)
        tap("Choose a category for Ferry ticket", in: app)
        tap("Supplies", in: app)
        picture("24 review")
        tap("Confirm Ferry ticket", in: app)

        app.tabBars.buttons["Accounts"].tap()
        tap("Show all accounts", in: app)
        tap("Business Checking", in: app)
        expect("Business Checking", in: app)
        app.buttons["More"].tap()
        tap("Reconcile", in: app)
        expect("Reconcile", in: app)
        let box = app.textFields.matching(NSPredicate(format: "label CONTAINS 'Ending balance'")).firstMatch
        guard box.waitForExistence(timeout: 10) else {
            picture("missing ending balance")
            return XCTFail("there is no field for the balance")
        }
        box.tap()
        app.typeText("-30.90")
        let agrees = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'It adds up'")).firstMatch
            .waitForExistence(timeout: 10)
        picture("25 reconcile")
        XCTAssertTrue(agrees, "what the bank confirmed does not add up")
        app.buttons["Finish"].tap()
        expect("Business Checking", in: app)
    }

    func testAPdfIsReadByAnAssistant() {
        let app = start()
        app.tabBars.buttons["Review"].tap()
        app.buttons["Import statements"].firstMatch.tap()
        expect("Import statements", in: app)
        tap("Connect an assistant", in: app)
        expect("Assistant", in: app)
        app.secureTextFields.firstMatch.tap()
        app.typeText("pretend-key-0123456789")
        app.buttons["Connect"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: 10))
        picture("27 connected")
        app.navigationBars["Assistant"].buttons["Done"].tap()
        tap("Read 1 PDF with Claude", in: app)
        XCTAssertTrue(app.buttons["Send and read"].waitForExistence(timeout: 10))
        picture("28 before sending")
        app.buttons["Send and read"].tap()
        let done = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '3 transactions, Nov 1, 2026 to Nov 30, 2026. It adds up'"))
        let isRead = done.firstMatch.waitForExistence(timeout: 20)
        picture("29 pdf read")
        XCTAssertTrue(isRead, "the PDF was not read, or its columns came apart")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Account' AND label != 'Accounts'")).firstMatch.tap()
        tap("Business Checking", in: app)
        app.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        tap("reconciled", in: app)
        expect("Statements", in: app)
        picture("30 statements")
        tap("November 2026", in: app)
        expect("November 2026", in: app)
        picture("31 one statement")
        back(app)
        expect("Statements", in: app)
    }

    func testInvoicesAreImportedPostedAndPaid() {
        let app = start()
        app.buttons["Settings"].firstMatch.tap()
        expect("Settings", in: app)
        tap("Invoices and bills", in: app)
        expect("Invoices and bills", in: app)
        picture("32 no invoices")
        tap("Import from a file", in: app)
        expect("Import invoices", in: app)
        picture("33 import invoices")
        tap("Category", in: app)
        expect("Category", in: app)
        tap("Services", in: app)
        XCTAssertTrue(app.navigationBars["Category"].waitForNonExistence(timeout: 10))
        app.navigationBars["Import invoices"].buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '2 invoices added as drafts'")).firstMatch
            .waitForExistence(timeout: 10))
        picture("33b imported")
        app.navigationBars["Import invoices"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Import invoices"].waitForNonExistence(timeout: 10))
        picture("34 invoices")
        tap("Example Client", in: app)
        expect("Invoice 1001", in: app)
        picture("35 draft")
        tap("Post", in: app)
        expect("Post", in: app)
        picture("36 post")
        app.navigationBars["Post"].buttons["Post"].tap()
        XCTAssertTrue(app.navigationBars["Post"].waitForNonExistence(timeout: 10))
        tap("Record a payment", in: app)
        expect("Payment", in: app)
        picture("37 payment")
        app.navigationBars["Payment"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Payment"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '$0.00' OR value CONTAINS '$0.00'")).firstMatch
            .waitForExistence(timeout: 10))
        picture("38 paid")
        // It is a PDF that says whose invoice it is.
        tap("Print or send", in: app)
        expect("Your business", in: app)
        fill("Name", with: "Juniper Lane Studio", in: app)
        fill("Tax number", with: "TAX-9", in: app)
        picture("38a your business")
        app.navigationBars["Your business"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Your business"].waitForNonExistence(timeout: 10))
        expect("Print or send", in: app)
        let page = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Juniper Lane Studio'")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "the page does not say whose invoice it is")
        picture("38b the page")
        XCTAssertTrue(app.navigationBars["Print or send"].buttons["Share"].exists)
        app.navigationBars["Print or send"].buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Print or send"].waitForNonExistence(timeout: 10))
        app.navigationBars["Invoice 1001"].buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Invoice 1001"].waitForNonExistence(timeout: 10))
        // A job for one of the customers, chosen for a new invoice below.
        app.navigationBars["Invoices and bills"].buttons["Add"].tap()
        tap("Jobs", in: app)
        expect("Jobs", in: app)
        tap("New job", in: app)
        expect("New job", in: app)
        fill("Name", with: "Audit help", in: app)
        app.navigationBars["New job"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["New job"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Audit help"].firstMatch.waitForExistence(timeout: 10))
        picture("38c jobs")
        // Everything between the business and a customer.
        app.navigationBars["Jobs"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Jobs"].waitForNonExistence(timeout: 10))
        app.navigationBars["Invoices and bills"].buttons["Add"].tap()
        tap("Customers", in: app)
        expect("Customers", in: app)
        // With the number, or it is the invoice behind this page.
        tap("Example Client, 000001", in: app)
        expect("Customer", in: app)
        tap("Invoices and payments", in: app)
        expect("Example Client", in: app)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Invoice 1001'")).firstMatch.waitForExistence(timeout: 10))
        picture("38f customer report")
        back(app)
        expect("Customer", in: app)
        app.navigationBars["Customer"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Customer"].waitForNonExistence(timeout: 10))
        app.navigationBars["Customers"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Customers"].waitForNonExistence(timeout: 10))
        app.navigationBars["Invoices and bills"].buttons["Add"].tap()
        tap("Jobs", in: app)
        expect("Jobs", in: app)
        app.navigationBars["Jobs"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Jobs"].waitForNonExistence(timeout: 10))
        // What an employee spent. Then there are vouchers beside invoices and bills.
        app.navigationBars["Invoices and bills"].buttons["Add"].tap()
        tap("New expense voucher", in: app)
        expect("New expense voucher", in: app)
        fill("Employee name", with: "Pat Example", in: app)
        fill("What it is for", with: "Taxi", in: app)
        fill("0.00", with: "25", in: app)
        picture("38d new voucher")
        app.navigationBars["New expense voucher"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["New expense voucher"].waitForNonExistence(timeout: 10))
        picture("38e vouchers")
        XCTAssertTrue(app.buttons["Vouchers"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Invoices"].firstMatch.tap()
        app.navigationBars["Invoices and bills"].buttons["Add"].tap()
        tap("New invoice", in: app)
        expect("New invoice", in: app)
        picture("39 new invoice")
        fill("Customer name", with: "Taxed client", in: app)
        fill("What it is for", with: "Goods", in: app)
        fill("0.00", with: "100", in: app)
        let fold = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Discount and tax'")).firstMatch
        for _ in 0..<4 where !(fold.exists && fold.isHittable) { app.swipeUp(velocity: .slow) }
        guard fold.exists else {
            picture("missing the fold")
            return XCTFail("there is no \"Discount and tax\"")
        }
        fold.tap()
        tap("New sales tax", in: app)
        expect("Sales tax", in: app)
        fill("rate", with: "8.25", in: app)
        picture("39b new sales tax")
        app.navigationBars["Sales tax"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Sales tax"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '$108.25' OR value CONTAINS '$108.25'")).firstMatch
            .waitForExistence(timeout: 10))
        picture("39c with sales tax")
        app.navigationBars["New invoice"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["New invoice"].waitForNonExistence(timeout: 10))
        app.navigationBars["Invoices and bills"].buttons["Add"].tap()
        tap("New credit note", in: app)
        expect("New credit note", in: app)
        picture("39d new credit note")
        app.navigationBars["New credit note"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["New credit note"].waitForNonExistence(timeout: 10))
        app.navigationBars["Invoices and bills"].buttons["Add"].tap()
        tap("Payment terms", in: app)
        expect("Payment terms", in: app)
        tap("New payment terms", in: app)
        fill("Name", with: "Net 10", in: app)
        fill("days", with: "10", in: app)
        picture("39e new payment terms")
        app.navigationBars.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Due after 10 days'")).firstMatch
            .waitForExistence(timeout: 10))
        picture("39f payment terms")
        app.navigationBars["Payment terms"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Payment terms"].waitForNonExistence(timeout: 10))
        app.navigationBars["Invoices and bills"].buttons.element(boundBy: 0).tap()
        app.navigationBars["Settings"].buttons["Done"].tap()
        tap("Invoices and bills", in: app)
        expect("Invoices and bills", in: app)
        picture("40 from the front page")
    }

    func testADepositPaysAnInvoiceOnTheCashBasis() {
        let app = start("-tap-deposit")
        app.buttons["Settings"].firstMatch.tap()
        expect("Settings", in: app)
        tap("Invoices and bills", in: app)
        expect("Invoices and bills", in: app)
        picture("41 cash or accrual")
        tap("When it is paid (cash basis)", in: app)
        XCTAssertTrue(app.buttons["When it is paid (cash basis)"].waitForNonExistence(timeout: 10))
        tap("Import from a file", in: app)
        expect("Import invoices", in: app)
        XCTAssertFalse(app.switches["Post them"].exists)
        tap("Category", in: app)
        expect("Category", in: app)
        tap("Services", in: app)
        XCTAssertTrue(app.navigationBars["Category"].waitForNonExistence(timeout: 10))
        app.navigationBars["Import invoices"].buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '2 invoices added'")).firstMatch.waitForExistence(timeout: 10))
        app.navigationBars["Import invoices"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Import invoices"].waitForNonExistence(timeout: 10))
        picture("42 not paid")
        app.navigationBars["Invoices and bills"].buttons.element(boundBy: 0).tap()
        app.navigationBars["Settings"].buttons["Done"].tap()

        app.tabBars.buttons["Review"].tap()
        expect("Review", in: app)
        app.buttons["Import statements"].firstMatch.tap()
        expect("Import statements", in: app)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Account' AND label != 'Accounts'")).firstMatch.tap()
        tap("Business Checking", in: app)
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '2 transactions to review'")).firstMatch
            .waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        // One is the whole of an invoice, and the other a part of one.
        XCTAssertTrue(app.buttons["Record payment, ZELLE FROM A CLIENT"].waitForExistence(timeout: 10))
        picture("43 pays an invoice")
        // One deposit can be for several, when it is enough for them.
        tap("Choose a category for DEPOSIT", in: app)
        expect("Choose category", in: app)
        tap("Several invoices", in: app)
        expect("Several invoices", in: app)
        tap("Another Client", in: app)
        XCTAssertTrue(app.staticTexts["$45.00 of the last one stays open."].waitForExistence(timeout: 10))
        picture("43b several invoices")
        app.navigationBars["Several invoices"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Several invoices"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Record payment, DEPOSIT"].waitForExistence(timeout: 10))
        tap("Record payment, ZELLE FROM A CLIENT", in: app)
        XCTAssertTrue(app.buttons["Record payment, ZELLE FROM A CLIENT"].waitForNonExistence(timeout: 10))
        tap("DEPOSIT is something else", in: app)
        expect("Choose category", in: app)
        picture("44 open invoices")
        tap("Another Client", in: app)
        tap("Record payment, DEPOSIT", in: app)
        XCTAssertTrue(app.buttons["Record payment, DEPOSIT"].waitForNonExistence(timeout: 10))

        app.tabBars.buttons["Accounts"].tap()
        tap("Invoices and bills", in: app)
        expect("Invoices and bills", in: app)
        picture("45 one paid")
        tap("to come in", in: app)
        expect("What is due", in: app)
        picture("45b what is due")
        app.navigationBars["What is due"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["What is due"].waitForNonExistence(timeout: 10))
        tap("Another Client", in: app)
        expect("Invoice 1002", in: app)
        picture("46 a part paid")
        tap("Record a payment", in: app)
        expect("Payment", in: app)
        picture("47 the rest")
    }

    func testSettingsOpen() {
        let app = start()
        app.buttons["Settings"].firstMatch.tap()
        expect("Settings", in: app)
        picture("18 settings")
        tap("GnuCash file", in: app)
        expect("GnuCash file", in: app)
        picture("19 gnucash file")
        back(app)
        tap("Backup", in: app)
        expect("Backup", in: app)
        back(app)
        tap("Assistant", in: app)
        expect("Assistant", in: app)
        XCTAssertFalse(app.buttons["Connect"].isEnabled)
        picture("26 assistant")
        back(app)
        app.buttons["Done"].tap()
        expect("Accounts", in: app)
    }

    func testAReceiptStartsWithAPhoto() {
        let app = start()
        app.tabBars.buttons["Receipts"].tap()
        expect("Receipts", in: app)
        picture("11 receipts")
        app.buttons["Add a receipt"].tap()
        app.buttons["Choose a photo"].tap()
        let photo = app.images.matching(NSPredicate(format: "label CONTAINS 'Photo'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 30), "the photo library did not open")
        picture("12 photo library")
        photo.tap()
        // Reading the text of a photo can take long on a simulator without a graphics chip.
        expect("New receipt", in: app, within: 90)
        picture("13 new receipt")
    }
}
