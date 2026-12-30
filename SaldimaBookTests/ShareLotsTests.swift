// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 drew, from scripts/lots-answers.py.
@Suite("Shares in lots")
struct ShareLotsTests {
    private struct Case: Decodable {
        let from: String, to: String, closed: Bool, rows: [[String]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    @Test("what was bought and sold, what is left, and the gains by how long they were kept")
    func lots() async throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/lots.json")))
        #expect(cases.count == 12)
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/lots-desktop.gnucash"))
        func cents(_ text: String) -> Int { Int(text.filter { $0.isNumber || $0 == "-" }) ?? 0 }
        func cents(_ money: Money) -> Int { Int((Double(money.num) / Double(money.denom) * 100).rounded()) }
        for one in cases {
            var options = ShareLots.Options()
            options.showsClosed = one.closed
            let mine = try await store.shareLots(from: one.from, to: one.to, options)
            let right = one.rows.filter { !["Lot Title", "Account Lots Total", "Grand Total", ""].contains($0[0]) }
            let lots = mine.rows.flatMap(\.lots)
            #expect(lots.map(\.title) == right.map { $0[0] }, "\(one.from) \(one.to)")
            func list(_ sums: ShareLots.Sums) -> [Int] { [sums.bought, sums.soldCost, sums.sold, sums.cost, sums.value, sums.short, sums.long, sums.openShort, sums.openLong].map { cents($0) } }
            func list(_ row: [String]) -> [Int] { [4, 8, 9, 12, 13, 14, 15, 17, 18].map { cents(row[$0]) } }
            for (lot, row) in zip(lots, right) {
                #expect(list(lot.sums) == list(row), "\(one.from) \(one.to) \(lot.title)")
                // How long a year is there we could not find out: some differ by a tenth of a percent.
                #expect(abs((lot.rate ?? 0) - cents(row[16]) * 10) <= 20 && abs((lot.openRate ?? 0) - cents(row[19]) * 10) <= 20, "\(one.from) \(one.to) \(lot.title) \(lot.rate ?? 0) \(lot.openRate ?? 0)")
            }
            #expect(list(mine.total) == list(try #require(one.rows.last)))
        }
        let whole = try await store.shareLots(from: "2023-01-01", to: "2025-12-31")
        #expect(whole.isComplete && whole.rows.map(\.loose) == [0, 1, 0, 0, 0])
        #expect(whole.rows.flatMap(\.lots).filter(\.isMixed).map(\.title) == ["Cedar 1"] && whole.rows.first?.lots.first?.closed == "2025-03-03")
        // The price of the day itself counts, and without one nothing is said to be lost.
        #expect(try await store.shareLots(from: "2023-01-01", to: "2024-12-31").total.value.num > 0)
        let early = try await store.shareLots(from: "2023-01-01", to: "2024-11-30")
        #expect(!early.isComplete && early.total.openLong.num == 0 && early.total.openShort.num == 0)
        await store.close()
    }

    private struct Option: Decodable {
        enum Value: Decodable {
            case text(String), yes(Bool)

            init(from decoder: any Decoder) throws {
                let one = try decoder.singleValueContainer()
                self = if let text = try? one.decode(String.self) { .text(text) } else { .yes(try one.decode(Bool.self)) }
            }
        }

        struct Row: Decodable {
            let text: String
            let cells: [String: String]?
        }

        let book: String, from: String, to: String
        let options: [String: Value]
        let rows: [Row]

        func text(_ key: String) -> String? { if case .text(let text) = options[key] { text } else { nil } }
        func flag(_ key: String, _ usual: Bool) -> Bool { if case .yes(let flag) = options[key] { flag } else { usual } }

        var asOptions: ShareLots.Options {
            var mine = ShareLots.Options()
            (mine.showsUnsorted, mine.showsEmpty) = (flag("Accounts/Include accounts with no lots", false), flag("Accounts/Include accounts with no shares", true))
            mine.years = text("Columns/Long term gains age (years)").flatMap(Double.init) ?? 1
            guard flag("Validation/Include only accounts with warnings", false) else { return mine }
            mine.warnings = [.mixed, .belowZero, .gains, .balance]
            if text("Validation/Warn if a split is not assigned to a lot") != "no" { mine.warnings?.insert(.unsorted) }
            if flag("Validation/Warn if a lot has a blank title", false) { mine.warnings?.insert(.untitled) }
            return mine
        }
    }

    /// scripts/lots-options-answers.py
    @Test("every option: ages, returns, single purchases and sales, warnings and empty accounts")
    func options() async throws {
        let cases = try JSONDecoder().decode([Option].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/lots-options.json")))
        #expect(cases.count == 21)
        /// The number of a cell, which has "10. ALDR" and "$1,600.00", or nothing.
        func number(_ text: String?) -> Double { text.flatMap { text in Double(String(text.split(separator: " ")[0]).filter { $0.isNumber || $0 == "-" || $0 == "." }) } ?? 0 }
        func number(_ money: Money) -> Double { Double(money.num) / Double(money.denom) }
        func add(_ money: Money...) -> Double { money.map(number).reduce(0, +) }
        func isSame(_ one: Double, _ other: Double) -> Bool { abs(one - other) < 0.001 }
        for one in cases {
            let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/\(one.book).gnucash")), place = "\(one.from) \(one.to) \(one.options)"
            let mine = try await store.shareLots(from: one.from, to: one.to, one.asOptions)
            await store.close()
            let accounts = one.rows.filter { $0.text.hasPrefix("Assets.Broker.") }.map { String($0.text.dropFirst("Assets.Broker.".count)) }
            // GnuCash has funds after stocks.
            #expect(mine.rows.map(\.name).sorted() == accounts.sorted(), "\(place)")
            func compare(_ sums: ShareLots.Sums, _ cells: [String: String], _ what: String) {
                var pairs: [(String, Double)] = [("Bought Value (Basis)", number(sums.bought)), ("End Basis", number(sums.cost)), ("End Value", number(sums.value))]
                switch one.text("Columns/Group gains by age (short term and long term)") {
                case "no": pairs += [("Realized Gain", add(sums.short, sums.long)), ("Unrealized Gain", add(sums.openShort, sums.openLong)), ("Sold Value", number(sums.sold))]
                case "gains-and-sales":
                    pairs += [
                        ("LT Sold Value", number(sums.soldLong)), ("LT Sold Basis", number(sums.soldCostLong)), ("ST Sold Value", number(sums.sold) - number(sums.soldLong)),
                        ("ST Sold Basis", number(sums.soldCost) - number(sums.soldCostLong)),
                    ]
                default:
                    pairs += [
                        ("ST Realized Gain", number(sums.short)), ("LT Realized Gain", number(sums.long)), ("ST Unrealized Gain", number(sums.openShort)),
                        ("LT Unrealized Gain", number(sums.openLong)), ("Sold Value", number(sums.sold)), ("Sold Basis", number(sums.soldCost)),
                    ]
                }
                // Without a price GnuCash takes everything for lost, and here it is told.
                for (name, value) in pairs where mine.isComplete || !name.contains("Unrealized") { #expect(isSame(number(cells[name]), value), "\(what) \(name) \(value) \(place)") }
                if one.flag("Columns/Show ROI columns", false) {
                    let shares = [("Realized ROI", sums.returned), ("Unrealized ROI", sums.openReturned)]
                    for (name, share) in shares where mine.isComplete || !name.contains("Unrealized") { #expect(abs(number(cells[name]) - Double(share ?? 0) / 100) <= 0.051, "\(what) \(name) \(share ?? 0) \(place)") }
                }
            }
            var name = "", lot: ShareLots.Lot?, entries: [ShareLots.Entry] = []
            for row in one.rows {
                if row.text.hasPrefix("Assets.Broker.") {
                    name = String(row.text.dropFirst("Assets.Broker.".count))
                    continue
                }
                guard let account = mine.rows.first(where: { $0.name == name }) else { continue }
                if let cells = row.cells {
                    switch row.text {
                    case "split":
                        let entry = try #require(entries.first, "\(place)")
                        entries.removeFirst()
                        #expect(isSame(number(entry.value), number(cells["Bought Value (Basis)"] ?? cells["ST Sold Value"] ?? cells["LT Sold Value"] ?? cells["Sold Value"])), "\(account.name) \(entry) \(place)")
                        #expect(isSame(number(entry.left), number(cells["End Amount"])), "\(account.name) \(entry) \(place)")
                        if one.text("Columns/Group gains by age (short term and long term)") == "gains-and-sales", let cost = entry.cost {
                            #expect(isSame(number(cost), number(cells[entry.isLong ? "LT Sold Basis" : "ST Sold Basis"])), "\(account.name) \(entry) \(place)")
                        }
                    case "Account Lots Total":
                        compare(account.sums, cells, account.name)
                        for (name, rate) in [("Realized CAGR", account.rate), ("Unrealized CAGR", account.openRate)] where mine.isComplete || !name.contains("Unrealized") {
                            #expect(abs(number(cells[name]) - Double(rate ?? 0) / 100) <= 0.25, "\(account.name) \(name) \(rate ?? 0) \(place)")
                        }
                    case "Grand Total": compare(mine.total, cells, "all")
                    default:
                        let found: ShareLots.Lot = try #require(account.lots.first { $0.title == row.text }, "\(row.text) \(place)")
                        compare(found.sums, cells, row.text)
                        (lot, entries) = (found, found.entries)
                    }
                } else if row.text.hasPrefix("Warning: Above lot's computed gain") {
                    #expect(try isSame(number(#require(lot?.written)), number(String(row.text.split(separator: "sum ")[1].split(separator: " ")[0].dropLast()))), "\(place)")
                } else if row.text.hasPrefix("Warning: Above lot has") {
                    #expect(lot?.isMixed == true, "\(place)")
                } else if row.text.contains("not assigned to a lot") {
                    // GnuCash also counts entries that only write down a gain.
                    #expect(row.text.contains(" \(account.loose) split(s)") || one.book == "portfolio-desktop", "\(place)")
                } else if row.text.hasPrefix("Warning: End amount") {
                    let held = number(row.text.split(separator: "account balance ")[1].split(separator: ". ").first.map(String.init))
                    #expect(isSame(held, try number(#require(account.held))), "\(account.name) \(held) \(place)")
                }
            }
            func told(_ start: String) -> Int { one.rows.filter { $0.text.hasPrefix(start) }.count }
            #expect(told("Warning: Above lot's computed gain") == mine.rows.flatMap(\.lots).filter { $0.written != nil }.count, "\(place)")
            #expect(told("Warning: Above lot has") == mine.rows.flatMap(\.lots).filter(\.isMixed).count && told("Warning: End amount") == mine.rows.filter { $0.held != nil }.count, "\(place)")
        }
    }
}
