// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// Whole entries from Quicken, from a broker and from GnuCash. Until January 1, 2027 these came in as lines of one bank account.
@Suite("Entries from a file")
struct EntryImportTests {
    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")

    private func place() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("entries-\(UUID().uuidString).gnucash") }

    private func store() async throws -> BookStore {
        let url = place()
        try BookWriter.create(at: url, template: BookTemplates.personal, ids: SeededIDGenerator())
        return try BookStore(url: url)
    }

    private func take(_ text: String, _ name: String, into store: BookStore, isTrial: Bool = false, _ accounts: [String: Guid] = [:], start: UInt64 = 90_000) async throws -> ListOutcome {
        var choices = ListChoices()
        (choices.fileName, choices.accounts) = (name, accounts)
        return try await store.take(.entries, Data(text.utf8), choices, isTrial: isTrial, ids: SeededIDGenerator(start: start))
    }

    /// "Assets:Checking" to "-100.00", and shares to how many there are.
    private func balances(_ store: BookStore) async throws -> [String: String] {
        var paths: [Guid: String] = [:]
        func walk(_ accounts: [Account], _ above: String) {
            for account in accounts {
                paths[account.guid] = above + account.name
                walk(account.children, above + account.name + ":")
            }
        }
        walk(try await store.accounts(), "")
        var sums: [String: Money] = [:]
        for transaction in try await store.transactions() {
            #expect(try transaction.splits.reduce(Money.zero) { try Money.add($0, $1.value) }.num == 0)
            for side in transaction.splits { sums[paths[side.accountGuid] ?? "?"] = try Money.add(sums[paths[side.accountGuid] ?? "?"] ?? .zero, side.quantity ?? side.value) }
        }
        return sums.filter { $0.value.num != 0 }.mapValues { Csv.number($0) }
    }

    private static let several = """
        !Option:AutoSwitch
        !Account
        NFirst Bank
        TBank
        ^
        NVisa Card
        TCCard
        ^
        !Clear:AutoSwitch
        !Type:Cat
        NDining
        E
        ^
        NGroceries
        E
        ^
        NHousehold
        E
        ^
        NWages
        I
        ^
        !Account
        NFirst Bank
        TBank
        ^
        !Type:Bank
        D1/ 1'26
        T1,000.00
        POpening Balance
        L[First Bank]
        CX
        ^
        D1/15'26
        T-100.00
        N101
        PMart
        MWeekly
        SGroceries
        EFood
        $-60.00
        SHousehold/Home
        $-40.00
        ^
        D1/20'26
        T-20.00
        PCard payment
        L[Visa Card]
        ^
        D1/31'26
        T2,000.00
        PEmployer
        LWages
        ^
        !Account
        NVisa Card
        TCCard
        ^
        !Type:CCard
        D1/16'26
        T-20.00
        PCafe
        LDining
        ^
        D1/20'26
        T20.00
        PCard payment
        L[First Bank]
        C*
        ^
        """

    @Test("several accounts of Quicken, with categories, parts, and a transfer that counts once")
    func quicken() async throws {
        let store = try await store(), trial = try await take(Self.several, "home.qif", into: store, isTrial: true)
        #expect(trial.rows.map(\.fate) == Array(repeating: .new, count: 5) && !trial.asksForDates)
        #expect(try await store.transactions().isEmpty)
        #expect(trial.places.first { $0.name == "Household" }?.newPath == "Expenses:Household" && trial.places.first { $0.name == "Groceries" }?.account != nil)

        _ = try await take(Self.several, "home.qif", into: store)
        let sums = try await balances(store)
        #expect(sums["Assets:First Bank"] == "2880" && sums["Liabilities:Visa Card"] == nil && sums["Expenses:Groceries"] == "60" && sums["Expenses:Household"] == "40")
        #expect(sums["Expenses:Dining"] == "20" && sums["Income:Wages"] == "-2000" && sums["Equity:Opening Balances"] == "-1000")
        let mart = try #require(try await store.transactions().first { $0.description == "Mart" })
        #expect(mart.splits.map(\.memo).contains("Food") && mart.date.prefix(10) == "2026-01-15")
        #expect(try await store.numberAndNotes(of: mart.guid) == ("101", "Weekly"))
        // Each side keeps what its own account said.
        let paid = try #require(try await store.transactions().first { $0.description == "Card payment" })
        #expect(Set(paid.splits.map(\.reconcileState)) == ["n", "c"])

        // The same file once more adds nothing.
        #expect(try await take(Self.several, "home.qif", into: store, start: 95_000).rows.allSatisfy { $0.fate == .same })
        #expect(try await store.transactions().count == 5)
    }

    @Test("a transfer that is a part of another entry, whichever account comes first")
    func parts() async throws {
        let bank = "!Account\nNBank A\nTBank\n^\n!Type:Bank\nD2/3/2026\nT-500.00\nPLoan\nS[House Loan]\n$-400.00\nSLoan Cost\n$-100.00\n^\n"
        let loan = "!Account\nNHouse Loan\nTOth L\n^\n!Type:Oth L\nD2/3/2026\nT400.00\nPLoan\nL[Bank A]\n^\n"
        for text in [bank + loan, loan + bank] {
            let store = try await store()
            #expect(try await take(text, "loan.qif", into: store).rows.count == 1)
            let sums = try await balances(store)
            #expect(sums["Assets:Bank A"] == "-500" && sums["Liabilities:House Loan"] == "400" && sums["Expenses:Loan Cost"] == "100")
        }
    }

    @Test("shares of Quicken: bought, split, sold, dividends and fees")
    func shares() async throws {
        let text = """
            !Account
            NBroker
            TInvst
            ^
            !Type:Security
            NApple Inc
            SAAPL
            TStock
            ^
            !Type:Invst
            D1/15/2026
            NXIn
            T5,000.00
            LGift
            ^
            D1/16/2026
            NBuy
            YApple Inc
            I100.00
            Q10
            T1005.00
            O5.00
            ^
            D1/17/2026
            NStkSplit
            YApple Inc
            Q20
            ^
            D2/15/2026
            NSell
            YApple Inc
            I60.00
            Q5
            T298.00
            O2.00
            ^
            D2/20/2026
            NDiv
            YApple Inc
            T12.50
            ^
            D2/21/2026
            NReinvDiv
            YApple Inc
            I50.00
            Q0.25
            T12.50
            ^
            D2/22/2026
            NVest
            YApple Inc
            Q3
            ^
            """
        let store = try await store(), outcome = try await take(text, "broker.qif", into: store), sums = try await balances(store)
        #expect(outcome.rows.map(\.fate) == [.new, .new, .new, .new, .new, .new, .unusable])
        // 5000 - 1005 + 298 + 12.50
        #expect(sums["Assets:Broker"] == "4305.5" && sums["Assets:Broker:Apple Inc"] == "15.25" && sums["Expenses:Commissions"] == "7" && sums["Income:Dividends"] == "-25")
        let account = try #require(outcome.places.first { $0.name == "Broker:Apple Inc" }?.newPath)
        #expect(account == "Assets:Broker:Apple Inc")
        let price = try #require(try await store.prices().first { $0.commodity.id == "AAPL" && $0.date.prefix(10) == "2026-02-15" })
        #expect(Csv.number(price.value) == "60")
    }

    @Test("what a broker writes as OFX")
    func broker() async throws {
        let text = """
            OFXHEADER:100
            <OFX><INVSTMTMSGSRSV1><INVSTMTTRNRS><INVSTMTRS><CURDEF>USD<INVACCTFROM><BROKERID>x.com<ACCTID>12345678</INVACCTFROM><INVTRANLIST>
            <BUYSTOCK><INVBUY><INVTRAN><FITID>1<DTTRADE>20260115</INVTRAN><SECID><UNIQUEID>037833100<UNIQUEIDTYPE>CUSIP</SECID><UNITS>10<UNITPRICE>100<COMMISSION>5<TOTAL>-1005</INVBUY><BUYTYPE>BUY</BUYSTOCK>
            <INVBANKTRAN><STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20260110<TRNAMT>2000<FITID>2<NAME>Deposit</STMTTRN><SUBACCTFUND>CASH</INVBANKTRAN>
            <SELLSTOCK><INVSELL><INVTRAN><FITID>3<DTTRADE>20260210</INVTRAN><SECID><UNIQUEID>037833100<UNIQUEIDTYPE>CUSIP</SECID><UNITS>-4<UNITPRICE>120<FEES>1<TOTAL>479</INVSELL><SELLTYPE>SELL</SELLSTOCK>
            <INCOME><INVTRAN><FITID>4<DTTRADE>20260220</INVTRAN><SECID><UNIQUEID>037833100<UNIQUEIDTYPE>CUSIP</SECID><INCOMETYPE>DIV<TOTAL>3.20</INCOME>
            <SPLIT><INVTRAN><FITID>5<DTTRADE>20260301</INVTRAN><SECID><UNIQUEID>037833100<UNIQUEIDTYPE>CUSIP</SECID><OLDUNITS>6<NEWUNITS>12<NUMERATOR>2<DENOMINATOR>1</SPLIT>
            </INVTRANLIST></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1><SECLISTMSGSRSV1><SECLIST><STOCKINFO><SECINFO><SECID><UNIQUEID>037833100<UNIQUEIDTYPE>CUSIP</SECID><SECNAME>APPLE &amp; CO<TICKER>AAPL</SECINFO></STOCKINFO></SECLIST></SECLISTMSGSRSV1></OFX>
            """
        let store = try await store(), outcome = try await take(text, "broker.qfx", into: store), sums = try await balances(store)
        #expect(outcome.rows.allSatisfy { $0.fate == .new } && outcome.rows.count == 5)
        #expect(sums["Assets:Investments 5678"] == "1477.2" && sums["Assets:Investments 5678:APPLE & CO"] == "12" && sums["Expenses:Commissions"] == "6" && sums["Income:Dividends"] == "-3.2")
        #expect(sums["Imbalance-USD"] == "-2000")
    }

    /// The very file that GnuCash 5.16 wrote, into a book that has only the accounts.
    @Test("GnuCash's own list of transactions, one line for each side", arguments: ["everything", "currency"])
    func list(_ name: String) async throws {
        let url = place(), bare = place()
        try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent("books/\(name)-desktop.gnucash"), to: url)
        let whole = try BookStore(url: url)
        try await whole.accountsOnly(ids: SeededIDGenerator(start: 5_000)).write(to: bare)
        let store = try BookStore(url: bare), text = String(decoding: try Data(contentsOf: Self.fixtures.appendingPathComponent("csv/\(name)-entries.csv")), as: UTF8.self)
        let outcome = try await take(text, "export.csv", into: store)
        #expect(outcome.rows.filter { $0.fate == .unusable }.map(\.note) == [])
        #expect(try await balances(store) == (try await balances(whole)))
        #expect(try await whole.transactions().count == (try await store.transactions().count))
        #expect(try await take(text, "export.csv", into: store, start: 99_000).rows.allSatisfy { $0.fate == .same })
    }

    @Test("a category goes where somebody says, and an entry without one waits")
    func choices() async throws {
        let text = "!Type:Bank\nD1/15/2026\nT-7.00\nPKiosk\nLNewspapers\n^\nD1/16/2026\nT-3.00\nPUnknown\n^\n", store = try await store()
        func id(_ name: String) async throws -> Guid {
            func find(_ accounts: [Account]) -> Guid? { accounts.lazy.compactMap { $0.name == name ? $0.guid : find($0.children) }.first }
            return try #require(find(try await store.accounts()))
        }
        let outcome = try await take(text, "Savings.qif", into: store, ["Newspapers": try await id("Utilities")])
        #expect(outcome.places.contains { $0.name == "Savings" && $0.account != nil })
        let sums = try await balances(store)
        #expect(sums["Expenses:Utilities"] == "7")
        #expect(sums["Imbalance-USD"] == "3")
    }

    @Test("which files a statement would get wrong")
    func need() {
        func need(_ text: String, _ name: String) -> EntryFile.Need { EntryFile.need(Data(text.utf8), named: name) }
        #expect(need(Self.several, "a.qif") == .must && need("!Type:Invst\nD1/1/2026\nNBuy\n^", "a.qif") == .must)
        #expect(need("!Type:Bank\nD1/1/2026\nT-5\nPX\nLFood\n^", "a.qif") == .better && need("!Type:Bank\nD1/1/2026\nT-5\nPX\n^", "a.qif") == .no)
        #expect(need("Date,Description,Amount\n2026-01-01,X,5", "a.csv") == .no)
    }
}
