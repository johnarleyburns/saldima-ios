// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// A dinar has a thousand fils, so its amounts have three places.
@MainActor
@Suite("Currencies with three places")
struct DinarTests {
    private let phone = Phone()
    /// Always the same one: another would not know what this one has saved.
    private let tools: LocalBook
    private let overview: OverviewModel
    private let cache: SecureCache

    init() async throws {
        let book = try phone.books.make(from: BookTemplates.by(id: "small-business"), currency: "KWD", ids: phone.ids)
        _ = try await phone.books.add(book, named: "Kuwait.gnucash", clock: phone.clock, ids: phone.ids)
        cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        tools = phone.tools
        overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
    }

    private func account(_ type: String, _ place: Int = 0) throws -> Overview.Account {
        let all = try #require(overview.overview).accounts.filter { $0.type == type && !$0.placeholder }
        try #require(all.count > place)
        return all[place]
    }

    private func new(_ kind: EntryModel.Kind, _ amount: String) throws -> EntryModel {
        let model = EntryModel(in: nil, tools: tools, overview: overview, cache: cache, clock: phone.clock, ids: phone.ids, when: phone.when)
        (model.kind, model.amount, model.what) = (kind, amount, "Something new")
        model.choose(try account("BANK").id, for: .money)
        model.choose(try account(kind == .income ? "INCOME" : "EXPENSE").id, for: .other)
        return model
    }

    @Test("all three are typed, kept and shown")
    func entry() async throws {
        let sale = try new(.income, "1,250.125")
        #expect(sale.currency == "KWD" && sale.canSave)
        await sale.save()
        #expect(sale.isSaved)
        let lunch = try new(.expense, "4.5")
        await lunch.save()
        #expect(lunch.isSaved)
        await overview.refresh()
        let bank = try account("BANK")
        #expect(bank.balance.rawValue == "1245.625")
        #expect(AmountText.text(bank.balance, currency: bank.currency) == "KWD 1,245.625")
        #expect(overview.overview?.summary.netProfit.rawValue == "1245.625")

        // Opened again, nothing about it has changed.
        let found = try #require(try await tools.call(SearchTransactions(query: "Something new")).transactions.first)
        let kept = try await tools.call(GetTransaction(transactionId: found.guid)).transaction
        let again = EntryModel(changing: kept, tools: tools, overview: overview, cache: cache, ids: phone.ids, when: phone.when)
        #expect(!again.hasChanges)
        again.what = "Lunch or sale"
        #expect(again.canSave)
        await again.save()
        #expect(again.isSaved)
        await overview.refresh()
        #expect(try account("BANK").balance.rawValue == "1245.625")
    }

    @Test("a split comes to the last fils")
    func split() async throws {
        let model = try new(.expense, "10.000")
        model.addLine()
        let lines = model.lines
        try #require(lines.count == 2)
        model[amount: lines[0]] = "3.333"
        #expect(model.rest == "6.667")
        model[amount: lines[1]] = "6.666"
        #expect(model.difference == "KWD 0.001 is not placed yet.")
    }

    @Test("a statement is compared to the last fils")
    func reconcile() async throws {
        let sale = try new(.income, "20.005")
        await sale.save()
        await overview.refresh()
        let model = ReconcileModel(try account("BANK"), tools: tools, clock: phone.clock, when: phone.when) {}
        await model.load()
        model.ending = "20.004"
        model.tickAll(true)
        #expect(model.difference == "\u{2212}KWD 0.001" && !model.canFinish)
        model.ending = "20.005"
        #expect(model.canFinish)
        await model.finish()
        #expect(model.isDone && model.problem == nil)
    }

    @Test("what is typed with three places", arguments: [
        ("en_US", "1.234", "1.234"), ("en_US", "1,234", "1234"), ("de_DE", "1,234", "1.234"), ("de_DE", "1.234", "1234"), ("en_US", "1,234.5", "1234.5"),
        ("en_US", "0.001", "0.001"),
    ])
    func typed(locale: String, typed: String, meant: String) {
        #expect(NewReceiptModel.amount(from: typed, in: "KWD", habits: NumberHabits(Locale(identifier: locale))) == Amount(meant))
    }

    @Test("dollars still have two")
    func dollars() throws {
        #expect(NewReceiptModel.amount(from: "1.234", in: "USD", habits: NumberHabits(Locale(identifier: "en_US"))) == nil)
        #expect(Mils.typed(12_500, in: "USD") == "12.50" && Mils.typed(12_500, in: "KWD") == "12.500" && Mils.typed(12_000, in: "JPY") == "12")
        #expect(try Money.parseExact("0.125").written() == "0.125")
        #expect(try Money(num: 1, denom: 3).written() == "0.33")
        #expect(AmountText.text(try #require(Amount("7.50")), currency: "TND") == "TND 7.500")
    }

    @Test("an account can be in dinars of another country")
    func chooser() async throws {
        let form = AccountFormModel(in: nil, tools: tools, overview: overview, clock: phone.clock, when: phone.when) {}
        #expect(form.units.contains("BHD") && form.units.first == "KWD")
    }

    @Test("a statement from the bank keeps all three places")
    func statement() async throws {
        let model = ImportModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        let file = "Date,Description,Amount\n2027-05-04,Sale,1250.125\n2027-05-10,Lunch,-4.500\n"
        await model.read([(name: "May.csv", data: Data(file.utf8))])
        model.choose(try account("BANK").id)
        #expect(model.totals?.moneyIn == "KWD 1,250.125" && model.totals?.moneyOut == "KWD 4.500")
        await model.add()
        #expect(model.problem == nil)
        let waiting = try await tools.call(ListPendingBankTransactions()).items
        #expect(Set(waiting.map(\.amount.rawValue)) == ["1250.125", "-4.50"])
    }
}
