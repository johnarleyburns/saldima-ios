// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG
import Foundation

import SaldimaBook
import SaldimaCore
import SaldimaPresentation

/// What the tap tests start with. This is not in the app that people get: a
/// release build leaves the whole file out.
enum TapTestBook {
    static let isWanted = ProcessInfo.processInfo.arguments.contains("-tap-tests")

    /// For the App Store: a whole year of a made-up studio instead.
    static let isShowcase = ProcessInfo.processInfo.arguments.contains("-showcase")

    /// The tests begin on December 30, 2026 whenever they run, or "this year" would be empty on the first of January.
    private static let shift = Date().timeIntervalSince(Date(timeIntervalSince1970: 1_798_653_600))
    static let clock = SystemClock(now: { Date(timeIntervalSinceNow: -shift) })

    /// Empty at every launch, and never the folder with real books.
    static func folder() -> URL {
        let url = URL.temporaryDirectory.appending(path: "TapTests", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: url)
        return url
    }

    /// The showcase's own.
    @MainActor private static var bank: Data?

    /// What a bank would offer for download, instead of a file from the picker.
    static var hasOneFile: Bool { ProcessInfo.processInfo.arguments.contains { $0 == "-tap-quicken" || $0 == "-tap-columns" } }

    @MainActor static var statement: (name: String, data: Data) {
        let today = WhenText().dayOf(clock.now()).rawValue
        if let bank { return ("Business Checking.csv", bank) }
        if ProcessInfo.processInfo.arguments.contains("-tap-quicken") {
            return ("Quicken.qif", Data("""
                !Account
                NOld Savings
                TBank
                ^
                !Type:Bank
                D\(today)
                T-90.00
                PCorner Market
                SGroceries
                $-60.00
                SHousehold
                $-30.00
                ^
                !Type:Security
                NAcme Corp
                SACME
                ^
                !Account
                NBroker
                TInvst
                ^
                !Type:Invst
                D\(today)
                NBuy
                YAcme Corp
                Q10
                T1,005.00
                O5.00
                ^
                """.utf8))
        }
        if ProcessInfo.processInfo.arguments.contains("-tap-columns") {
            return ("Unknown.csv", Data("Wann,Wer,Raus,Rein\n\(today),Corner Market,90.00,\n\(today),Acme,,500.00\n".utf8))
        }
        if ProcessInfo.processInfo.arguments.contains("-tap-deposit") {
            return ("Checking.csv", Data("Date,Description,Amount\n\(today),ZELLE FROM A CLIENT,300.99\n\(today),DEPOSIT,30.00\n".utf8))
        }
        return ("Checking.csv", Data("Date,Description,Amount\n\(today),Ferry ticket,-18.40\n\(today),UNKNOWN SHOP 7,-12.50\n".utf8))
    }

    /// Two invoices, one of them with a category that the demo book does not have.
    static let accountList = Data("""
        Type,Full Account Name,Account Name,Account Code,Description,Symbol,Namespace
        EXPENSE,Expenses:Rent,Rent,6200,The office,USD,CURRENCY
        EXPENSE,Expenses:Travel,Travel,6300,,USD,CURRENCY
        EXPENSE,Expenses:Travel:Trains,Trains,6310,,USD,CURRENCY
        STOCK,Assets:Acme,Acme,,,ACME,OTHER

        """.utf8)

    static let invoices = Data("""
        id,owner_name,date_opened,desc,quantity,price,account
        1001,Example Client,2026-12-01,Tax return,1.5,200.00,
        1001,,,Copies,3,0.33,
        1002,Another Client,2026-12-02,Letter,1,75.00,

        """.utf8)

    /// A report as somebody could have written it for GnuCash.
    static let report = Data("""
        (define (options)
          (let ((o (gnc-new-optiondb)))
            (gnc-register-string-option o "General" "Words" "a" "What stands above it" "What there is")
            (gnc-register-simple-boolean-option o "Display" "With zero" "a" "Accounts without a balance too" #f)
            (gnc-register-account-list-option o "Accounts" "Accounts" "a" "Which" (gnc-account-get-descendants-sorted (gnc-get-current-root-account)))
            o))
        (define (renderer r)
          (define (chosen page name) (gnc-optiondb-lookup-value (gnc:optiondb (gnc:report-options r)) page name))
          (let ((document (gnc:make-html-document)) (table (gnc:make-html-table)))
            (gnc:html-document-set-title! document (chosen "General" "Words"))
            (gnc:html-table-set-col-headers! table (list "Account" (gnc:make-html-table-header-cell/markup "number-header" "Balance")))
            (for-each
              (lambda (a)
                (if (or (chosen "Display" "With zero") (not (zero? (xaccAccountGetBalance a))))
                    (gnc:html-table-append-row! table
                      (list (gnc:html-account-anchor a) (gnc:make-html-table-cell/markup "number-cell" (gnc:make-gnc-monetary (xaccAccountGetCommodity a) (xaccAccountGetBalance a)))))))
              (chosen "Accounts" "Accounts"))
            (gnc:html-document-add-object! document table)
            (let ((chart (gnc:make-html-chart)))
              (gnc:html-chart-set-type! chart 'bar)
              (gnc:html-chart-set-title! chart "Two months")
              (gnc:html-chart-set-data-labels! chart '("May" "June"))
              (gnc:html-chart-add-data-series! chart "In" '(5 10) "blue")
              (gnc:html-document-add-object! document chart))
            document))
        (gnc:define-report 'version 1 'name "All balances" 'report-guid "5a1d1ba0000000000000000000000003" 'menu-tip "Each account" 'options-generator options 'renderer renderer)
        """.utf8)

    /// The demo book, with one expense that nobody has placed.
    @MainActor
    static func open(in model: AppModel) async {
        guard isWanted, let file = try? await file() else { return }
        // As if it had been picked in the Files app, with all that is asked then.
        let place = URL.temporaryDirectory.appending(path: isShowcase ? "Juniper Lane Studio.gnucash" : "Tap tests.gnucash")
        try? file.write(to: place)
        await model.open(file, named: place.lastPathComponent, from: place)
    }

    @MainActor private static func file() async throws -> Data {
        let ids = SystemIDGenerator()
        let work = URL.temporaryDirectory.appending(path: "TapTestsWork", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: work)
        let today = WhenText().dayOf(clock.now()).rawValue
        if isShowcase {
            let made = try await PhoneBooks(root: work).makeShowcase(today: today, ids: ids)
            bank = made.bank
            return made.book
        }
        let demo = try await PhoneBooks(root: work).makeDemo(today: today, ids: ids)
        let url = work.appending(path: "book.gnucash")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try demo.write(to: url)
        let store = try BookStore(url: url)
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        let bank = flat(try await store.accounts()).first { $0.accountType == "BANK" }
        let loose = try await store.createAccount(.init(name: "Imbalance-USD", type: .bank), ids: ids)
        if let bank {
            _ = try await store.post(
                date: today, description: "Unknown shop",
                splits: [
                    StoredSplit(accountGuid: loose, value: try Money(num: 12_50, denom: 100)),
                    StoredSplit(accountGuid: bank.guid, value: try Money(num: -12_50, denom: 100)),
                ],
                ids: ids)
        }
        // Something from the year before, to close.
        let kinds = Dictionary(flat(try await store.accounts()).filter { !$0.placeholder }.map { ($0.accountType, $0.guid) }, uniquingKeysWith: { first, _ in first })
        if ProcessInfo.processInfo.arguments.contains("-tap-card"), let expense = kinds["EXPENSE"] {
            let card = try await store.createAccount(.init(name: "Visa", type: .credit), ids: ids)
            _ = try await store.post(
                date: today, description: "Taxi",
                splits: [
                    StoredSplit(accountGuid: expense, value: try Money(num: 30_00, denom: 100)), StoredSplit(accountGuid: card, value: try Money(num: -30_00, denom: 100)),
                ],
                ids: ids)
        }
        if ProcessInfo.processInfo.arguments.contains("-tap-year"), let bank, let income = kinds["INCOME"], let expense = kinds["EXPENSE"], let year = Int(today.prefix(4)) {
            for (words, account, cents) in [("Old invoice", income, Int64(-1_000_00)), ("Old paper", expense, Int64(200_00))] {
                _ = try await store.post(
                    date: "\(year - 1)-11-05", description: words,
                    splits: [
                        StoredSplit(accountGuid: account, value: try Money(num: cents, denom: 100)),
                        StoredSplit(accountGuid: bank.guid, value: try Money(num: -cents, denom: 100)),
                    ],
                    ids: ids)
            }
        }
        await store.close()
        let made = try Data(contentsOf: url)
        if ProcessInfo.processInfo.arguments.contains("-tap-shares"), var text = BookText.xml(of: made) {
            // The same book, with shares where its bank account was, and no price for them yet.
            if let name = text.range(of: "<act:name>Business Checking<"), let kind = text.range(of: ">BANK<", range: name.upperBound..<text.endIndex) {
                text.replaceSubrange(kind, with: ">STOCK<")
            }
            if let name = text.range(of: "<act:name>Business Checking<"), let space = text.range(of: "<cmdty:space>CURRENCY<", range: name.upperBound..<text.endIndex) {
                text.replaceSubrange(space, with: "<cmdty:space>NASDAQ<")
                if let code = text.range(of: "<cmdty:id>USD<", range: name.upperBound..<text.endIndex) { text.replaceSubrange(code, with: "<cmdty:id>ACME<") }
            }
            if let first = text.range(of: "<gnc:account ") {
                text.insert(
                    contentsOf: "<gnc:commodity version=\"2.0.0\"><cmdty:space>NASDAQ</cmdty:space><cmdty:id>ACME</cmdty:id><cmdty:name>Acme Widgets</cmdty:name><cmdty:fraction>10000</cmdty:fraction></gnc:commodity>\n",
                    at: first.lowerBound)
            }
            return Data(text.utf8)
        }
        guard ProcessInfo.processInfo.arguments.contains("-tap-euros"), var text = BookText.xml(of: made) else { return made }
        // The same book, with its bank account kept in euros, and no price for them yet.
        if let name = text.range(of: "<act:name>Business Checking<"), let code = text.range(of: "<cmdty:id>USD<", range: name.upperBound..<text.endIndex) {
            text.replaceSubrange(code, with: "<cmdty:id>EUR<")
        }
        return Data(text.utf8)
    }
}

/// A simulated iPhone has no passcode to keep a secret behind.
actor TapTestVault: SecretVault {
    private var secret: Secret?

    func canStore() -> Bool { true }
    func isFilled() -> Bool { secret != nil }
    func open() throws -> Secret {
        guard let secret else { throw VaultError.empty }
        return secret
    }
    func store(_ secret: Secret) { self.secret = secret }
    func renew(_ secret: Secret) { self.secret = secret }
    func erase() { secret = nil }
}
#endif
