// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// Entries by hand between accounts in different currencies. It is June 16, 2027, and the last euro was worth $1.18.
@MainActor
@Suite("Entries between currencies")
struct EntryCurrencyTests {
    private let phone = Phone()
    private let overview: OverviewModel
    private let cache: SecureCache

    init() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/currency-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Currencies.gnucash", clock: phone.clock, ids: phone.ids)
        cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        overview = OverviewModel(tools: phone.tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
    }

    private func account(_ name: String) throws -> Guid { try #require(overview.overview?.accounts.first { $0.name == name }).id }

    private func new(_ kind: EntryModel.Kind, _ amount: String, from: String, to: String) async throws -> EntryModel {
        let model = EntryModel(in: nil, tools: phone.tools, overview: overview, cache: cache, clock: phone.clock, ids: phone.ids, when: phone.when)
        (model.kind, model.amount, model.what) = (kind, amount, "Something new")
        model.choose(try account(from), for: .money)
        model.choose(try account(to), for: .other)
        await model.loadRates()
        return model
    }

    private func change(_ what: String) async throws -> EntryModel {
        EntryModel(changing: try await transaction(what), tools: phone.tools, overview: overview, cache: cache, ids: phone.ids, when: phone.when)
    }

    private func transaction(_ what: String) async throws -> BookTransaction {
        let found = try #require(try await phone.tools.call(SearchTransactions(query: what)).transactions.first)
        return try await phone.tools.call(GetTransaction(transactionId: found.guid)).transaction
    }

    private func sides(_ transaction: BookTransaction) -> [String] {
        transaction.splits.map { split in
            let name = split.accountPath.split(separator: ":").last.map(String.init) ?? ""
            return "\(name) \(split.amount.rawValue)" + (split.quantity.map { " = \($0.rawValue) \(split.unit ?? "")" } ?? "")
        }.sorted()
    }

    private func balance(_ name: String) async throws -> String {
        try #require(try await phone.tools.call(GetOverview()).accounts.first { $0.name == name }).balance.rawValue
    }

    @Test("euros paid with dollars cost what a euro was worth last, or what the person says")
    func fromDollars() async throws {
        let model = try await new(.expense, "118.00", from: "Bank", to: "Paris")
        #expect(model.currency == "USD" && model.others == ["EUR"] && model.amountTitle == "Amount in USD")
        #expect(model.suggestion(for: "EUR") == "100.00" && model.rateText(for: "EUR") == "1 EUR is 1.18 USD.")
        #expect(model.canSave)
        model[total: "EUR"] = "80"
        #expect(model.rateText(for: "EUR") == "1 EUR is 1.475 USD.")
        await model.save()
        #expect(model.isSaved)
        let kept = try await transaction("Something new")
        #expect(kept.currency == "USD")
        #expect(sides(kept) == ["Bank -118.00", "Paris 118.00 = 80.00 EUR"])
        #expect(try await balance("Paris") == "445.67")
        // The book learns the price, as it does from GnuCash.
        let price = try #require(try await phone.tools.call(ListPrices()).prices.first)
        #expect(price.unit.code == "EUR" && price.currency.code == "USD" && price.value == "1.475" && price.day.rawValue == "2027-06-16")
    }

    @Test("what a euro card pays is in euros")
    func fromEuros() async throws {
        let model = try await new(.expense, "50", from: "Euro card", to: "Food")
        #expect(model.currency == "EUR" && model.others == ["USD"] && model.suggestion(for: "USD") == "59.00")
        #expect(model.rateText(for: "USD") == "1 EUR is 1.18 USD.")
        await model.save()
        let kept = try await transaction("Something new")
        #expect(kept.currency == "EUR")
        #expect(sides(kept) == ["Euro card -50.00", "Food 50.00 = 59.00 USD"])
        #expect(try await balance("Food") == "147.10")
        let shown = TransactionModel(
            TransactionHeader(id: kept.guid, title: "", amount: "", date: kept.date, currency: "USD", isVoided: false, hasReceipt: false),
            tools: phone.tools, clock: phone.clock, ids: phone.ids, when: phone.when)
        await shown.reload()
        #expect(Set(shown.splits.map(\.amount)) == ["$59.00", "\u{2212}\u{20AC}50.00"])

        let both = try await new(.expense, "7.50", from: "Euro card", to: "Paris")
        #expect(both.currency == "EUR" && both.others.isEmpty && both.amountTitle == "Amount in EUR")
        await both.save()
        #expect(try await balance("Paris") == "373.17")
    }

    @Test("without a price the person has to say it, and yen have no cents")
    func noPrice() async throws {
        let model = try await new(.transfer, "125", from: "Bank", to: "Pounds")
        #expect(!model.canSave && model.suggestion(for: "GBP") == "0.00" && model.rateText(for: "GBP") == nil)
        model[total: "GBP"] = "100"
        #expect(model.canSave && model.rateText(for: "GBP") == "1 GBP is 1.25 USD.")
        await model.save()
        #expect(try await balance("Pounds") == "200.00")

        let yen = try await new(.transfer, "100", from: "Bank", to: "Yen")
        #expect(yen.suggestion(for: "JPY") == "15525" && yen.canSave)
        yen[total: "JPY"] = "15525.50"
        #expect(!yen.canSave)
        yen[total: "JPY"] = "15000"
        await yen.save()
        #expect(yen.isSaved)
        #expect(try await balance("Yen") == "65000.00")
    }

    @Test("a change keeps the rate it was made at")
    func changes() async throws {
        let model = try await change("Lunch in Paris")
        #expect(model.canChangeSides && model.currency == "USD" && model.amount == "23.00")
        #expect(model.suggestion(for: "EUR") == "20.00" && !model.hasChanges)
        model.amount = "46"
        #expect(model.suggestion(for: "EUR") == "40.00")
        await model.save()
        #expect(sides(try await transaction("Lunch in Paris")) == ["Bank -46.00", "Paris 46.00 = 40.00 EUR"])

        // Only the memo: the amounts stay to the cent.
        let other = try await change("Euros sold")
        other[memo: .money] = "At the airport"
        await other.save()
        #expect(other.isSaved)
        #expect(sides(try await transaction("Euros sold")) == ["Bank 590.00", "Euro bank -590.00 = -500.00 EUR"])

        // Paid with the euro card after all.
        let moved = try await change("Lunch in Paris")
        moved.choose(try account("Euro card"), for: .money)
        #expect(moved.currency == "EUR" && moved.others.isEmpty)
        moved.amount = "40"
        await moved.save()
        let kept = try await transaction("Lunch in Paris")
        #expect(kept.currency == "EUR")
        #expect(sides(kept) == ["Euro card -40.00", "Paris 40.00"])
        // Shares can be put right, with how many they are.
        let bought = try await change("Acme bought"), side = try #require(bought.shareSides.first)
        let before = try await transaction("Acme bought"), held = try #require(before.splits.first { $0.quantity != nil && $0.unit == side.name || $0.quantity != nil }?.quantity?.rawValue)
        #expect(bought.canChangeSides && bought.shareSides.count == 1 && held.hasPrefix(bought[count: side.id]) && !bought.canSave)
        bought[count: side.id] = ""
        #expect(!bought.canSave)
        bought[count: side.id] = "12.345678"
        #expect(bought.canSave)
        await bought.save()
        #expect(bought.problem == "Enter how many shares it is.")
        bought[count: side.id] = "12.5"
        await bought.save()
        #expect(bought.problem == nil && bought.isSaved)
        let after = try await transaction("Acme bought")
        #expect(after.splits.compactMap(\.quantity?.rawValue).contains("12.5000") && after.splits.map(\.amount) == before.splits.map(\.amount))
    }

    @Test("the parts of a split come to the whole in the other currency too")
    func split() async throws {
        let model = try await new(.transfer, "100", from: "Bank", to: "Paris")
        model.addLine()
        let lines = model.lines
        model[amount: lines[0]] = "33.33"
        model.choose(try account("Euro bank"), for: .line(lines[1]))
        #expect(model.suggestion(for: "EUR") == "84.75" && model.canSave)
        await model.save()
        #expect(sides(try await transaction("Something new")) == ["Bank -100.00", "Euro bank 66.67 = 56.50 EUR", "Paris 33.33 = 28.25 EUR"])
    }

    @Test("the chooser says which currency an account is in, in a schedule too")
    func choices() async throws {
        let model = try await new(.expense, "1", from: "Bank", to: "Food")
        #expect(model.amountTitle == "Amount")
        let rows = model.choices(for: .money).sections.flatMap(\.rows)
        #expect(rows.first { $0.name == "Euro card" }?.place?.hasSuffix("EUR") == true && !rows.contains { $0.name == "Acme" })
        let plan = EntryModel(
            in: nil, repeats: RepeatModel(when: phone.when), tools: phone.tools, overview: overview, cache: cache, clock: phone.clock,
            ids: phone.ids, when: phone.when)
        #expect(plan.choices(for: .money).sections.flatMap(\.rows).first { $0.name == "Euro card" }?.place?.hasSuffix("EUR") == true)
    }

    @Test("nothing is stored that says how much there is in one currency only")
    func refused() async throws {
        let bank = try account("Bank"), paris = try account("Paris"), day = try #require(Day("2027-" + "06-01"))
        let (out, into) = (try #require(Amount("-5.00")), try #require(Amount("5.00")))
        await #expect(throws: ToolFailure.self) {
            try await phone.tools.call(CreateEntry(id: phone.ids.guid(), date: day, description: "Half", sides: [.init(accountId: bank, amount: out), .init(accountId: paris, amount: into)]))
        }
        await #expect(throws: ToolFailure.self) {
            try await phone.tools.call(CreateEntry(
                id: phone.ids.guid(), date: day, description: "Wrong way", sides: [.init(accountId: bank, amount: out), .init(accountId: paris, amount: into, quantity: out)]))
        }
    }

    @Test("the statement of a euro account is taken in and reconciled in euros")
    func statement() async throws {
        let tools = phone.tools, euros = try account("Euro bank"), paris = try account("Paris"), food = try account("Food"), pounds = try account("Pounds")
        func line(_ day: String, _ amount: String, _ text: String) throws -> AddStatement.Line {
            .init(date: try #require(Day(day)), amount: try #require(Amount(amount)), text: text)
        }
        let through = try #require(Day("2027-" + "06-10"))
        _ = try await tools.call(AddStatement(
            accountId: euros, lines: [try line("2026-09-02", "-500.00", "Exchange"), try line("2027-06-05", "-20.00", "Bistro"), try line("2027-06-06", "-10.00", "Mail order")],
            balance: nil, file: Data("june".utf8), fileName: "june.csv"))
        let items = try await tools.call(ListPendingBankTransactions()).items
        let exchange = try #require(items.first { $0.description == "Exchange" }), bistro = try #require(items.first { $0.description == "Bistro" })
        let order = try #require(items.first { $0.description == "Mail order" }), known = try #require(exchange.possibleMatch)
        #expect(known.description == "Euros sold")
        // Nobody has said what a pound is worth.
        await #expect(throws: ToolFailure.self) {
            try await tools.call(CommitPendingBankTransactions(items: [.import(order.id, to: pounds)]))
        }
        _ = try await tools.call(CommitPendingBankTransactions(items: [
            .match(exchange.id, with: known.transactionId), .import(bistro.id, to: paris),
            .import(order.id, to: food),
        ]))
        #expect(sides(try await transaction("Mail order")) == ["Euro bank -10.00", "Food 10.00 = 11.80 USD"])
        #expect(sides(try await transaction("Bistro")) == ["Euro bank -20.00", "Paris 20.00"])

        let now = try await tools.call(GetReconciliation(accountId: euros, through: through))
        #expect(now.currency == "EUR" && now.lines.count == 6)
        let ending = try #require(Amount("2020.50"))
        let done = try await tools.call(Reconcile(accountId: euros, through: through, ending: ending, splitIds: now.lines.map(\.splitId), finish: true))
        #expect(done.changed == 6)
        let after = try await tools.call(GetReconciliation(accountId: euros, through: through))
        #expect(after.starting.rawValue == "2020.50" && after.lines.isEmpty)
    }

    @Test("a yen has no cents")
    func yen() async throws {
        let plain = NumberHabits(Locale(identifier: "en_US")), amount = try #require(Amount("15525.00")), odd = try #require(Amount("15525.50"))
        #expect(AmountText.text(amount, currency: "JPY", habits: plain) == "\u{A5}15,525" && AmountText.text(amount, currency: "KRW", habits: plain) == "KRW 15,525")
        #expect(AmountText.text(amount, currency: "USD", habits: plain) == "$15,525.00")
        #expect(AmountText.text(odd, currency: "JPY", habits: plain) == "\u{A5}15,525.50")

        let model = try await new(.transfer, "1500", from: "Yen", to: "Bank")
        #expect(model.currency == "JPY" && model.others == ["USD"])
        await model.save()
        let again = try await change("Something new")
        #expect(again.amount == "1500" && again.currency == "JPY")
    }
}

/// The same for what happens again and again.
@MainActor
@Suite("Plans in other currencies")
struct PlanCurrencyTests {
    private let phone = Phone()

    @Test("a rent in euros, and dollars put aside in euros, are planned, entered and changed")
    func plans() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/currency-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Currencies.gnucash", clock: phone.clock, ids: phone.ids)
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32)), tools = phone.tools
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let plans = PlansModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        func account(_ name: String) throws -> Guid { try #require(overview.overview?.accounts.first { $0.name == name }).id }
        func plan(_ what: String, _ amount: String, _ kind: EntryModel.Kind, from: String, to: String) async throws -> EntryModel {
            let form = EntryModel(
                in: nil, repeats: RepeatModel(when: phone.when), tools: tools, overview: overview, cache: cache, clock: phone.clock, ids: phone.ids, when: phone.when)
            (form.kind, form.what, form.amount) = (kind, what, amount)
            form.choose(try account(from), for: .money)
            form.choose(try account(to), for: .other)
            return form
        }
        let rent = try await plan("Rent in Paris", "50.00", .expense, from: "Euro bank", to: "Paris")
        #expect(rent.currency == "EUR")
        #expect(!rent.isTurnedEachTime)
        #expect(rent.amountTitle == "Amount in EUR")
        await rent.save()
        #expect(rent.problem == nil)
        let aside = try await plan("Aside", "118.00", .transfer, from: "Bank", to: "Euro bank")
        #expect(aside.isTurnedEachTime)
        #expect(aside.others.isEmpty)
        await aside.save()
        #expect(aside.problem == nil)
        await plans.load()
        #expect(Set(plans.all.map(\.amount)) == ["\u{20AC}50.00", "$118.00"])
        #expect(plans.due.count == 2)
        let allReady = plans.due.allSatisfy(\.isReady)
        #expect(allReady)
        await plans.enterAll()
        #expect(plans.problem == nil)
        #expect(plans.due.isEmpty)
        let found = try #require(try await tools.call(SearchTransactions(query: "Aside")).transactions.first)
        let entry = try await tools.call(GetTransaction(transactionId: found.guid)).transaction
        #expect(entry.currency == "USD")
        // The last euro was worth $1.18.
        #expect(entry.splits.contains { $0.unit == "EUR" && $0.quantity?.rawValue == "100.00" })

        let row = try #require(plans.all.first { $0.title == "Rent in Paris" })
        let form = EntryModel(planned: row.plan, tools: tools, overview: overview, cache: cache, ids: phone.ids, when: phone.when)
        #expect(form.canChangeSides)
        #expect(form.currency == "EUR")
        form.amount = "55.00"
        await form.save()
        #expect(form.problem == nil)
        await plans.load()
        #expect(plans.all.contains { $0.amount == "\u{20AC}55.00" })
        // What is ahead counts in dollars.
        let day = try #require(Day("2027-07-31")), start = try #require(Day("2027-07-01"))
        let ahead = try await tools.call(RunReport(.plannedSummary, from: start, to: day))
        let paris = try #require(ahead.rows.first { $0.name == "Paris" })
        #expect(paris.own?.amount.rawValue == "55.00")
        #expect(paris.own?.unit == "EUR")
        #expect(ahead.complete)
    }
}
