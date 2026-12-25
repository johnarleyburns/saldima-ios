// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

/// The form, on a real book in a real file.
@MainActor
@Suite("Entries by hand")
struct EntryModelTests {
    private let phone = Phone()
    private let files = FakeCacheFiles()

    /// One launch of the app.
    private struct Desk {
        let tools: LocalBook, overview: OverviewModel, cache: SecureCache
        let bank: Overview.Account, expense: Overview.Account, income: Overview.Account
    }

    private func desk() async throws -> Desk {
        if phone.books.open == nil {
            try await phone.addBook { store, accounts in
                let bank = try need(accounts, "BANK"), expense = try need(accounts, "EXPENSE")
                try await phone.post(store, "2027-02-01", "Sale", from: try need(accounts, "INCOME"), to: bank, 500_00)
                try await phone.post(store, "2027-03-01", "Paper", from: bank, to: expense, 80_50)
            }
        }
        let tools = phone.tools
        let cache = SecureCache(
            files: files, cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let used = try #require(overview.overview).accounts.filter { AmountText.direction($0.balance) != .zero }
        func account(_ type: String) throws -> Overview.Account { try #require(used.first { $0.type == type }) }
        return Desk(
            tools: tools, overview: overview, cache: cache, bank: try account("BANK"), expense: try account("EXPENSE"),
            income: try account("INCOME"))
    }

    private func new(_ desk: Desk, in account: Overview.Account? = nil) async -> EntryModel {
        let model = EntryModel(
            in: account, tools: desk.tools, overview: desk.overview, cache: desk.cache, clock: phone.clock,
            ids: phone.ids, when: phone.when)
        await model.prepare()
        return model
    }

    private func change(_ desk: Desk, _ what: String) async throws -> EntryModel {
        let transaction = try await transaction(desk, what)
        return EntryModel(
            changing: transaction, tools: desk.tools, overview: desk.overview, cache: desk.cache, when: phone.when)
    }

    private func transaction(_ desk: Desk, _ what: String) async throws -> BookTransaction {
        let found = try await desk.tools.call(SearchTransactions(query: what)).transactions
        #expect(found.count == 1)
        return try await desk.tools.call(GetTransaction(transactionId: try #require(found.first).guid)).transaction
    }

    private func balance(_ desk: Desk, _ account: Overview.Account) async throws -> String {
        try await desk.tools.call(GetOverview()).accounts.first { $0.id == account.id }?.balance.rawValue ?? "gone"
    }

    @Test("an expense needs an amount, a description, a category and where it was paid from")
    func expense() async throws {
        let desk = try await desk()
        let model = await new(desk)
        #expect(model.kind == .expense && model.date.rawValue == "2027-06-16")
        #expect(!model.canSave && !model.hasChanges)
        model.amount = "1,012.40"
        model.what = " Desk "
        model.choose(desk.expense.id, for: .other)
        #expect(!model.canSave)
        model.choose(desk.bank.id, for: .money)
        #expect(model.title(of: .money) == "Paid from" && model.accountName(on: .money) == desk.bank.name)
        #expect(model.canSave && model.hasChanges)
        await model.save()
        #expect(model.isSaved && model.problem == nil && !model.canSave)

        #expect(try await balance(desk, desk.bank) == "-592.90")
        #expect(try await balance(desk, desk.expense) == "1092.90")
        let saved = try await transaction(desk, "Desk")
        #expect(saved.description == "Desk" && saved.date.rawValue == "2027-06-16")
    }

    @Test("money coming in goes the other way, and a transfer from one account to the other")
    func otherKinds() async throws {
        let desk = try await desk()
        let income = await new(desk, in: desk.income)
        #expect(income.kind == .income && income.account(on: .other) == desk.income.id)
        (income.amount, income.what) = ("20", "Refund of fees")
        income.choose(desk.bank.id, for: .money)
        await income.save()
        #expect(try await balance(desk, desk.bank) == "439.50")
        #expect(try await balance(desk, desk.income) == "-520.00")

        let transfer = await new(desk, in: desk.bank)
        transfer.choose(desk.expense.id, for: .other)
        transfer.kind = .transfer
        // It was a category, and may be no place to move money to.
        #expect(transfer.account(on: .other) == nil && transfer.account(on: .money) == desk.bank.id)
        let places = transfer.choices(for: .other).sections.flatMap(\.rows).map(\.id)
        #expect(!places.contains(desk.bank.id) && places.contains(desk.expense.id))
    }

    @Test("sent twice, it is in the book once")
    func once() async throws {
        let desk = try await desk()
        let call = CreateEntry(
            id: phone.ids.guid(), date: try #require(Day("2027-06-01")), description: "Stamps",
            amount: try #require(Amount("5.00")), from: desk.bank.id, to: desk.expense.id)
        _ = try await desk.tools.call(call)
        // Another launch.
        #expect(try await phone.tools.call(call).transactionId == call.id)
        #expect(try await balance(desk, desk.bank) == "414.50")
    }

    @Test("starts from what was chosen last time")
    func habits() async throws {
        let desk = try await desk()
        let first = await new(desk)
        (first.amount, first.what) = ("4", "Corner Shop")
        first.choose(desk.expense.id, for: .other)
        first.choose(desk.bank.id, for: .money)
        await first.save()
        let second = await new(desk)
        #expect(second.account(on: .money) == desk.bank.id && !second.hasChanges)
        second.what = "corner shop"
        #expect(second.account(on: .other) == desk.expense.id)
        second.what = "corner shops"
        #expect(second.account(on: .other) == nil)
    }

    @Test("changes the amount, the day and the words of what is there")
    func changes() async throws {
        let desk = try await desk()
        let before = try await transaction(desk, "Paper")
        let model = try await change(desk, "Paper")
        #expect(!model.isNew && model.isSimple && model.kind == .expense && model.amount == "80.50")
        #expect(model.account(on: .money) == desk.bank.id && model.account(on: .other) == desk.expense.id)
        #expect(!model.canSave)
        (model.amount, model.what) = ("81.5", "Printer paper")
        model.pickedDate = try #require(phone.when.date(of: try #require(Day("2027-03-02"))))
        await model.save()
        #expect(model.isSaved)
        let after = try await transaction(desk, "Printer paper")
        #expect(after.guid == before.guid && after.splits.map(\.splitId) == before.splits.map(\.splitId))
        #expect(after.date.rawValue == "2027-03-02")
        #expect(try await balance(desk, desk.bank) == "418.50")
        #expect(try await balance(desk, desk.expense) == "81.50")
    }

    /// The owner's own case: something the desktop could not place.
    @Test("money left in Imbalance gets a category in two taps")
    func placesImbalance() async throws {
        let loose = Mutex<Guid?>(nil)
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK")
            let imbalance = try await store.createAccount(.init(name: "Imbalance-USD", type: .bank), ids: phone.ids)
            loose.withLock { $0 = imbalance }
            try await phone.post(store, "2027-02-01", "Sale", from: try need(accounts, "INCOME"), to: bank, 500_00)
            try await phone.post(store, "2027-02-03", "Rent", from: bank, to: try need(accounts, "EXPENSE"), 10_00)
            try await phone.post(store, "2027-02-02", "Unknown shop", from: bank, to: imbalance, 12_50)
            try await phone.post(store, "2027-02-04", "Unknown payer", from: imbalance, to: bank, 7_50)
        }
        let desk = try await desk()
        #expect(desk.overview.totals?.unplaced.map(\.line.amount) == ["$5.00"])
        let spent = try await change(desk, "Unknown shop")
        #expect(spent.kind == .expense && spent.accountName(on: .other) == "Imbalance-USD" && !spent.canSave)
        spent.choose(desk.expense.id, for: .other)
        await spent.save()
        let earned = try await change(desk, "Unknown payer")
        #expect(earned.kind == .income && earned.accountName(on: .other) == "Imbalance-USD")
        earned.choose(desk.income.id, for: .other)
        await earned.save()
        await desk.overview.refreshAfterChange()
        #expect(desk.overview.totals?.unplaced.isEmpty == true)
        #expect(desk.overview.changes == 1)
        #expect(try await balance(desk, desk.income) == "-507.50")
    }

    @Test("a split of three keeps its amounts, and each side can move")
    func parts() async throws {
        let ids = Mutex<[Guid]>([])
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK"), expense = try need(accounts, "EXPENSE")
            let fees = try await store.createAccount(.init(name: "Bank fees", type: .expense), ids: phone.ids)
            ids.withLock { $0 = [fees] }
            try await phone.post(store, "2027-02-01", "Sale", from: try need(accounts, "INCOME"), to: bank, 500_00)
            _ = try await store.post(
                date: "2027-02-02", description: "Loan",
                splits: [
                    StoredSplit(accountGuid: expense, value: try Money(num: 30_00, denom: 100)),
                    StoredSplit(accountGuid: expense, value: try Money(num: 2_00, denom: 100)),
                    StoredSplit(accountGuid: bank, value: try Money(num: -32_00, denom: 100)),
                ],
                ids: phone.ids)
        }
        let desk = try await desk(), fees = try #require(ids.withLock { $0.first })
        let model = try await change(desk, "Loan")
        #expect(!model.isSimple && model.canMoveParts && model.parts.map(\.amount) == ["$30.00", "$2.00", "\u{2212}$32.00"])
        #expect(!model.canSave)
        model.choose(fees, for: .part(model.parts[1].id))
        #expect(model.parts[1].account == "Bank fees" && model.canSave)
        await model.save()
        #expect(model.isSaved)
        #expect(try await balance(desk, desk.expense) == "30.00")
    }

    @Test("says before saving that a reconciled side loses its mark")
    func reconciled() async throws {
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK")
            try await phone.post(store, "2027-02-01", "Sale", from: try need(accounts, "INCOME"), to: bank, 500_00)
            try await phone.post(store, "2027-02-02", "Rent", from: bank, to: try need(accounts, "EXPENSE"), 10_00)
            let rent = try #require(try await store.transactions().first { $0.description == "Rent" })
            let side = try #require(rent.splits.first { $0.accountGuid == bank }?.guid)
            try await store.setSplitReconcileState(
                transactionGuid: rent.guid, splitGuid: side, state: "y", reconcileDate: "2027-02-28 10:59:00 +0000")
        }
        let desk = try await desk()
        let model = try await change(desk, "Rent")
        model.what = "Rent for February"
        #expect(model.warning == nil)
        model.amount = "11"
        #expect(model.warning != nil)
        await model.save()
        #expect(try await transaction(desk, "Rent").splits.allSatisfy { $0.reconcileState == .new })
    }

    @Test("deletes, and leaves alone what GnuCash has locked")
    func deletes() async throws {
        let desk = try await desk()
        let paper = try await transaction(desk, "Paper")
        #expect(paper.isLocked == false)
        let changes = Mutex(0)
        let list = ActivityModel(
            account: desk.bank, tools: desk.tools, cache: desk.cache, clock: phone.clock, when: phone.when)
        await list.load()
        let row = try #require(list.days.first?.rows.first)
        let model = TransactionModel(
            row.header(currency: "USD"), tools: desk.tools, clock: phone.clock, ids: phone.ids, when: phone.when
        ) { changes.withLock { $0 += 1 } }
        #expect(!model.canChange)
        await model.load()
        #expect(model.canChange && model.title == "Paper")
        #expect(await model.delete())
        #expect(changes.withLock { $0 } == 1)
        await list.refreshAfterChange()
        #expect(list.days.flatMap(\.rows).map(\.title) == ["Sale"])
        #expect(try await balance(desk, desk.bank) == "500.00")
        #expect(await !model.delete() && model.deleteProblem?.contains("no longer") == true)

        let store = try BookStore(url: phone.books.file(of: try #require(phone.books.open).id))
        let sale = try #require(try await store.transactions().first)
        try await store.voidTransaction(sale.guid, reason: "Twice", voidTime: "2027-06-16 00:00:00 +0000")
        await store.close()
        let tools = phone.tools
        await #expect(throws: ToolFailure.self) { try await tools.call(DeleteEntry(transactionId: sale.guid)) }
        await #expect(throws: ToolFailure.self) {
            try await tools.call(ChangeEntry(transactionId: sale.guid, date: Day("2027-01-01")!, description: "x"))
        }
    }

    @Test("a refusal is shown, and what was typed stays")
    func refused() async throws {
        let desk = try await desk()
        let model = await new(desk, in: desk.bank)
        (model.amount, model.what) = ("4", "Tea")
        model.choose(phone.ids.guid(), for: .other)
        await model.save()
        #expect(!model.isSaved && model.problem == "That account is no longer in your book.")
        #expect(model.amount == "4" && model.canSave)
    }

    @Test("after a change, the transaction shows what the book says now")
    func reloads() async throws {
        let desk = try await desk()
        let list = ActivityModel(
            account: desk.bank, tools: desk.tools, cache: desk.cache, clock: phone.clock, when: phone.when)
        await list.load()
        let shown = TransactionModel(
            try #require(list.days.first?.rows.first).header(currency: "USD"), tools: desk.tools, clock: phone.clock,
            ids: phone.ids, when: phone.when)
        await shown.load()
        let model = try await change(desk, "Paper")
        (model.amount, model.what) = ("90", "Ink")
        await model.save()
        await shown.reload()
        #expect(shown.title == "Ink" && shown.summary.hasPrefix("$90.00"))
        #expect(shown.splits.map(\.amount).contains("$90.00"))
    }
}
