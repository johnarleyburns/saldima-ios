// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("What new invoices start with")
struct BusinessRulesTests {
    private let phone = Phone()

    /// A book in which desktop GnuCash set a usual tax, numbers, dates and the rates of a job and of an employee.
    private func open() async throws -> BusinessModel {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/properties-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Properties.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let model = BusinessModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when) {}
        await model.load()
        return model
    }

    @Test("the usual tax is on the first line, unless a customer has none")
    func tax() async throws {
        let model = try await open(), usual = try #require(model.usualTax)
        let customer = try #require(model.partners.first { $0.card.extras?.taxId == nil })
        let form = DocumentFormModel(model)
        form.partner = customer.id
        #expect(form.lines.first?.tax == usual.id)
        var card = PartnerText(customer)
        card.isUntaxed = true
        await model.savePartner(customer.id, card)
        #expect(model.problem == nil)
        let second = DocumentFormModel(model)
        second.partner = customer.id
        #expect(second.lines.first?.tax == nil)
        #expect(PartnerText(try #require(model.partners.first { $0.id == customer.id })).isUntaxed)
    }

    @Test("a job brings its rate, and a line that nobody touched is none")
    func rate() async throws {
        let model = try await open(), job = try #require(model.jobs.first { $0.number == "J2" })
        #expect(job.rate == "85.5")
        let form = DocumentFormModel(model)
        form.partner = job.partnerId
        form.job = job.id
        #expect(form.lines.map(\.price) == ["85.5"] && form.total == nil)
        form.job = nil
        #expect(form.lines.map(\.price) == [""])
        var changed = job
        changed.rate = "90"
        #expect(await model.saveJob(changed) && model.job(job.id)?.rate == "90")
        changed.rate = "x"
        #expect(await !model.saveJob(changed))
    }

    @Test("numbers and dates are as the book says, and can be changed")
    func written() async throws {
        let model = try await open()
        var rules = model.rules
        #expect(rules.dates == .pattern && rules.pattern == "%d %B %Y")
        let day = try #require(Day("2027-01-05"))
        #expect(model.printedDay(day) == "05 January 2027")
        let place = try #require(rules.counters.firstIndex { $0.id == .invoice })
        #expect(model.sample(rules.counters[place]) == "INV-00042")
        (rules.counters[place].before, rules.counters[place].digits, rules.counters[place].next) = ("2027-", 3, 1)
        rules.dates = .european
        #expect(await model.saveRules(rules))
        #expect(model.rules.dates == .european && model.printedDay(day) == "05.01.2027")
        #expect(model.sample(model.rules.counters[place]) == "2027-001")
        rules.dates = .local
        rules.counters[place].next = 0
        #expect(await !model.saveRules(rules) && model.problem == "Enter a number above zero.")
    }
}
