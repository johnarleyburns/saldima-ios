// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A year in the books of a design studio that does not exist: clients, a card that
/// is paid off, a loan, savings, invoices and bills. For the pictures in the App Store
/// and on the website. Every name in it is made up.
enum ShowcaseBook {
    static let template = BookTemplate(
        id: "showcase", name: "Juniper Lane Studio", description: "",
        roots: [
            TemplateAccount(name: "Assets", type: .asset, children: [
                TemplateAccount(name: "Business Checking", type: .bank),
                TemplateAccount(name: "Business Savings", type: .bank),
                TemplateAccount(name: "Accounts Receivable", type: .receivable),
                TemplateAccount(name: "Studio Equipment", type: .asset),
            ]),
            TemplateAccount(name: "Liabilities", type: .liability, children: [
                TemplateAccount(name: "Business Card", type: .credit),
                TemplateAccount(name: "Accounts Payable", type: .payable),
                TemplateAccount(name: "Equipment Loan", type: .liability),
            ]),
            TemplateAccount(name: "Equity", type: .equity, children: [
                TemplateAccount(name: "Owner's Equity", type: .equity),
                TemplateAccount(name: "Owner's Draw", type: .equity),
            ]),
            TemplateAccount(name: "Income", type: .income, children: [
                TemplateAccount(name: "Design Services", type: .income),
                TemplateAccount(name: "Print Sales", type: .income),
            ]),
            TemplateAccount(name: "Expenses", type: .expense, children: [
                TemplateAccount(name: "Advertising", type: .expense),
                TemplateAccount(name: "Insurance", type: .expense),
                TemplateAccount(name: "Loan Interest", type: .expense),
                TemplateAccount(name: "Meals", type: .expense),
                TemplateAccount(name: "Payroll", type: .expense),
                TemplateAccount(name: "Postage", type: .expense),
                TemplateAccount(name: "Printing", type: .expense),
                TemplateAccount(name: "Rent", type: .expense),
                TemplateAccount(name: "Software", type: .expense),
                TemplateAccount(name: "Supplies", type: .expense),
            ]),
        ])

    private struct Entry {
        let day: Int, text: String, from: String, to: String, cents: Int64
    }

    private static let bank = "Business Checking", card = "Business Card"
    private static let projects: [(String, Int64)] = [
        ("Alder & Finch, logo", 3_200_00), ("Harbor Dental, website", 4_150_00), ("Tidewater Yoga, posters", 1_980_00),
        ("Marlow Cycles, catalog", 3_640_00), ("Alder & Finch, packaging", 4_475_00), ("Fern & Fable, book cover", 2_260_00),
        ("Harbor Dental, signs", 2_890_00), ("Marlow Cycles, brand guide", 5_120_00), ("Tidewater Yoga, website", 3_375_00),
        ("Fern & Fable, illustrations", 2_740_00), ("Alder & Finch, shop window", 3_980_00), ("Harbor Dental, brochure", 2_615_00),
    ]

    /// `month` counts from 0, the oldest.
    private static func entries(_ month: Int) -> [Entry] {
        let step = Int64(month)
        func charges(_ month: Int64) -> [Entry] {
            [
                Entry(day: 2, text: "Lakeside Mutual, insurance", from: card, to: "Insurance", cents: 118_00),
                Entry(day: 6, text: "Pixelsmith subscription", from: card, to: "Software", cents: 64_99),
                Entry(day: 9, text: "Paper Mill Supplies", from: card, to: "Supplies", cents: 86_40 + month * 11_35 % 97_00),
                Entry(day: 12, text: "Corner Cafe, client lunch", from: card, to: "Meals", cents: 38_60 + month * 17_45 % 52_00),
                Entry(day: 17, text: "Townsquare Ads", from: card, to: "Advertising", cents: 180_00 + month % 4 * 45_00),
                Entry(day: 21, text: "Cloud Pantry hosting", from: card, to: "Software", cents: 29_00),
            ]
        }
        let project = projects[month % projects.count]
        // Last month's bill.
        let bill = month == 0 ? [] : [
            Entry(day: 20, text: "Business Card payment", from: bank, to: card, cents: charges(step - 1).reduce(0) { $0 + $1.cents }),
        ]
        return charges(step) + bill + [
            Entry(day: 1, text: "Harbor Workspace, rent", from: bank, to: "Rent", cents: 1_450_00),
            Entry(day: 3, text: "Northwind Bakery, retainer", from: "Design Services", to: bank, cents: 2_400_00),
            Entry(day: 8, text: project.0, from: "Design Services", to: bank, cents: project.1),
            Entry(day: 11, text: "Print shop, online orders", from: "Print Sales", to: bank, cents: 612_50 + step * 137_25 % 480_00),
            Entry(day: 14, text: "Studio assistant", from: bank, to: "Payroll", cents: 1_650_00),
            Entry(day: 18, text: "Transfer to savings", from: bank, to: "Business Savings", cents: 600_00),
            Entry(day: 27, text: "Owner's draw", from: bank, to: "Owner's Draw", cents: 1_800_00),
        ]
    }

    /// What the bank still has to say, as it would come in a file: a deposit for an invoice,
    /// one that is known from before, one that is in the book already, and one that is new.
    static func bankCsv(today: String) -> String {
        func day(_ ago: Int) -> String { (try? addDays(today, -ago)) ?? today }
        return """
            Date,Description,Amount
            \(day(0)),"Marlow Cycles",1850.00
            \(day(1)),"Northwind Bakery, retainer",2400.00
            \(day(1)),"Fernway Express",-38.25
            \(day(2)),"Garden Gate Nursery",-54.80

            """
    }

    /// `today` is "2026-12-24".
    static func fill(_ store: BookStore, today: String, ids: any IDGenerator) async throws {
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        let accounts = Dictionary(
            flat(try await store.accounts()).map { ($0.name, $0.guid) }, uniquingKeysWith: { first, _ in first })
        func account(_ name: String) throws -> Guid {
            guard let found = accounts[say(Phrase(stringLiteral: name))] else { throw BookStoreError.cannotOpen }
            return found
        }
        func money(_ cents: Int64) throws -> Money { try Money(num: cents, denom: 100) }
        let parts = today.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return }
        let oldest = parts[0] * 12 + parts[1] - 12
        func date(_ month: Int, _ day: Int) -> String {
            func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
            let whole = oldest + month
            return "\(whole / 12)-\(two(whole % 12 + 1))-\(two(day))"
        }

        var all = [
            (date(0, 1), Entry(day: 1, text: "Opening balance", from: "Owner's Equity", to: bank, cents: 9_400_00)),
            (date(0, 1), Entry(day: 1, text: "Opening balance", from: "Owner's Equity", to: "Business Savings", cents: 6_000_00)),
            (date(0, 1), Entry(day: 1, text: "Plotter and workstation", from: "Equipment Loan", to: "Studio Equipment", cents: 8_600_00)),
            (try addDays(today, -2), Entry(day: 0, text: "Courier, Fernway Express", from: bank, to: "Postage", cents: 38_25)),
        ]
        for month in 0..<12 { all += entries(month).map { (date(month, $0.day), $0) } }
        _ = try await store.record(
            all.filter { $0.0 <= today }.map { date, entry in
                .add(
                    bankId: nil, date: date, description: entry.text, account: try account(entry.to), other: try account(entry.from),
                    amount: try money(entry.cents))
            }, ids: ids, fromBank: false)
        for month in 0..<12 where date(month, 5) <= today {
            let interest = 34_40 - Int64(month) * 1_10
            _ = try await store.post(
                date: date(month, 5), description: "Equipment loan, payment \(month + 1)",
                splits: [
                    StoredSplit(accountGuid: try account(bank), value: try money(-268_00)),
                    StoredSplit(accountGuid: try account("Equipment Loan"), value: try money(268_00 - interest)),
                    StoredSplit(accountGuid: try account("Loan Interest"), value: try money(interest)),
                ], ids: ids)
        }
        try await invoices(store, today: today, account, ids: ids)
    }

    private static func invoices(
        _ store: BookStore, today: String, _ account: (String) throws -> Guid, ids: any IDGenerator
    ) async throws {
        try await store.setCashBasis(true)
        var partners: [String: Guid] = [:]
        func save(
            _ kind: BusinessKind, _ number: String, _ name: String, _ email: String, _ ago: Int, _ lines: [(String, Int64, Int64)]
        ) async throws -> Guid {
            if partners[name] == nil { partners[name] = try await store.addPartner(kind, .init(name: name, email: email), ids: ids) }
            let day = try addDays(today, -ago)
            return try await store.saveDraft(
                kind, .init(
                    partner: partners[name] ?? ids.guid(), number: number, opened: day,
                    lines: lines.map { text, quantity, price in
                        .init(
                            day: day, text: text, quantity: try Money(num: quantity, denom: 1), price: try Money(num: price, denom: 100),
                            account: try account(kind == .invoice ? "Design Services" : "Printing"))
                    }), as: ids.guid(), ids: ids)
        }
        func pay(_ id: Guid, _ cents: Int64, _ ago: Int, _ kind: BusinessKind = .invoice) async throws {
            try await store.settle(
                document: id, .init(id: ids.guid(), amount: try Money(num: cents, denom: 100), day: try addDays(today, -ago), account: try account(bank)),
                holder: try account(kind == .invoice ? "Accounts Receivable" : "Accounts Payable"), ids: ids)
        }
        try await pay(save(.invoice, "1038", "Fern & Fable", "press@fernandfable.example", 58, [("Cover design", 1, 1_450_00)]), 1_450_00, 41)
        try await pay(save(.invoice, "1039", "Alder & Finch", "hello@alderfinch.example", 47, [("Label artwork", 6, 185_00)]), 1_110_00, 30)
        let yoga = try await save(.invoice, "1040", "Tidewater Yoga", "office@tidewateryoga.example", 36, [("Class schedule cards", 1, 390_00), ("Print run, 500 cards", 1, 250_00)])
        try await pay(yoga, 240_00, 20)
        _ = try await save(.invoice, "1041", "Harbor Dental", "desk@harbordental.example", 13, [("Website design", 1, 2_600_00), ("Photo editing, hours", 8, 75_00)])
        _ = try await save(.invoice, "1042", "Marlow Cycles", "shop@marlowcycles.example", 9, [("Brand refresh", 1, 1_600_00), ("Extra revisions, hours", 2, 125_00)])
        try await pay(save(.bill, "7731", "Copperplate Printers", "accounts@copperplate.example", 40, [("Posters, 200", 1, 318_00)]), 318_00, 25, .bill)
        _ = try await save(.bill, "7806", "Copperplate Printers", "accounts@copperplate.example", 6, [("Catalogs, 300", 1, 742_50)])
    }
}
