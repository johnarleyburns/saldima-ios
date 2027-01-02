// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// Files with several accounts, categories and shares. All of them are invented.
@Suite("Files that know more than a bank")
struct LedgerFileTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func read(_ text: String, _ name: String = "a.qif") throws -> LedgerFile { try #require(try LedgerFile(Data(text.utf8), named: name, dayFirst: false)) }

    /// "Checking -100", "Food 60" of each entry.
    private func sides(_ file: LedgerFile) -> [String] {
        file.entries.map { entry in
            "\(entry.date) \(entry.text): " + entry.sides.map { side in
                let value = (try? side.value.written()) ?? "?", count = side.quantity.map { " (\((try? $0.formatted(fraction: 10_000)) ?? "?"))" } ?? ""
                return "\(file.places[side.place].path) \(value)\(count)"
            }.joined(separator: ", ")
        }
    }

    private static let quicken = """
        !Option:AutoSwitch
        !Account
        NChecking
        TBank
        ^
        NVisa
        TCCard
        ^
        !Clear:AutoSwitch
        !Type:Cat
        NFood:Groceries
        E
        ^
        NHousehold
        E
        ^
        NSalary
        I
        ^
        !Account
        NChecking
        TBank
        ^
        !Type:Bank
        D1/1'26
        T500.00
        CX
        POpening Balance
        L[Checking]
        ^
        D1/15'26
        T-100.00
        PCorner Market
        SFood:Groceries
        Ebread
        $-60.00
        SHousehold
        $-40.00
        ^
        D1/31'26
        T2,000.00
        PAcme
        LSalary/Work
        ^
        D2/3'26
        T-250.00
        PCard payment
        L[Visa]
        ^
        !Account
        NVisa
        TCCard
        ^
        !Type:CCard
        D1/20'26
        T-35.50
        PBook Nook
        LBooks
        ^
        D2/3'26
        T250.00
        PCard payment
        L[Checking]
        ^

        """

    @Test("accounts, categories and divided entries of a QIF file")
    func quicken() throws {
        let file = try read(Self.quicken)
        #expect(sides(file) == [
            "2026-01-01 Opening Balance: Checking 500.00, Opening Balances -500.00", "2026-01-15 Corner Market: Checking -100.00, Food:Groceries 60.00, Household 40.00",
            "2026-01-31 Acme: Checking 2000.00, Salary -2000.00", "2026-02-03 Card payment: Checking -250.00, Visa 250.00", "2026-01-20 Book Nook: Visa -35.50, Books 35.50",
        ])
        #expect(Dictionary(uniqueKeysWithValues: file.places.map { ($0.path, $0.type) }) == ["Checking": .bank, "Opening Balances": .equity, "Food:Groceries": .expense, "Household": .expense, "Salary": .income, "Visa": .card, "Books": .expense] && file.warnings.isEmpty && !file.hasUnclearDates)
        #expect(file.entries[0].sides[0].state == "y" && file.entries[1].sides[1].memo == "bread")
        // What a bank writes stays a statement.
        #expect(try LedgerFile(Data("!Type:Bank\nD1/15/26\nT-5.00\nPCoffee\n^\n".utf8), named: "a.qif", dayFirst: false) == nil)
        #expect(try LedgerFile(Data("Date,Amount,Description\n2026-01-01,5,Hello\n".utf8), named: "a.csv", dayFirst: false) == nil)
    }

    @Test("shares of a QIF file are bought, sold and split, and not taken for money")
    func shares() throws {
        let file = try read("""
            !Type:Security
            NAcme Corp
            SACME
            TStock
            ^
            !Account
            NBroker
            TInvst
            ^
            !Type:Invst
            D1/5'26
            NBuy
            YAcme Corp
            I100.00
            Q10
            T1,005.00
            O5.00
            ^
            D2/5'26
            NStkSplit
            YAcme Corp
            Q20
            ^
            D3/5'26
            NSell
            YAcme Corp
            I60
            Q10
            T595.00
            O5.00
            ^
            D3/6'26
            NDiv
            YAcme Corp
            T12.00
            ^
            D3/7'26
            NReinvDiv
            YAcme Corp
            I60
            Q0.2
            T12.00
            ^
            D3/8'26
            NBuyX
            YAcme Corp
            Q1
            T60.00
            L[Checking]
            $60.00
            ^
            D3/9'26
            NExercise
            YAcme Corp
            ^
            """)
        #expect(sides(file) == [
            "2026-01-05 Buy Acme Corp: Broker:Acme Corp 1000.00 (10.0000), Commissions 5.00, Broker -1005.00", "2026-02-05 StkSplit Acme Corp: Broker:Acme Corp 0.00 (10.0000)",
            "2026-03-05 Sell Acme Corp: Broker:Acme Corp -600.00 (-10.0000), Commissions 5.00, Broker 595.00", "2026-03-06 Div Acme Corp: Broker 12.00, Dividends -12.00",
            "2026-03-07 ReinvDiv Acme Corp: Broker:Acme Corp 12.00 (0.2000), Dividends -12.00", "2026-03-08 BuyX Acme Corp: Broker:Acme Corp 60.00 (1.0000), Checking -60.00",
        ])
        #expect(file.places.compactMap(\.security).first == Security(market: "QUICKEN", code: "ACME", name: "Acme Corp", isFund: false) && file.warnings.count == 1)
        for entry in file.entries {
            let sum = try entry.sides.reduce(.zero) { try Money.add($0, $1.value) }
            #expect(sum.num == 0)
        }
    }

    private static let broker = """
        OFXHEADER:100

        <OFX><INVSTMTMSGSRSV1><INVSTMTTRNRS><INVSTMTRS><DTASOF>20260331<CURDEF>USD<INVACCTFROM><BROKERID>b.example<ACCTID>77001234</INVACCTFROM><INVTRANLIST>
        <INVBANKTRAN><STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20260102<TRNAMT>2000.00<FITID>1<NAME>Deposit</STMTTRN><SUBACCTFUND>CASH</INVBANKTRAN>
        <BUYSTOCK><INVBUY><INVTRAN><FITID>2<DTTRADE>20260105120000<MEMO>Bought Acme</INVTRAN><SECID><UNIQUEID>000111222<UNIQUEIDTYPE>CUSIP</SECID><UNITS>10<UNITPRICE>100<COMMISSION>5<TOTAL>-1005.00<SUBACCTSEC>CASH</INVBUY><BUYTYPE>BUY</BUYSTOCK>
        <SELLSTOCK><INVSELL><INVTRAN><FITID>3<DTTRADE>20260205</INVTRAN><SECID><UNIQUEID>000111222<UNIQUEIDTYPE>CUSIP</SECID><UNITS>-4<UNITPRICE>150<COMMISSION>5<TOTAL>595.00</INVSELL><SELLTYPE>SELL</SELLSTOCK>
        <INCOME><INVTRAN><FITID>4<DTTRADE>20260305</INVTRAN><SECID><UNIQUEID>000111222<UNIQUEIDTYPE>CUSIP</SECID><INCOMETYPE>DIV<TOTAL>3.00</INCOME>
        <JRNLSEC><INVTRAN><FITID>5<DTTRADE>20260306</INVTRAN></JRNLSEC>
        </INVTRANLIST></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1>
        <SECLISTMSGSRSV1><SECLIST><STOCKINFO><SECINFO><SECID><UNIQUEID>000111222<UNIQUEIDTYPE>CUSIP</SECID><SECNAME>Acme Corp<TICKER>ACME</SECINFO></STOCKINFO></SECLIST></SECLISTMSGSRSV1></OFX>
        """

    @Test("a broker's file keeps its trades beside its money")
    func broker() throws {
        let file = try read(Self.broker, "a.ofx")
        #expect(sides(file) == [
            "2026-01-02 Deposit: \u{2026}1234 2000.00,  -2000.00", "2026-01-05 Bought Acme: \u{2026}1234:Acme Corp 1000.00 (10.0000), Commissions 5.00, \u{2026}1234 -1005.00",
            "2026-02-05 Sell Acme Corp: \u{2026}1234:Acme Corp -600.00 (-4.0000), Commissions 5.00, \u{2026}1234 595.00", "2026-03-05 Dividend: \u{2026}1234 3.00, Dividends -3.00",
        ])
        #expect(file.warnings.count == 1 && file.places.compactMap(\.security).map(\.code) == ["ACME"])
    }

    private func store(_ name: String) throws -> (store: BookStore, url: URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString).gnucash")
        try Data(contentsOf: Self.root.appendingPathComponent("Fixtures/books/\(name)-desktop.gnucash")).write(to: url)
        return (try BookStore(url: url), url)
    }

    private func isUnplaced(_ name: String) -> Bool { name.hasPrefix("Imbalance") || name.hasPrefix("Orphan") }

    @Test("it is taken once, into accounts that are there and new ones")
    func taking() async throws {
        let (store, url) = try store("ledger"), ids = SeededIDGenerator(start: 70_000)
        defer { try? FileManager.default.removeItem(at: url) }
        let before = try await store.transactions().count
        for (text, name, count) in [(Self.quicken, "a.qif", 5), (Self.broker, "b.ofx", 4)] {
            let file = try read(text, name)
            let trial = try await store.take(file, isTrial: true, isUnplaced: isUnplaced, ids: ids)
            #expect(trial.new == count && trial.known == 0 && trial.warnings.isEmpty)
            _ = try await store.take(file, isTrial: false, isUnplaced: isUnplaced, ids: ids)
            let again = try await store.take(file, isTrial: false, isUnplaced: isUnplaced, ids: ids)
            #expect(again.new == 0 && again.known == count && !again.targets.contains(.new))
        }
        #expect(try await store.transactions().count == before + 9)
        #expect(try await store.faults().isSound)
        await store.close()
        // As a file, too.
        let opened = try BookStore(url: url), flat = LocalFlat.flat(try await opened.accounts())
        #expect(flat["Expenses:Food:Groceries"] == "EXPENSE" && flat["Expenses:Books"] == "EXPENSE", "\(flat)")
        let acme = try #require(flat.first { $0.key.hasSuffix(":Acme Corp") }), id = try #require(LocalFlat.id(acme.key, in: try await opened.accounts()))
        let held = try await opened.holding(in: id, through: "2026-12-31").count
        #expect(acme.value == "STOCK" && held.num == 6 && held.denom == 1)
        await opened.close()
    }

    @Test("the table that GnuCash writes comes back whole, with every side", arguments: ["ledger", "portfolio", "currency"])
    func table(_ name: String) async throws {
        let (store, url) = try store(name), ids = SeededIDGenerator(start: 80_000)
        defer { try? FileManager.default.removeItem(at: url) }
        let (text, count) = try await store.csv(.entries), file = try read(text, "a.csv")
        let voided = try await store.transactions().filter(\.voided).count
        #expect(file.entries.count == count - voided && file.warnings.isEmpty, "\(file.warnings)")
        // All of it is known, and after one is gone, that one is new.
        #expect(try await store.take(file, isTrial: true, isUnplaced: isUnplaced, ids: ids).new == 0)
        let all = try await store.transactions(), gone = try #require(all.first { $0.splits.count > 2 || $0.splits.contains { $0.quantity != nil && $0.quantity != $0.value } } ?? all.first)
        try await store.deleteTransaction(gone.guid)
        #expect(try await store.take(file, isTrial: false, isUnplaced: isUnplaced, ids: ids).new == 1)
        let back = try await store.transactions().filter { $0.description == gone.description && $0.date.prefix(10) == gone.date.prefix(10) }
        func plain(_ one: StoredTransaction) -> [String] {
            one.splits.map { let (value, count) = ($0.value.normalized(), ($0.quantity ?? $0.value).normalized()); return "\($0.accountGuid) \(value.num)/\(value.denom) \(count.num)/\(count.denom) \($0.reconcileState)" }.sorted()
        }
        #expect(back.contains { plain($0) == plain(gone) }, "\(back.map(plain)) \(plain(gone))")
        await store.close()
    }
}

private enum LocalFlat {
    static func flat(_ accounts: [Account], _ above: String = "") -> [String: String] {
        accounts.reduce(into: [:]) { found, one in
            let path = one.accountType == "ROOT" ? "" : above + one.name
            if !path.isEmpty { found[path] = one.accountType }
            found.merge(flat(one.children, path.isEmpty ? "" : path + ":")) { one, _ in one }
        }
    }

    static func id(_ wanted: String, in accounts: [Account], _ above: String = "") -> Guid? {
        for one in accounts {
            let path = one.accountType == "ROOT" ? "" : above + one.name
            if path == wanted { return one.guid }
            if let found = id(wanted, in: one.children, path.isEmpty ? "" : path + ":") { return found }
        }
        return nil
    }
}
