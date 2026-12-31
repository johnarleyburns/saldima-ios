// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@Suite("Invoices in other currencies on the phone")
@MainActor
struct InvoiceCurrencyTests {
    private let phone = Phone()

    private func desk() async throws -> (tools: LocalBook, overview: OverviewModel, model: BusinessModel) {
        try await phone.addBook()
        let tools = phone.tools
        let overview = OverviewModel(
            tools: tools, cache: SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32)),
            clock: phone.clock, when: phone.when)
        await overview.refresh()
        let model = BusinessModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when) {
            await overview.refreshAfterChange()
        }
        await model.load()
        return (tools, overview, model)
    }

    @Test("a customer who is billed in euros and pays in dollars")
    func life() async throws {
        let (tools, overview, model) = try await desk()
        let form = DocumentFormModel(model)
        form.newName = "Client in Lyon"
        form.newCurrency = "EUR"
        form.lines[0].text = "Advice"
        form.lines[0].price = "100.00"
        form.lines[0].account = try #require(overview.overview?.accounts.first { $0.type == "INCOME" && !$0.placeholder }?.id)
        #expect(form.total == "\u{20AC}100.00")
        await form.save()
        #expect(form.isSaved)
        let draft = try #require(model.documents.first)
        #expect(draft.currency == "EUR")
        #expect(model.partners.first?.card.currency == "EUR")
        #expect(!model.canChangeCurrency(draft.partnerId))

        // The income account is in dollars, and nothing says how many.
        let day = phone.when.dayOf(phone.clock.now()), now = phone.clock.now()
        await model.post(draft.id, on: now, due: now)
        #expect(model.problem?.contains("EUR") == true)
        #expect(model.documents.first?.posted == nil)
        let units = try await tools.call(ListPrices()).units
        let euro = try #require(units.first { $0.code == "EUR" }), dollar = try #require(units.first { $0.code == "USD" })
        _ = try await tools.call(SavePrice(.init(id: phone.ids.guid(), unit: euro, currency: dollar, day: day, value: "1.15")))
        await model.post(draft.id, on: now, due: now)
        #expect(model.problem == nil)
        let posted = try #require(model.documents.first)
        #expect(posted.posted != nil)
        #expect(model.openText(posted) == "\u{20AC}100.00")
        // On the front page it counts in the currency of the book.
        #expect(posted.worth?.rawValue == "115.00")
        #expect(model.summary == "$115.00 to come in, $115.00 due within a week")
        #expect(model.debtors.map(\.amount) == ["\u{20AC}100.00"])
        #expect(model.page(for: posted.id)?.left.value == "\u{20AC}100.00")
        let holder = try await tools.call(GetOverview()).accounts.first { $0.type == "RECEIVABLE" && $0.currency == "EUR" }
        #expect(holder?.balance.rawValue == "100.00")

        let payment = PaymentFormModel(posted, model)
        #expect(payment.otherCurrency == "USD")
        #expect(!payment.canSave)
        await payment.loadRate()
        #expect(payment.suggestion == "115.00")
        #expect(payment.canSave)
        payment.paid = "118.00"
        await payment.save()
        #expect(payment.problem == nil)
        #expect(payment.isSaved)
        let paid = try #require(model.documents.first)
        #expect(paid.open.rawValue == "0.00")
        #expect(paid.payments.map(\.amount.rawValue) == ["100.00"])
        let bank = try await tools.call(GetOverview()).accounts.first { $0.id == payment.account }
        #expect(bank?.currency == "USD")
        #expect(bank?.balance.rawValue == "118.00")
        let report = try await tools.call(RunParty(paid.partnerId, isJob: false, from: day, to: day, isAgedByPosting: false))
        #expect(report.currency == "EUR")
        #expect(report.balance.rawValue == "0.00")
    }

    @Test("the currency of a customer changes only while there is no invoice")
    func change() async throws {
        let (tools, _, model) = try await desk()
        let form = DocumentFormModel(model)
        form.newName = "Client"
        await form.save()
        let partner = try #require(model.partners.first), draft = try #require(model.documents.first)
        #expect(partner.card.currency == "USD")
        var text = PartnerText(partner)
        text.currency = "GBP"
        await model.savePartner(partner.id, text)
        #expect(model.problem != nil)
        await model.delete(draft.id)
        #expect(model.canChangeCurrency(partner.id))
        await model.savePartner(partner.id, text)
        #expect(model.problem == nil)
        #expect(model.partners.first?.card.currency == "GBP")
        #expect(try await tools.call(ListPrices()).units.contains { $0.code == "GBP" })
    }
}
