// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// Acme: 10 for $1,000, 12 for $1,320, and 5 sold for $650, whose profit nobody has counted. It is June 16, 2027.
@MainActor
@Suite("Shares bought and sold")
struct TradeTests {
    private let phone = Phone()
    private let tools: LocalBook
    private let overview: OverviewModel

    init() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/currency-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Currencies.gnucash", clock: phone.clock, ids: phone.ids)
        tools = phone.tools
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
    }

    private func account(_ name: String) throws -> Overview.Account { try #require(overview.overview?.accounts.first { $0.name == name }) }

    private func trade(_ kind: TradeModel.Kind, in name: String = "Acme") async throws -> TradeModel {
        let model = TradeModel(of: try account(name), tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when) { [overview] in await overview.refreshAfterChange() }
        model.kind = kind
        await model.ask()
        return model
    }

    private func sides(_ words: String) async throws -> [String] {
        let found = try #require(try await tools.call(SearchTransactions(query: words)).transactions.first)
        return try await tools.call(GetTransaction(transactionId: found.guid)).transaction.splits.map { split in
            let name = split.accountPath.split(separator: ":").last.map(String.init) ?? ""
            return "\(name) \(split.amount.rawValue)" + (split.quantity.map { " = \($0.rawValue) \(split.unit ?? "")" } ?? "")
        }.sorted()
    }

    @Test("a purchase with its fee in the cost")
    func buys() async throws {
        let model = try await trade(.buy)
        #expect(model.held == "17" && model.name(on: .money) == "Bank" && model.currency == "USD" && !model.canSave)
        (model.count, model.amount, model.fee) = ("2.5", "350", "4.95")
        #expect(model.priceText == "One share: 140.0000 USD" && model.usualWords == "Bought 2.5 ACME" && model.canSave)
        await model.save()
        #expect(model.isSaved && model.problem == nil)
        #expect(try await sides("Bought 2.5") == ["Acme 354.95 = 2.5000 ACME", "Bank -354.95"])
        #expect(try account("Acme").balance.rawValue == "19.5000")
        let price = try #require(try await tools.call(ListPrices()).prices.first)
        #expect(price.unit.code == "ACME" && price.value == "140.00" && price.day.rawValue == "2027-06-16")
    }

    @Test("a sale counts the profit over the oldest shares")
    func sells() async throws {
        let model = try await trade(.sell)
        // Five of the ten at $100 are left, then come those at $110.
        (model.count, model.amount, model.fee) = ("6", "900", "7")
        await model.ask()
        #expect(model.profitSuggestion == "283.00" && !model.canSave)
        model.choose(try account("Fees").id, for: .fee)
        #expect(model.profitSuggestion == "290.00")
        #expect(!model.choices(for: .income, search: "").sections.flatMap(\.rows).contains { $0.name == "Euro sales" })
        model.choose(try account("Salary").id, for: .income)
        #expect(model.canSave)
        await model.save()
        #expect(model.problem == nil)
        #expect(try await sides("Sold 6") == ["Acme -900.00 = -6.0000 ACME", "Acme 290.00 = 0.0000 ACME", "Bank 893.00", "Fees 7.00", "Salary -290.00"])

        let loss = try await trade(.sell)
        (loss.count, loss.amount, loss.profit) = ("1", "50", "-60")
        await loss.ask()
        #expect(loss.profitSuggestion == "-60.00" && loss.name(on: .income) == "Salary")
        await loss.save()
        #expect(try await sides("Sold 1 ") == ["Acme -50.00 = -1.0000 ACME", "Acme -60.00 = 0.0000 ACME", "Bank 50.00", "Salary 60.00"])

        let more = try await trade(.sell)
        (more.count, more.amount, more.profit) = ("11", "10", "0")
        await more.save()
        #expect(more.problem == "There were only 10 shares on that day.")
    }

    @Test("a dividend and a split")
    func others() async throws {
        let dividend = try await trade(.dividend)
        dividend.amount = "12.34"
        dividend.choose(try account("Salary").id, for: .income)
        await dividend.save()
        #expect(try await sides("Dividend of") == ["Acme 0.00 = 0.0000 ACME", "Bank 12.34", "Salary -12.34"])

        let split = try await trade(.split)
        split.count = "34"
        #expect(split.canSave)
        await split.save()
        #expect(split.problem == nil)
        #expect(try account("Acme").balance.rawValue == "34.0000")
        let sale = try await trade(.sell)
        (sale.count, sale.amount) = ("10", "700")
        await sale.ask()
        // Ten of them were five at $100.
        #expect(sale.profitSuggestion == "200.00")
    }

    @Test("an account for new shares")
    func newShares() async throws {
        let model = AccountFormModel(in: nil, tools: tools, overview: overview, clock: phone.clock, when: phone.when) { [overview] in await overview.refreshAfterChange() }
        model.kind = "STOCK"
        #expect(model.isShares && !model.takesOpening)
        model.card.name = "Beta"
        #expect(!model.canSave)
        (model.security.code, model.security.name) = ("BETA", "Beta Works")
        await model.save()
        #expect(model.problem == nil)
        let beta = try account("Beta")
        #expect(beta.isShares == true && beta.currency == "BETA" && beta.type == "STOCK")
        let first = try await trade(.buy, in: "Beta")
        #expect(first.held == "0" && first.name(on: .money) == "Bank")
        (first.count, first.amount) = ("3", "30")
        await first.save()
        #expect(try account("Beta").balance.rawValue == "3.0000")
        #expect(try await tools.call(ListPrices()).units.contains { $0.code == "BETA" && $0.name == "Beta Works" })

        let form = AccountFormModel(changing: beta, tools: tools, overview: overview, clock: phone.clock, when: phone.when) { [overview] in await overview.refreshAfterChange() }
        await form.load()
        #expect(form.security.code == "BETA" && !form.canChangeSecurity && form.kinds == ["STOCK", "MUTUAL"])
        form.card.name = "Beta Works"
        await form.save()
        #expect(form.problem == nil)
        #expect(try account("Beta Works").currency == "BETA")
    }
}
