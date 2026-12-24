// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

private func id(_ character: Character) -> Guid { Guid(String(repeating: character, count: 32))! }

@Suite("Amounts for people")
struct AmountTextTests {
    @Test("keeps every digit, however many", arguments: [
        ("0.00", "$0.00"), ("-0.00", "$0.00"), ("84.17", "$84.17"), ("-84.17", "\u{2212}$84.17"),
        ("1000", "$1,000"), ("1234567.891", "$1,234,567.891"), ("999.90", "$999.90"),
        ("900719925474099.93", "$900,719,925,474,099.93"),
    ])
    func exact(raw: String, shown: String) throws {
        #expect(AmountText.text(try #require(Amount(raw)), currency: "USD") == shown)
    }

    @Test("signs, currencies and turning round")
    func signs() throws {
        let amount = try #require(Amount("-2150.00"))
        #expect(AmountText.text(amount, currency: "USD", negated: true) == "$2,150.00")
        #expect(AmountText.text(amount, currency: "USD", negated: true, sign: .both) == "+$2,150.00")
        #expect(AmountText.text(amount, currency: "USD", sign: .both) == "\u{2212}$2,150.00")
        #expect(AmountText.text(amount, currency: "USD", sign: .none) == "$2,150.00")
        #expect(AmountText.text(amount, currency: "EUR") == "\u{2212}\u{20AC}2,150.00")
        #expect(AmountText.text(amount, currency: "CHF") == "\u{2212}CHF 2,150.00")
        #expect(AmountText.text(try #require(Amount("0")), currency: "USD", negated: true, sign: .both) == "$0")
    }
}

@Suite("Dates for people")
struct WhenTextTests {
    private let when: WhenText
    private let calendar: Calendar

    init() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        self.calendar = calendar
        when = WhenText(calendar: calendar, locale: Locale(identifier: "en_US"))
    }

    private func at(_ text: String) throws -> Date { try #require(Instant(text)).date }
    /// ICU puts a narrow space before AM and PM.
    private func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ")
    }

    @Test("says today and yesterday by the phone's own midnight")
    func moments() throws {
        // 00:30 on the 24th in Chicago.
        let now = try at("2026-12-24T06:30:00Z")
        #expect(plain(when.moment(try at("2026-12-24T06:05:00Z"), now: now)) == "today, 12:05 AM")
        #expect(plain(when.moment(try at("2026-12-24T05:55:00Z"), now: now)) == "yesterday, 11:55 PM")
        #expect(plain(when.moment(try at("2026-12-21T20:05:00Z"), now: now)) == "Dec 21, 2:05 PM")
    }

    @Test("names the year only when it is another one")
    func years() throws {
        let now = try at("2026-12-24T06:30:00Z")
        #expect(plain(when.moment(try at("2025-12-21T20:05:00Z"), now: now)) == "Dec 21, 2025, 2:05 PM")
        #expect(when.shortDay(try at("2026-12-22T03:00:00Z"), now: now) == "Dec 21")
        #expect(when.shortDay(try #require(Day("2026-11-30")), now: now) == "Nov 30")
        #expect(when.shortDay(try #require(Day("2025-12-31")), now: now) == "Dec 31, 2025")
    }

    private func dates() throws -> BookDates {
        BookDates(when: when, now: try at("2026-12-24T20:00:00Z"))
    }

    @Test("says how current the book is")
    func book() throws {
        let facts = try dates().facts(
            Overview.Freshness(
                bankUpdatedAt: Instant("2026-12-23T20:05:00Z"), bankUpdatedBy: .statement,
                reconciledOn: Day("2026-11-30"), latestTransactionOn: Day("2026-12-21"),
                waitingSince: Day("2026-12-05"), changedAt: Instant("2026-12-24T18:00:00Z"),
                closedThrough: Day("2025-12-31")),
            downloadedAt: try at("2026-12-24T19:45:00Z"))
        #expect(facts.map { "\($0.label): \(plain($0.value))" } == [
            "As of: Today, 1:45 PM",
            "Last change: Today, 12:00 PM",
            "Last bank update: Yesterday, 2:05 PM (statement)",
            "Newest transaction: Dec 21",
            "Last reconciled: Nov 30",
            "Bank items waiting since: Dec 5",
            "Books closed through: Dec 31, 2025",
        ])
    }

    @Test("a new book says never, and leaves out what has not happened")
    func newBook() throws {
        let facts = try dates().facts(Overview.Freshness(), downloadedAt: try at("2026-12-24T19:45:00Z"))
        #expect(facts.dropFirst().map { "\($0.label): \($0.value)" } == [
            "Last change: Never", "Last bank update: Never", "Newest transaction: Never",
            "Last reconciled: Never",
        ])
    }

    @Test("says how current one account is, if a bank has anything to do with it")
    func account() throws {
        func account(linked: Bool = false, updated: String? = nil, reconciled: String? = nil) throws -> Overview.Account {
            Overview.Account(
                id: try #require(Guid(String(repeating: "a", count: 32))), name: "Checking", path: "Checking",
                type: "BANK", currency: "USD", balance: try #require(Amount("1.00")),
                total: try #require(Amount("1.00")), creditNormal: false, placeholder: false,
                hidden: false, bankLinked: linked, bankUpdatedAt: updated.flatMap { Instant($0) },
                reconciledOn: reconciled.flatMap { Day($0) }, latestTransactionOn: Day("2026-12-21"),
                waitingSince: linked ? Day("2026-12-20") : nil)
        }
        let dates = try dates()
        #expect(dates.line(for: try account()) == nil)
        #expect(dates.line(for: try account(updated: "2026-12-22T15:00:00Z", reconciled: "2026-11-30"))
            == "Bank Dec 22 \u{B7} Newest Dec 21 \u{B7} Reconciled Nov 30")
        #expect(dates.line(for: try account(linked: true))
            == "Bank never \u{B7} Newest Dec 21 \u{B7} Reconciled never \u{B7} Waiting since Dec 20")
    }

    @Test("a day in the book is the same day everywhere")
    func days() throws {
        let now = try at("2026-12-24T06:30:00Z")
        #expect(when.day(try #require(Day("2026-12-21")), now: now) == "Mon, Dec 21")
        #expect(when.day(try #require(Day("2025-12-31")), now: now) == "Wed, Dec 31, 2025")
    }
}

@Suite("The account list")
struct AccountListTests {
    private func account(
        _ letter: Character, _ name: String, _ type: String, under parent: Character? = nil,
        balance: String = "0.00", total: String? = nil, hidden: Bool = false, linked: Bool = false
    ) -> Overview.Account {
        Overview.Account(
            id: id(letter), parentId: parent.map(id), name: name, path: name, type: type, currency: "USD",
            balance: Amount(balance)!, total: Amount(total ?? balance)!,
            creditNormal: ["LIABILITY", "CREDIT", "PAYABLE", "INCOME", "EQUITY"].contains(type),
            placeholder: false, hidden: hidden, bankLinked: linked
        )
    }

    /// Section titles, then one line for each row, as the screen reads.
    private func shown(_ list: AccountList) -> [String] {
        var lines: [String] = []
        for section in list.sections {
            lines.append(section.title)
            for row in section.rows {
                let indent = String(repeating: "  ", count: row.depth + 1)
                let note = row.note.map { " (\($0))" } ?? ""
                lines.append("\(indent)\(row.name) \(row.amount)\(note)")
            }
        }
        return lines
    }

    @Test("groups by the top accounts, and shows what a parent holds in all")
    func sections() {
        let list = AccountList([
            account("1", "Assets", "ASSET", total: "150.00"),
            account("2", "Bank", "BANK", under: "1", balance: "50.00", total: "150.00"),
            account("3", "Trust", "BANK", under: "2", balance: "100.00", linked: true),
            account("4", "Liabilities", "LIABILITY", total: "-20.00"),
            account("5", "Visa", "CREDIT", under: "4", balance: "-20.00", linked: true),
        ], showsAll: false)
        #expect(shown(list) == [
            "Assets", "  Bank $150.00", "    Trust $100.00 (Bank linked)",
            "Liabilities", "  Visa $20.00 (You owe \u{B7} Bank linked)",
        ])
        #expect(!list.leavesSomeOut)
    }

    @Test("money reads the natural way round")
    func directions() {
        let list = AccountList([
            account("1", "Assets", "ASSET"),
            account("2", "Overdrawn", "BANK", under: "1", balance: "-5.00"),
            account("3", "Liabilities", "LIABILITY"),
            account("4", "Overpaid", "CREDIT", under: "3", balance: "7.00"),
            account("5", "Settled", "CREDIT", under: "3"),
            account("6", "Income", "INCOME"),
            account("7", "Sales", "INCOME", under: "6", balance: "-90.00"),
            account("8", "Equity", "EQUITY"),
            account("9", "Drawings", "EQUITY", under: "8", balance: "30.00"),
        ], showsAll: false)
        #expect(shown(list) == [
            "Assets", "  Overdrawn \u{2212}$5.00",
            "Liabilities", "  Overpaid $7.00 (In your favor)", "  Settled $0.00",
            "Income", "  Sales $90.00",
            "Equity", "  Drawings \u{2212}$30.00",
        ])
        #expect(list.sections[0].rows[0].spoken == "Overdrawn, minus $5.00")
        #expect(list.sections[1].rows[0].spoken == "Overpaid, In your favor, $7.00")
    }

    @Test("leaves out what is hidden or never used, and says that it did")
    func leftOut() {
        let accounts = [
            account("1", "Assets", "ASSET", total: "10.00"),
            account("2", "Old", "BANK", under: "1", total: "10.00", hidden: true),
            account("3", "Inside old", "BANK", under: "2", balance: "10.00"),
            account("4", "Empty", "BANK", under: "1"),
            account("5", "Expenses", "EXPENSE", balance: "3.00", total: "3.00"),
            account("6", "Unused", "EXPENSE", under: "5"),
            account("7", "Cancels out", "EXPENSE", under: "5"),
            account("8", "Up", "EXPENSE", under: "7", balance: "4.00"),
            account("9", "Down", "EXPENSE", under: "7", balance: "-4.00"),
        ]
        let usual = AccountList(accounts, showsAll: false)
        #expect(usual.leavesSomeOut)
        #expect(shown(usual) == [
            "Assets", "  Empty $0.00",
            "Expenses", "  Expenses $3.00", "  Cancels out $0.00", "    Up $4.00", "    Down \u{2212}$4.00",
        ])
        let all = AccountList(accounts, showsAll: true)
        #expect(all.leavesSomeOut)
        #expect(all.sections.flatMap(\.rows).count == 8)
    }

    @Test("an account whose parent is missing is still shown")
    func orphan() {
        let list = AccountList([account("2", "Lost", "BANK", under: "1", balance: "1.00")], showsAll: false)
        #expect(shown(list) == ["Lost", "  Lost $1.00"])
    }
}
