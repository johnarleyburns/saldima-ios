// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// It is June 16, 2027.
@MainActor
@Suite("Schedule C, for one person and for a couple")
struct ScheduleCTests {
    private let phone = Phone()

    /// A year of a small shop, with accounts that somebody added to those of the template.
    private func open() async throws {
        try await phone.addBook { [phone] store, types in
            let bank = try need(types, "BANK"), sales = try need(types, "INCOME")
            try await phone.post(store, "2026-01-10", "Sales", from: sales, to: bank, 1000_01)
            let rent = try #require(TemplateAccount.find("Rent", in: try await store.accounts())), software = try #require(TemplateAccount.find("Software", in: try await store.accounts()))
            try await phone.post(store, "2026-02-01", "Rent", from: bank, to: rent, 100_00)
            try await phone.post(store, "2026-02-02", "Software", from: bank, to: software, 40_00)
            for (name, cents) in [("Customer refunds", 50_00), ("Purchases", 200_00), ("Meals", 33_33), ("Depreciation", 10_00), ("Home Office", 25_00), ("Zebra", 0)] as [(String, Int64)] {
                let account = try await store.createAccount(.init(name: name, type: .expense), ids: phone.ids)
                if cents > 0 { try await phone.post(store, "2026-03-01", name, from: bank, to: account, cents) }
            }
        }
    }

    private func report() async -> ReportModel {
        let model = ReportModel(.scheduleC, tools: phone.tools, clock: phone.clock, when: phone.when)
        model.choose(.lastYear)
        await model.load()
        #expect(model.trouble == nil && model.isKnown)
        return model
    }

    private func text(_ model: ReportModel) -> [String] {
        model.rows.map { ([String(repeating: "-", count: $0.depth) + $0.title] + $0.amounts).joined(separator: " | ") }
    }

    private func setUp(_ use: TaxUse) async throws -> TaxReturnModel {
        let model = TaxReturnModel(tools: phone.tools) {}
        await model.load()
        #expect(model.settings == TaxSettings() && model.kept == 0)
        var settings = TaxSettings()
        (settings.use, settings.first, settings.share) = (use, "Pat", 60)
        await model.save(settings)
        #expect(model.problem == nil && model.settings == settings)
        await model.guess()
        return model
    }

    @Test("the lines are suggested by the names, and count when somebody took them")
    func suggestions() async throws {
        try await open()
        let model = try await setUp(.business)
        var codes: [String: String?] = [:]
        for guess in model.placed { codes[guess.account.name] = guess.place?.code }
        #expect(codes == [
            "Sales": "293", "Services": "293", "Payroll": "297", "Rent": "300", "Supplies": "301", "Software": "302", "Customer refunds": "296", "Purchases": "493", "Meals": "294",
            "Depreciation": "C13", "Home Office": "C30",
        ])
        #expect(model.unsure.map(\.account.name) == ["Zebra"] && model.unsure.first?.place?.code == "302" && model.left.isEmpty)
        #expect(model.accounts(ofIncome: true).allSatisfy { $0.place == nil })

        let zebra = try #require(model.unsure.first), rent = try #require(model.placed.first { $0.account.name == "Rent" })
        model.change(zebra.id, to: nil)
        #expect(await model.applyGuesses())
        #expect(model.guesses == nil && model.kind == .person && model.kept == 11 && model.account(zebra.id)?.place == nil)
        #expect(model.account(rent.id).map(model.words) == "Schedule C: Rent on other bus prop")
        #expect(model.accounts(ofIncome: false).first { $0.name == "Home Office" }.map(model.words) == "Schedule C: Business use of your home")
        // What has a line keeps it.
        await model.guess()
        #expect(model.guesses?.map(\.account.name) == ["Zebra"])

        let form = await report()
        #expect(form.columns.isEmpty && !form.isSideBySide && form.covers == "Jan 1, 2026 to Dec 31, 2026" && !form.isChanged)
        #expect(text(form) == [
            "Part I: Income", "1  Gross receipts or sales | $1,000.01", "-Sales | $1,000.01", "2  Returns and allowances | $50.00", "-Customer refunds | $50.00", "3  Line 1 less line 2 | $950.01",
            "4  Cost of goods sold (line 42) | $200.00", "5  Gross profit | $750.01", "7  Gross income | $750.01",
            "Part II: Expenses", "13  Depreciation and section 179 | $10.00", "-Depreciation | $10.00", "20b  Rent: other business property | $100.00", "-Rent | $100.00",
            "24b  Deductible meals | $16.67", "-Meals | $16.67", "27b  Other expenses (line 48) | $40.00", "28  Total expenses | $166.67", "29  Tentative profit or loss | $583.34",
            "30  Business use of your home | $25.00", "-Home Office | $25.00", "31  Net profit or loss | $558.34",
            "Part III: Cost of Goods Sold", "36  Purchases | $200.00", "-Purchases | $200.00", "42  Cost of goods sold | $200.00",
            "Part V: Other Expenses", "Software | $40.00", "48  Total other expenses | $40.00",
        ])
        #expect(form.caveat?.hasPrefix("Only the part of the meals that can be deducted is counted. If you keep goods in stock") == true)
        var stocked = model.settings
        stocked.stock = ["2025": Stock(end: try Money(num: 300, denom: 1)), "2026": Stock(end: try Money(num: 120, denom: 1))]
        await model.save(stocked)
        let lines = text(await report())
        #expect(lines.contains("35  Inventory at beginning of year | $300.00") && lines.contains("40  Lines 35 to 39 | $500.00") && lines.contains("41  Inventory at end of year | $120.00"))
        #expect(lines.contains("4  Cost of goods sold (line 42) | $380.00") && lines.contains("42  Cost of goods sold | $380.00") && lines.contains("5  Gross profit | $570.01"))
        #expect(form.txf?.contains("N294\r\nC1\r\nL1\r\n$-33.33") == true && form.txf?.contains("C2") == false)
        #expect(form.csv.contains("\nSchedule C,31,Net profit or loss,,558.34\n") && form.html().contains("31  Net profit or loss"))
    }

    @Test("a couple has two forms, and nothing is lost between them")
    func couple() async throws {
        try await open()
        let model = try await setUp(.jointVenture)
        #expect(await model.applyGuesses())
        let form = await report(), rows = text(form)
        #expect(form.columns == ["Together", "Pat", "Second spouse"] && form.isSideBySide)
        #expect(rows.contains("1  Gross receipts or sales | $1,000.01 | $600.01 | $400.00") && rows.contains("28  Total expenses | $166.67 | $100.00 | $66.67"))
        #expect(rows.contains("31  Net profit or loss | $558.34 | $335.01 | $223.33"))
        let txf = try #require(form.txf)
        #expect(txf.contains("TS\r\nN293\r\nC1\r\nL1\r\n$600.01") && txf.contains("TS\r\nN293\r\nC2\r\nL1\r\n$400.00") && txf.contains("TS\r\nN294\r\nC2\r\nL1\r\n$-13.33"))
        let first = try #require(txf.range(of: "C2\r\n")), last = try #require(txf.range(of: "C1\r\n", options: .backwards))
        #expect(last.upperBound < first.lowerBound)

        // It goes where the book goes.
        let book = try #require(phone.books.open), copy = try phone.books.archive(book.id, clock: phone.clock)
        let other = try await phone.books.add(copy, named: "Copy.zip", clock: phone.clock, ids: phone.ids)
        #expect(phone.books.tax(of: other.id) != nil && phone.books.tax(of: other.id) == phone.books.tax(of: book.id))
    }

    @Test("private accounts go on the lines of a person")
    func household() {
        func guess(_ path: String, isIncome: Bool = false, _ use: TaxUse = .household) -> String {
            let found = TaxGuess.guess(path.split(separator: ":").map(String.init), isIncome: isIncome, for: use)
            return (found.code ?? "-") + (found.isSure ? "" : "?")
        }
        #expect(guess("Income:Salary", isIncome: true) == "460" && guess("Income:Salary:Spouse", isIncome: true) == "506?" && guess("Income:Interest Income", isIncome: true) == "287")
        #expect(guess("Income:Gifts Received", isIncome: true) == "-" && guess("Income:Odd jobs elsewhere", isIncome: true) == "-?")
        #expect(guess("Expenses:Taxes:Federal") == "461" && guess("Expenses:Taxes:Social Security") == "462" && guess("Expenses:Taxes:Medicare") == "480" && guess("Expenses:Taxes:State/Province") == "464")
        #expect(guess("Expenses:Wife's taxes:Medicare") == "510" && guess("Expenses:Property tax") == "276" && guess("Expenses:Interest:Mortgage Interest") == "283")
        #expect(guess("Expenses:Charity") == "280" && guess("Expenses:Medical Expenses") == "484" && guess("Expenses:Roth IRA") == "-" && guess("Expenses:Traditional IRA") == "262" && guess("Expenses:HSA") == "607")
        #expect(guess("Expenses:Groceries") == "-" && guess("Expenses:Auto:Repair") == "-")
        #expect(guess("Expenses:Auto:Repair", .business) == "306" && guess("Expenses:Utilities:Gas", .business) == "318" && guess("Expenses:Travel:Meals", .business) == "294")
        #expect(guess("Expenses:Federal Income Tax", .business) == "521?" && guess("Expenses:Health Insurance", .business) == "000?" && guess("Expenses:Entertainment", .business) == "-?")
        #expect(guess("Business:Advertising", .everything) == "304" && guess("Expenses:Advertising", .everything) == "-")
        #expect(guess("Income:Bank Interest", isIncome: true, .business) == "287?" && guess("Income:Consulting", isIncome: true, .business) == "293")
    }

    @Test("every suggestion fits the account that it is for")
    func fits() {
        for template in BookTemplates.all {
            func walk(_ accounts: [TemplateAccount], _ path: [String]) {
                for account in accounts {
                    let own = path + [account.name]
                    walk(account.children, own)
                    guard account.type == .income || account.type == .expense else { continue }
                    for use in TaxUse.allCases {
                        guard let code = TaxGuess.guess(own, isIncome: account.type == .income, for: use).code, code != "000", TaxExtra(rawValue: code) == nil else { continue }
                        let line = Int(code).flatMap(TaxLine.of)
                        #expect(account.type == .income ? line?.takesIncome == true : line?.takesExpenses == true, "\(own) \(code)")
                    }
                }
            }
            walk(template.roots, [])
        }
    }
}

extension TemplateAccount {
    fileprivate static func find(_ name: String, in accounts: [Account]) -> Guid? {
        for account in accounts {
            if account.name == name { return account.guid }
            if let found = find(name, in: account.children) { return found }
        }
        return nil
    }
}
