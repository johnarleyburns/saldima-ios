// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A small design studio that does not exist, to look around in. It has the last
/// twelve months, so that this year's report is never empty.
enum DemoBook {
    private struct Entry {
        let day: Int, text: String, from: String, to: String, cents: Int64
    }

    /// `month` counts from 0, the oldest.
    private static func entries(_ month: Int) -> [Entry] {
        let step = Int64(month)
        return [
            Entry(day: 1, text: "Harbor Workspace, rent", from: "Business Checking", to: "Rent", cents: 1_150_00),
            Entry(day: 3, text: "Alder & Finch, logo", from: "Services", to: "Business Checking", cents: 1_800_00 + step * 75_00),
            Entry(day: 6, text: "Pixelsmith subscription", from: "Business Checking", to: "Software", cents: 64_99),
            Entry(day: 9, text: "Paper Mill Supplies", from: "Business Checking", to: "Supplies", cents: 48_20 + step * 7_35),
            Entry(day: 14, text: "Northwind Bakery, menus", from: "Services", to: "Business Checking", cents: 950_00 + (step % 3) * 220_00),
            Entry(day: 18, text: "Print shop sales", from: "Sales", to: "Business Checking", cents: 412_50 + (step % 4) * 96_25),
            Entry(day: 22, text: "Cloud Pantry hosting", from: "Business Checking", to: "Software", cents: 29_00),
            Entry(day: 27, text: "Part-time helper", from: "Business Checking", to: "Payroll", cents: 680_00),
        ]
    }

    /// `today` is "2026-12-24".
    static func fill(_ store: BookStore, today: String, ids: any IDGenerator) async throws {
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        let accounts = Dictionary(
            flat(try await store.accounts()).map { ($0.name, $0.guid) }, uniquingKeysWith: { first, _ in first })
        let parts = today.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return }
        let newest = parts[0] * 12 + parts[1] - 1

        func date(_ month: Int, _ day: Int) -> String {
            func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
            return "\(month / 12)-\(two(month % 12 + 1))-\(two(day))"
        }
        var all = [(date(newest - 11, 1), Entry(day: 1, text: "Savings to start with", from: "Owner's Equity", to: "Business Checking", cents: 5_000_00))]
        for month in 0..<12 { all += entries(month).map { (date(newest - 11 + month, $0.day), $0) } }
        let recorded = try all.filter { $0.0 <= today }.compactMap { date, entry -> BankEntry? in
            guard let from = accounts[say(Phrase(stringLiteral: entry.from))], let to = accounts[say(Phrase(stringLiteral: entry.to))] else { return nil }
            return .add(
                bankId: nil, date: date, description: entry.text, account: to, other: from,
                amount: try Money(num: entry.cents, denom: 100))
        }
        _ = try await store.record(recorded, ids: ids, fromBank: false)
    }
}
