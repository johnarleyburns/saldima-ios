// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// Several houses, each in its own column of Schedule E. It is June 16, 2027.
@MainActor
@Suite("rental houses")
struct RentalHouseTests {
    private let phone = Phone()
    private let tools: LocalBook

    init() { tools = phone.tools }

    /// Each house has its rent, and what it costs.
    private func open(_ amounts: [(rent: Int64, cost: Int64)]) async throws {
        try await phone.addBook { [phone] store, types in
            let bank = try need(types, "BANK")
            for (index, amount) in amounts.enumerated() {
                let rent = try await store.createAccount(.init(name: "Rent \(index + 1)", type: .income), ids: phone.ids)
                let loan = try await store.createAccount(.init(name: "Loan \(index + 1)", type: .expense), ids: phone.ids)
                try await phone.post(store, "2026-02-01", "Rent", from: rent, to: bank, amount.rent)
                try await phone.post(store, "2026-03-01", "Loan", from: bank, to: loan, amount.cost)
            }
        }
    }

    private func place(_ count: Int, loan: String = "334") async throws -> TaxReturnModel {
        let tax = TaxReturnModel(tools: tools) {}
        await tax.load()
        for number in 1...count {
            await tax.place(TaxPlace(code: "326", copy: number), for: try #require(tax.accounts(ofIncome: true).first { $0.name == "Rent \(number)" }?.id))
            await tax.place(TaxPlace(code: loan, copy: number), for: try #require(tax.accounts(ofIncome: false).first { $0.name == "Loan \(number)" }?.id))
        }
        #expect(tax.problem == nil)
        return tax
    }

    private func report() async throws -> ReportModel {
        let report = ReportModel(.scheduleE, tools: tools, clock: phone.clock, when: phone.when)
        report.choose(.lastYear)
        await report.load()
        return report
    }

    private func words(_ report: ReportModel) -> [String] { report.rows.map { ([$0.title] + $0.amounts + [$0.detail]).filter { !$0.isEmpty }.joined(separator: " | ") } }

    @Test("two houses stand side by side, with their addresses, days and sums")
    func sideBySide() async throws {
        try await open([(12_000_00, 5_000_00), (9_000_00, 10_000_00)])
        let tax = try await place(2)
        #expect(tax.hasHouses && tax.houses.isEmpty && tax.year == 2027)
        var house = tax.newHouse()
        #expect(house.number == 1 && house.days == ["2027": RentalDays()])
        house.address = "  "
        #expect(await !tax.save(house) && tax.problem == "Enter an address.")
        (house.address, house.days) = ("1 Main St", ["2026": RentalDays(rented: 300, own: 100)])
        #expect(await !tax.save(house) && tax.problem == "A year does not have that many days.")
        house.days = ["2026": RentalDays(rented: 300, own: 20), "2027": RentalDays(rented: 200)]
        #expect(await tax.save(house) && tax.houses == [house] && tax.newHouse().number == 2)
        #expect(tax.detail(house) == "House or apartment for one family \u{B7} Days rented: 200")

        let report = try await report()
        #expect(report.columns == ["A", "B"] && report.isSideBySide)
        #expect(words(report) == [
            "Part I: Rental Real Estate and Royalties", "A  1 Main St | House or apartment for one family \u{B7} Days rented: 300 \u{B7} Days you used it: 20", "B  Property 2",
            "3  Rents received | $12,000.00 | $9,000.00", "Rent 1 | $12,000.00", "Rent 2 | $9,000.00",
            "12  Mortgage interest paid to banks | $5,000.00 | $10,000.00", "Loan 1 | $5,000.00", "Loan 2 | $10,000.00",
            "20  Total expenses | $5,000.00 | $10,000.00", "21  Income or loss | $7,000.00 | \u{2212}$1,000.00", "22  Deductible loss after the limit | $0.00 | \u{2212}$1,000.00",
            "All properties", "23a  All rents | $21,000.00", "23c  All mortgage interest | $15,000.00", "23d  All depreciation | $0.00", "23e  All expenses | $15,000.00",
            "24  Income | $7,000.00", "25  Losses | \u{2212}$1,000.00", "26  Total income or loss | $6,000.00",
        ])
        #expect(report.caveat?.contains("You used a property yourself.") == true)
        #expect(report.csv.contains("\nSchedule E,21,Income or loss,,7000.00,-1000.00\n"))

        // The house goes where the book goes. Without it the accounts keep their number.
        let book = try #require(phone.books.open), copy = try phone.books.archive(book.id, clock: phone.clock)
        let other = try await phone.books.add(copy, named: "Copy.zip", clock: phone.clock, ids: phone.ids)
        #expect(phone.books.tax(of: other.id) == phone.books.tax(of: book.id))
        #expect(await tax.delete(house) && tax.houses.isEmpty)
        // Another line of the same form stays with its house.
        let now = TaxPlace(code: "334", copy: 2)
        #expect(tax.place("335", after: now) == TaxPlace(code: "335", copy: 2) && tax.place("E13a", after: now).copy == 2 && tax.place("304", after: now).copy == 1)
    }

    @Test("a loss waits for the income, and what is over the limit goes to the next year")
    func limit() async throws {
        try await open([(1_000_00, 41_000_00)])
        let tax = try await place(1)
        var house = tax.newHouse()
        house.address = "1 Main St"
        #expect(await tax.save(house))
        var lines = words(try await report())
        #expect(!lines.contains { $0.hasPrefix("22") })
        #expect(try await report().caveat?.contains("depends on your income") == true)
        var settings = tax.settings
        settings.rentalYears = ["2026": RentalYear(income: TaxReturnModel.money("120,000"))]
        await tax.save(settings)
        #expect(tax.settings == settings && TaxReturnModel.typed(settings.rentalYears?["2026"]?.income) == "120000.00")
        lines = words(try await report())
        #expect(lines.suffix(3) == ["21  Income or loss | \u{2212}$40,000.00", "22  Deductible loss after the limit | \u{2212}$15,000.00", "Loss for the next year | $25,000.00"])
        (house.isFree, house.carried) = (true, ["2026": try Money(num: 5, denom: 1)])
        #expect(await tax.save(house))
        #expect(words(try await report()).last == "22  Deductible loss after the limit | \u{2212}$40,000.00")
        #expect(TaxReturnModel.money("x") == nil && LossFiling.allCases.map(TaxReturnModel.name).count == 3)
    }

    @Test("what goes from the bank into an IRA or an HSA is a deduction, and what grows there is none")
    func savings() async throws {
        try await phone.addBook { [phone] store, types in
            let bank = try need(types, "BANK")
            let wages = try await store.createAccount(.init(name: "Wages", type: .income), ids: phone.ids), ira = try await store.createAccount(.init(name: "My IRA", type: .asset), ids: phone.ids)
            let health = try await store.createAccount(.init(name: "My HSA", type: .asset), ids: phone.ids)
            try await phone.post(store, "2026-02-01", "Paid in", from: bank, to: ira, 3_000_00)
            try await phone.post(store, "2026-03-01", "Dividend", from: wages, to: ira, 50_00)
            try await phone.post(store, "2026-03-02", "From wages", from: wages, to: health, 70_00)
            try await phone.post(store, "2026-04-01", "Paid in", from: bank, to: health, 400_00)
            try await phone.post(store, "2026-05-01", "Moved", from: ira, to: health, 10_00)
            try await phone.post(store, "2026-06-01", "Back", from: ira, to: bank, 100_00)
            try await phone.post(store, "2027-01-02", "Paid in", from: bank, to: ira, 7_00)
        }
        let tax = TaxReturnModel(tools: tools) {}
        await tax.load()
        var settings = tax.settings
        settings.savings = [:]
        for (name, kind) in [("My IRA", SavingsKind.ira), ("My HSA", .health)] { settings.savings?[try #require(tax.assets.first { $0.name == name }?.id.rawValue)] = kind }
        await tax.save(settings)
        let report = ReportModel(.taxReturn, tools: tools, clock: phone.clock, when: phone.when)
        report.choose(.lastYear)
        await report.load()
        #expect(words(report).suffix(5) == ["Schedule 1", "20  IRA deduction | $3,000.00", "My IRA | $3,000.00", "13  Health savings account deduction | $400.00", "My HSA | $400.00"])
        #expect(report.caveat?.contains("limits for an IRA") == true && report.csv.contains(",400.00"))
    }

    @Test("a fourth house begins another form, and the sums are at the end")
    func four() async throws {
        try await open([(100_00, 10_00), (200_00, 20_00), (300_00, 30_00), (400_00, 40_00)])
        _ = try await place(4, loan: "335")
        let report = try await report()
        let lines = words(report)
        #expect(report.columns == ["A", "B", "C"])
        #expect(lines.filter { $0.hasPrefix("Schedule E") } == ["Schedule E (1), Part I: Rental Real Estate and Royalties", "Schedule E (2), Part I: Rental Real Estate and Royalties"])
        #expect(lines.filter { $0.hasPrefix("13b") } == ["13b  Interest: other | $10.00 | $20.00 | $30.00", "13b  Interest: other | $40.00"])
        #expect(lines.contains("A  Property 4") && lines.last == "26  Total income or loss | $900.00")
        #expect(report.rows.last?.amounts == ["", "", "$900.00"])
    }

    @Test("interest on a loan for a vehicle has its own line since 2026")
    func vehicleLoan() async throws {
        try await open([(100_00, 10_00)])
        _ = try await place(1, loan: "E13a")
        let report = try await report()
        #expect(words(report).contains("13a  Interest: vehicle loan | $10.00") && report.columns.isEmpty)
        #expect(report.caveat?.contains("Interest on a loan for a vehicle is not in the TXF file.") == true)
    }

    @Test("before 2026 it is other interest, and when a house is a home as well")
    func before() async throws {
        #expect(TaxExtra.rentalVehicleLoan.line(in: 2025) == "13" && TaxExtra.rentalVehicleLoan.line(in: 2026) == "13a" && TaxExtra.vehicleLoan.line(in: 2025) == "16b")
        #expect(RentalDays(rented: 200, own: 20).isHome == false && RentalDays(rented: 200, own: 21).isHome && !RentalDays(rented: 100, own: 14).isHome)
        #expect(RentalDays(rented: 14, own: 15).isLeftOut && !RentalDays(rented: 15, own: 16).isLeftOut)
    }
}
