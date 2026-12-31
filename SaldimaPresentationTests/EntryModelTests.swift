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
            changing: transaction, tools: desk.tools, overview: desk.overview, cache: desk.cache, ids: phone.ids, when: phone.when)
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
            sides: [
                .init(accountId: desk.expense.id, amount: Amount("5.00")!), .init(accountId: desk.bank.id, amount: Amount("-5.00")!),
            ])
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
        #expect(!model.isNew && model.canChangeSides && !model.isSplit && model.kind == .expense && model.amount == "80.50")
        #expect(model.account(on: .money) == desk.bank.id && model.account(on: .other) == desk.expense.id)
        #expect(!model.canSave)
        (model.amount, model.what) = ("81.5", "Printer paper")
        model.pickedDate = try #require(phone.when.date(of: Day("2027-03-02")!))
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

    /// 32.00 to the bank: 30.00 of rent and 2.00 of fees, with a memo each.
    private func deskWithLoan() async throws -> (desk: Desk, fees: Guid) {
        let found = Mutex<Guid?>(nil)
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK"), expense = try need(accounts, "EXPENSE")
            let fees = try await store.createAccount(.init(name: "Bank fees", type: .expense), ids: phone.ids)
            found.withLock { $0 = fees }
            try await phone.post(store, "2027-02-01", "Sale", from: try need(accounts, "INCOME"), to: bank, 500_00)
            _ = try await store.post(
                date: "2027-02-02", description: "Loan",
                splits: [
                    StoredSplit(accountGuid: expense, value: try Money(num: 30_00, denom: 100), memo: "June"),
                    StoredSplit(accountGuid: expense, value: try Money(num: 2_00, denom: 100)),
                    StoredSplit(accountGuid: bank, value: try Money(num: -32_00, denom: 100), memo: "transfer 7"),
                ],
                number: "101", notes: "paid late", ids: phone.ids)
        }
        return (try await desk(), try #require(found.withLock { $0 }))
    }

    @Test("a split of three opens as an amount and its parts, and any of it can change")
    func parts() async throws {
        let (desk, fees) = try await deskWithLoan()
        let before = try await transaction(desk, "Loan")
        #expect(before.num == "101" && before.notes == "paid late")
        #expect(before.splits.map(\.memo) == ["June", "", "transfer 7"])
        let model = try await change(desk, "Loan")
        #expect(model.isSplit && model.canChangeSides && model.kind == .expense && model.amount == "32.00")
        #expect(model.lines.map { model[amount: $0] } == ["30.00", "2.00"])
        #expect(model.account(on: .money) == desk.bank.id && model[memo: .money] == "transfer 7" && !model.canSave)
        let second = model.lines[1]
        model.choose(fees, for: .line(second))
        model[amount: second] = "3"
        #expect(model.difference == "The parts come to $1.00 too much." && !model.canSave)
        model.amount = "33"
        model[memo: .line(second)] = "late fee"
        model.notes = ""
        #expect(model.difference == nil && model.canSave)
        await model.save()
        #expect(model.isSaved)
        let after = try await transaction(desk, "Loan")
        #expect(after.splits.map(\.splitId) == before.splits.map(\.splitId))
        #expect(after.splits.map(\.memo) == ["June", "late fee", "transfer 7"] && after.num == "101" && after.notes == "")
        #expect(try await balance(desk, desk.bank) == "467.00")
        #expect(try await balance(desk, desk.expense) == "30.00")
    }

    @Test("one purchase is split between categories, and the last line takes the rest")
    func splits() async throws {
        let (desk, fees) = try await deskWithLoan()
        let model = await new(desk, in: desk.bank)
        (model.amount, model.what) = ("50", "Warehouse store")
        model.choose(desk.expense.id, for: .other)
        model.addLine()
        #expect(model.isSplit && model.lines.map { model[amount: $0] } == ["", ""] && !model.canSave)
        model[amount: model.lines[0]] = "41.80"
        #expect(model.rest == "8.20" && !model.canSave)
        model.choose(fees, for: .line(model.lines[1]))
        #expect(model.canSave)
        // A deposit that came back, in the same purchase.
        model.addLine()
        model[amount: model.lines[1]] = "-1.80"
        model.choose(desk.expense.id, for: .line(model.lines[2]))
        #expect(model.rest == "10.00" && model.canSave)
        await model.save()
        let saved = try await transaction(desk, "Warehouse store")
        #expect(saved.splits.map(\.amount.rawValue) == ["41.80", "-1.80", "10.00", "-50.00"])
        // And back to one category.
        let again = try await change(desk, "Warehouse store")
        #expect(again.lines.count == 3 && again.kind == .expense)
        again.removeLine(again.lines[2])
        again.removeLine(again.lines[1])
        #expect(!again.isSplit && again.canSave)
        await again.save()
        let whole = try await transaction(desk, "Warehouse store")
        #expect(whole.guid == saved.guid && whole.splits.map(\.amount.rawValue) == ["50.00", "-50.00"])
    }

    @Test("a pay slip: income with taxes taken off")
    func paySlip() async throws {
        let desk = try await desk()
        let model = await new(desk, in: desk.income)
        (model.amount, model.what) = ("2400", "Salary June")
        model.choose(desk.bank.id, for: .money)
        model.addLine()
        model[amount: model.lines[0]] = "3,000"
        model.choose(desk.expense.id, for: .line(model.lines[1]))
        #expect(model.rest == "-600.00" && model.canSave)
        await model.save()
        #expect(try await balance(desk, desk.income) == "-3500.00")
        #expect(try await balance(desk, desk.expense) == "680.50")
        let again = try await change(desk, "Salary June")
        #expect(again.kind == .income && again.amount == "2400.00")
        #expect(again.lines.map { again[amount: $0] } == ["3000.00", "-600.00"] && !again.hasChanges)
    }

    @Test("a copy is a new entry of today, with everything but the number")
    func copies() async throws {
        let (desk, _) = try await deskWithLoan()
        let loan = try await transaction(desk, "Loan")
        let model = EntryModel(
            copying: loan, tools: desk.tools, overview: desk.overview, cache: desk.cache, clock: phone.clock,
            ids: phone.ids, when: phone.when)
        #expect(model.isNew && !model.hasChanges && model.canSave && model.number.isEmpty && model.notes == "paid late")
        await model.save()
        let both = try await desk.tools.call(SearchTransactions(query: "Loan")).transactions
        #expect(both.map(\.date.rawValue).sorted() == ["2027-02-02", "2027-06-16"])
        #expect(try await balance(desk, desk.bank) == "436.00")
        let new = try #require(both.first { $0.guid != loan.guid })
        let whole = try await desk.tools.call(GetTransaction(transactionId: new.guid)).transaction
        #expect(whole.splits.map(\.memo) == loan.splits.map(\.memo))
        #expect(Set(whole.splits.map(\.splitId)).isDisjoint(with: loan.splits.map(\.splitId)))
    }

    @Test("a voided entry counts for nothing, and can be brought back")
    func voids() async throws {
        let (desk, _) = try await deskWithLoan()
        let list = ActivityModel(
            account: desk.bank, tools: desk.tools, cache: desk.cache, clock: phone.clock, when: phone.when)
        await list.load()
        let model = TransactionModel(
            try #require(list.days.first?.rows.first).header(currency: "USD"), tools: desk.tools, clock: phone.clock,
            ids: phone.ids, when: phone.when)
        await model.load()
        await model.void(because: "  ")
        #expect(!model.isVoided && model.canChange)
        await model.void(because: "Paid twice")
        #expect(model.isVoided && !model.canChange && model.changeProblem == nil)
        #expect(try await balance(desk, desk.bank) == "500.00")
        await model.unvoid()
        #expect(!model.isVoided && model.canChange)
        #expect(model.extras.map(\.value) == ["101", "paid late"])
        #expect(try await balance(desk, desk.bank) == "468.00")
        #expect(await model.delete())
    }

    @Test("the same the other way round, on another day, and only once")
    func reversed() async throws {
        let (desk, _) = try await deskWithLoan(), loan = try await transaction(desk, "Loan")
        let list = ActivityModel(account: desk.bank, tools: desk.tools, cache: desk.cache, clock: phone.clock, when: phone.when)
        await list.load()
        let model = TransactionModel(
            try #require(list.days.first?.rows.first).header(currency: "USD"),
            tools: desk.tools, clock: phone.clock, ids: phone.ids, when: phone.when)
        await model.load()
        #expect(model.canReverse && model.reversal == nil && model.paper == nil)
        await model.reverse(on: phone.clock.now())
        #expect(model.changeProblem == nil && !model.canReverse && model.canChange)
        #expect(try await balance(desk, desk.bank) == "500.00")
        let other = try #require(model.reversal)
        let new = try await desk.tools.call(GetTransaction(transactionId: other.id)).transaction
        #expect(new.date.rawValue == "2027-06-16" && new.description == loan.description)
        #expect(new.num == "101" && new.notes == "paid late")
        #expect(new.splits.map(\.memo) == loan.splits.map(\.memo))
        #expect(new.splits.map(\.accountGuid) == loan.splits.map(\.accountGuid))
        #expect(Set(new.splits.map(\.splitId)).isDisjoint(with: loan.splits.map(\.splitId)))
        #expect(new.reversal == nil)
        await #expect(throws: (any Error).self) { try await desk.tools.call(ReverseEntry(transactionId: loan.guid, date: loan.date)) }
        // Once that is out of the book, it can be done again.
        _ = try await desk.tools.call(DeleteEntry(transactionId: other.id))
        await model.reload()
        #expect(model.canReverse && model.reversal == nil)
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
        #expect(await !model.delete() && model.changeProblem?.contains("no longer") == true)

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
