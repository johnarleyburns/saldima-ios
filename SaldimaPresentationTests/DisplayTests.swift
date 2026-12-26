// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation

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

@Suite("Numbers where people live")
struct NumberHabitsTests {
    private func text(_ amount: String, _ currency: String, _ locale: String) -> String {
        AmountText.text(Amount(amount)!, currency: currency, habits: NumberHabits(Locale(identifier: locale)))
            .replacing("\u{A0}", with: "_").replacing("\u{202F}", with: "_").replacing("\u{2019}", with: "'")
    }

    @Test("an amount is written as in the shops there", arguments: [
        ("en_US", "USD", "\u{2212}$1,234,567.50"),
        ("de_DE", "EUR", "\u{2212}1.234.567,50_\u{20AC}"),
        ("de_CH", "EUR", "\u{2212}\u{20AC}1'234'567.50"),
        ("fr_FR", "EUR", "\u{2212}1_234_567,50_\u{20AC}"),
        ("en_IN", "INR", "\u{2212}INR 12,34,567.50"),
        ("pt_BR", "USD", "\u{2212}$1.234.567,50"),
        // An amount reads from left to right, also between Hebrew words.
        ("he_IL", "USD", "\u{200E}\u{2212}1,234,567.50_$"),
    ])
    func writes(locale: String, currency: String, shown: String) {
        #expect(text("-1234567.50", currency, locale) == shown)
    }

    @Test("what was typed is understood as it is meant there", arguments: [
        ("de_DE", "1.234,50", "1234.50"), ("de_DE", "1.234", "1234"), ("de_DE", "12,5", "12.5"), ("de_DE", "12.50", "12.50"),
        ("en_US", "1,234.50", "1234.50"), ("en_US", "1,234", "1234"), ("en_US", "12,50", "12.50"),
    ])
    @MainActor func reads(locale: String, typed: String, meant: String) {
        #expect(NewReceiptModel.amount(from: typed, habits: NumberHabits(Locale(identifier: locale))) == Amount(meant))
    }

    @Test("a price keeps all its digits", arguments: [("0,125", "0.125"), ("1.234,5", "1234.5"), ("1.234", "1234"), ("12.50", "12.50"), ("-3", "-3")])
    func prices(typed: String, plain: String) {
        let germany = NumberHabits(Locale(identifier: "de_DE"))
        #expect(AmountText.plain(typed, habits: germany) == plain)
    }

    @Test("a field is filled in as this person would type it")
    func fills() {
        #expect(AmountText.typed("1234.50", habits: NumberHabits(Locale(identifier: "de_DE"))) == "1234,50")
        #expect(AmountText.typed("1234.50", habits: NumberHabits(Locale(identifier: "en_US"))) == "1234.50")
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

    /// Saudi Arabia, Thailand and Japan count years in another way, and the first
    /// one has other months too. A book does not.
    @Test("a day in the book is one of the book's own calendar, whatever the phone's is", arguments: [
        Calendar.Identifier.islamicUmmAlQura, .buddhist, .japanese, .persian,
    ])
    func calendars(identifier: Calendar.Identifier) throws {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        let when = WhenText(calendar: calendar, locale: Locale(identifier: "en_US"))
        let evening = try at("2026-12-25T03:00:00Z")
        #expect(when.dayOf(evening) == Day("2026-12-24"))
        #expect(when.date(of: Day("2026-12-24")!).map(when.dayOf) == Day("2026-12-24"))
        #expect(when.shortDay(Day("2026-12-24")!, now: evening) == "Dec 24")
        #expect(when.shortDay(evening, now: evening) == "Dec 24")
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
            "Last bank update: Yesterday, 2:05 PM",
            "Newest transaction: Dec 21",
            "Last reconciled: Nov 30",
            "Bank items waiting since: Dec 5",
            "Books closed through: Dec 31, 2025",
        ])
        // On a line of its own, or it pushes the date off a phone's screen.
        #expect(facts.compactMap(\.detail) == ["From an imported statement"])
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

@Suite("The account tree")
struct AccountTreeTests {
    private func account(
        _ letter: Character, _ name: String, _ type: String, under parent: Character? = nil,
        balance: String = "0.00", total: String? = nil, hidden: Bool = false, group: Bool = false
    ) -> Overview.Account {
        Overview.Account(
            id: id(letter), parentId: parent.map(id), name: name, path: name, type: type, currency: "USD",
            balance: Amount(balance)!, total: Amount(total ?? balance)!,
            creditNormal: ["LIABILITY", "CREDIT", "PAYABLE", "INCOME", "EQUITY"].contains(type),
            placeholder: group, hidden: hidden, bankLinked: false
        )
    }

    /// One line for each row, as the screen reads.
    private func shown(_ tree: AccountTree) -> [String] {
        tree.rows.map { row in
            let mark = switch row.branch {
            case .none: "\u{B7}"
            case .open: "-"
            case .closed: "+"
            }
            let note = row.note.map { " (\($0))" } ?? ""
            return "\(String(repeating: "  ", count: row.depth))\(mark) \(row.name) \(row.amount)\(note)"
        }
    }

    private var nested: [Overview.Account] {
        [
            account("1", "Assets", "ASSET", total: "150.00", group: true),
            account("2", "Bank", "BANK", under: "1", balance: "50.00", total: "150.00"),
            account("3", "Trust", "BANK", under: "2", balance: "60.00", total: "100.00"),
            account("4", "Escrow", "BANK", under: "3", balance: "40.00"),
            account("5", "Cash", "CASH"),
        ]
    }

    @Test("starts with the main groups open and the rest closed")
    func starts() {
        let tree = AccountTree(nested, showsAll: false)
        #expect(shown(tree) == ["- Assets $150.00", "  + Bank $150.00", "\u{B7} Cash $0.00"])
        #expect(tree.rows.map(\.isGroup) == [true, false, false])
        #expect(tree.branches == [id("1"), id("2"), id("3")])
        #expect(!tree.leavesSomeOut)
    }

    @Test("opens and closes, and remembers what was open further down")
    func turns() {
        #expect(shown(AccountTree(nested, showsAll: false, turned: [id("2")])) == [
            "- Assets $150.00", "  - Bank $150.00", "    + Trust $100.00", "\u{B7} Cash $0.00",
        ])
        #expect(shown(AccountTree(nested, showsAll: false, turned: [id("1"), id("2")])) == [
            "+ Assets $150.00", "\u{B7} Cash $0.00",
        ])
    }

    @Test("money reads the natural way round")
    func directions() {
        let tree = AccountTree([
            account("1", "Overdrawn", "BANK", balance: "-5.00"),
            account("3", "Liabilities", "LIABILITY", total: "-20.00"),
            account("4", "Overpaid", "CREDIT", under: "3", balance: "7.00"),
            account("5", "Visa", "CREDIT", under: "3", balance: "-27.00"),
            account("6", "Settled", "CREDIT", under: "3"),
            account("7", "Sales", "INCOME", balance: "-90.00"),
            account("9", "Drawings", "EQUITY", balance: "30.00"),
        ], showsAll: false)
        #expect(shown(tree) == [
            "\u{B7} Overdrawn \u{2212}$5.00",
            "- Liabilities $20.00 (You owe)", "  \u{B7} Overpaid $7.00 (In your favor)",
            "  \u{B7} Visa $27.00 (You owe)", "  \u{B7} Settled $0.00",
            "\u{B7} Sales $90.00", "\u{B7} Drawings \u{2212}$30.00",
        ])
        #expect(tree.rows.first?.spoken == "Overdrawn, minus $5.00")
        #expect(tree.rows.first { $0.name == "Overpaid" }?.spoken == "Overpaid, In your favor, $7.00")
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
        let usual = AccountTree(accounts, showsAll: false)
        #expect(usual.leavesSomeOut)
        #expect(shown(usual) == [
            "- Assets $10.00", "  \u{B7} Empty $0.00", "- Expenses $3.00", "  + Cancels out $0.00",
        ])
        let all = AccountTree(accounts, showsAll: true, turned: [id("2"), id("7")])
        #expect(all.leavesSomeOut)
        #expect(all.rows.count == 9)
    }

    @Test("an account whose parent is missing is still shown")
    func orphan() {
        let tree = AccountTree([account("2", "Lost", "BANK", under: "1", balance: "1.00")], showsAll: false)
        #expect(shown(tree) == ["\u{B7} Lost $1.00"])
    }
}
