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
@Suite("Depreciation, and a house that is rented out")
struct DepreciationModelTests {
    private let phone = Phone()
    private let tools: LocalBook

    init() { tools = phone.tools }

    private func open() async throws -> OverviewModel {
        try await phone.addBook { [phone] store, types in
            let bank = try need(types, "BANK")
            for (name, type) in [("Accumulated Depreciation", AccountType.asset), ("Depreciation", .expense), ("Rent from guests", .income), ("HOA", .expense)] {
                let account = try await store.createAccount(.init(name: name, type: type), ids: phone.ids)
                if name == "Rent from guests" { try await phone.post(store, "2026-02-01", name, from: account, to: bank, 9_000_00) }
                if name == "HOA" { try await phone.post(store, "2026-03-01", name, from: bank, to: account, 500_00) }
            }
        }
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        return overview
    }

    private func date(_ day: String) throws -> Date { try #require(Day(day).flatMap(phone.when.date)) }

    @Test("it is listed, entered once for the year, and lands on Schedule E")
    func house() async throws {
        let overview = try await open()
        let model = DepreciationModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when) { await overview.refreshAfterChange() }
        #expect(model.year == 2027)
        model.year = 2026
        await model.load()
        #expect(model.isKnown && model.cards.isEmpty && !model.canEnter)
        var draft = model.newDraft()
        #expect(model.name(of: draft.expense) == "Depreciation" && model.name(of: draft.writtenOff) == "Accumulated Depreciation")
        (draft.name, draft.cost, draft.atOnce, draft.since) = ("Lake house", "160,000", "5", try date("2025-06-15"))
        #expect(await model.save(draft))
        #expect(model.cards.map { model.text($0.now) } == ["$5,817.60"] && model.total == "$5,817.60" && model.canEnter && model.entered == nil)
        // Nothing of a building goes at once.
        #expect(model.cards.first?.asset.atOnce == .zero && model.years == [2027, 2026, 2025])
        #expect(model.cards.first.map(model.detail) == "House or apartment that is rented out (27.5 years) \u{B7} Jun 15, 2025 \u{B7} Depreciated so far: $8,969.60")
        await model.enter()
        #expect(model.problem == nil && model.entered == "$5,817.60" && !model.canEnter)
        func balance(_ name: String) -> String? { overview.overview?.accounts.first { $0.name == name }?.balance.rawValue }
        #expect(balance("Accumulated Depreciation") == "-5817.60")

        // Changed, it is entered again in the place of the first.
        var changed = model.draft(of: try #require(model.cards.first?.asset))
        #expect(changed.cost == "160000.00" && !changed.isNew && !changed.isGone)
        changed.cost = "100000"
        #expect(await model.save(changed))
        #expect(model.canEnter)
        await model.enter()
        #expect(model.entered == "$3,636.00" && balance("Accumulated Depreciation") == "-3636.00")
        #expect(model.csv.hasSuffix("160000.00,2025-06-15,0.00,0%,5817.60,8969.60\n") == false && model.csv.contains("100000.00,2025-06-15,0.00,0%,3636.00,5606.00"))

        // On the return.
        let tax = TaxReturnModel(tools: tools) {}
        await tax.load()
        var settings = TaxSettings()
        settings.use = .rental
        await tax.save(settings)
        await tax.guess()
        #expect(tax.placed.first { $0.account.name == "Depreciation" }?.place?.code == "E18")
        #expect(tax.placed.first { $0.account.name == "HOA" }.flatMap(\.place).map(tax.words) == "Schedule E: Other expenses")
        #expect(await tax.applyGuesses())
        #expect(tax.accounts(ofIncome: false).first { $0.name == "Depreciation" }.map(tax.words) == "Schedule E: Depreciation expense or depletion")
        let report = ReportModel(.scheduleE, tools: tools, clock: phone.clock, when: phone.when)
        report.choose(.lastYear)
        await report.load()
        #expect(report.rows.map { ([$0.title] + $0.amounts).joined(separator: " | ") } == [
            "Part I: Rental Real Estate and Royalties", "3  Rents received | $9,000.00", "Rent from guests | $9,000.00", "18  Depreciation expense or depletion | $3,636.00",
            "Depreciation | $3,636.00", "19  Other | $500.00", "HOA | $500.00", "20  Total expenses | $4,136.00", "21  Income or loss | $4,864.00",
        ])
        #expect(report.caveat?.contains("not in the TXF file") == true && report.csv.contains("\nSchedule E,21,Income or loss,,4864.00\n") && report.columns.isEmpty)

        // It goes where the book goes, and what is in the book stays.
        let book = try #require(phone.books.open), copy = try phone.books.archive(book.id, clock: phone.clock)
        let other = try await phone.books.add(copy, named: "Copy.zip", clock: phone.clock, ids: phone.ids)
        #expect(phone.books.tax(of: other.id) == phone.books.tax(of: book.id))
        #expect(await model.delete(changed.id))
        #expect(model.cards.isEmpty && model.entered == "$3,636.00")
    }

    @Test("a car has its limit, and only the part for the business counts")
    func car() async throws {
        let overview = try await open()
        let model = DepreciationModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when) {}
        model.year = 2026
        await model.load()
        var draft = model.newDraft()
        #expect(model.advice(draft).isEmpty)
        (draft.name, draft.kind, draft.cost, draft.since, draft.use, draft.allowance) = ("Van", .vehicle, "80,000", try date("2026-03-01"), 60, 100)
        #expect(model.advice(draft).count == 2)
        #expect(await model.save(draft))
        let card = try #require(model.cards.first)
        #expect(model.text(card.now) == "$12,180.00" && model.detail(card).hasPrefix("Car, van or truck (5 years), 60%") && model.draft(of: card.asset).use == 60)
        draft.isHeavy = true
        #expect(model.advice(draft) == ["For most SUVs, section 179 takes no more than $32,000.00."])
        draft.use = 50
        #expect(model.advice(draft).count == 1)
        #expect(await model.save(draft))
        #expect(model.cards.first?.asset.allowance == 0 && model.cards.first.map { model.text($0.now) } == "$4,000.00")
        (draft.isGone, draft.until, draft.soldFor, draft.saleCosts) = (true, try date("2027-04-01"), "50,000", "")
        #expect(await model.save(draft) && model.sold.isEmpty)
        model.year = 2027
        await model.load()
        // 50 percent of 80,000 less 4,000 and half of 8,000.
        #expect(model.sold.first?.name == "Van" && model.sold.first?.lines.map { [$0.line, $0.amount] } == [
            ["20", "$25,000.00"], ["21", "$40,000.00"], ["22", "$8,000.00"], ["23", "$32,000.00"], ["24", "\u{2212}$7,000.00"], ["2", "\u{2212}$7,000.00"],
        ])
        #expect(model.csv.contains("Van,24,Total gain or loss,") && model.cards.first.map { model.draft(of: $0.asset).soldFor } == "50000.00")
        draft.isGone = false
        (draft.kind, draft.cost, draft.atOnce) = (.seven, "3,000,000", "2,600,000")
        #expect(await !model.save(draft) && model.problem == "Section 179 takes no more than $2,560,000.00 in this year.")
    }

    @Test("what is missing or cannot be is said")
    func refusals() async throws {
        let overview = try await open()
        let model = DepreciationModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when) {}
        await model.load()
        var draft = model.newDraft()
        (draft.name, draft.cost) = ("Desk", "much")
        #expect(await !model.save(draft) && model.problem == "That is not an amount.")
        draft.cost = ""
        #expect(await !model.save(draft) && model.problem == "The amount must be more than zero.")
        (draft.cost, draft.isGone, draft.until) = ("900", true, try date("2020-01-01"))
        #expect(await !model.save(draft) && model.problem == "The last day is before the first one.")
        (draft.isGone, draft.writtenOff) = (false, nil)
        #expect(await !model.save(draft) && model.problem == "Choose an account.")
        #expect(model.cards.isEmpty && model.parent(for: .expense)?.type == "EXPENSE" && model.choices(.writtenOff, search: "accum").sections.flatMap(\.rows).count == 1)
    }
}
