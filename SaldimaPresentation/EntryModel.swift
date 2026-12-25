// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// The form for an expense, an income or a transfer, new or already in the book.
@MainActor
@Observable
public final class EntryModel: Identifiable {
    public enum Kind: Hashable, CaseIterable, Sendable {
        case expense, income, transfer

        public var title: String {
            switch self {
            case .expense: "Expense"
            case .income: "Income"
            case .transfer: "Transfer"
            }
        }
    }

    /// An account that can be chosen.
    public enum Side: Hashable, Identifiable, Sendable {
        /// The bank account, card or cash.
        case money
        /// The category, or where a transfer goes.
        case other
        /// One side of a transaction that has more than two.
        case part(Guid)

        public var id: Self { self }
    }

    public struct Part: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let account: String
        public let amount: String
    }

    private struct Fields: Equatable {
        var kind = Kind.expense
        var amount = ""
        var what = ""
        var date: Day
        var money: Guid?
        var other: Guid?
        var parts: [Guid: Guid] = [:]
    }

    public private(set) var isSaving = false
    public private(set) var isSaved = false
    public private(set) var problem: String?

    private var fields: Fields
    private var start: Fields
    /// Filled in from last time, and not by the person.
    private var guess: Guid?
    private var habits = NewReceiptModel.Habits()
    private let original: BookTransaction?
    private let key: Guid
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let cache: SecureCache
    private let when: WhenText
    private let onSaved: @MainActor () async -> Void

    /// A new one, that starts from the account it was asked for in.
    public init(
        in account: Overview.Account?, tools: any ToolCaller, overview: OverviewModel, cache: SecureCache,
        clock: any Clock, ids: any IDGenerator, when: WhenText, onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        original = nil
        key = ids.guid()
        (self.tools, self.overview, self.cache, self.when, self.onSaved) = (tools, overview, cache, when, onSaved)
        var fields = Fields(date: when.dayOf(clock.now()))
        if let account, !account.placeholder, account.currency == overview.overview?.book.currency,
           !LocalBook.isUnplaced(account.name) {
            switch account.type {
            case "EXPENSE": fields.other = account.id
            case "INCOME": (fields.kind, fields.other) = (.income, account.id)
            default: fields.money = account.id
            }
        }
        self.fields = fields
        start = fields
    }

    /// One that is in the book.
    public init(
        changing transaction: BookTransaction, tools: any ToolCaller, overview: OverviewModel, cache: SecureCache,
        when: WhenText, onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        original = transaction
        key = transaction.guid
        (self.tools, self.overview, self.cache, self.when, self.onSaved) = (tools, overview, cache, when, onSaved)
        var fields = Fields(what: transaction.description, date: transaction.date)
        if let (from, to) = Self.twoSides(of: transaction) {
            func account(_ split: BookTransaction.Split) -> Overview.Account? { overview.account(split.accountGuid) }
            func isLoose(_ split: BookTransaction.Split) -> Bool { LocalBook.isUnplaced(account(split)?.name ?? "") }
            fields.amount = to.amount.rawValue
            // What lies in "Imbalance" is waiting for a category.
            if account(to)?.type == "EXPENSE" && account(from)?.type != "EXPENSE" || isLoose(to) {
                (fields.kind, fields.money, fields.other) = (.expense, from.accountGuid, to.accountGuid)
            } else if account(from)?.type == "INCOME" || isLoose(from) {
                (fields.kind, fields.money, fields.other) = (.income, to.accountGuid, from.accountGuid)
            } else {
                (fields.kind, fields.money, fields.other) = (.transfer, from.accountGuid, to.accountGuid)
            }
        } else {
            for split in transaction.splits { fields.parts[split.splitId] = split.accountGuid }
        }
        self.fields = fields
        start = fields
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    // MARK: The form

    public var isNew: Bool { original == nil }
    public var hasChanges: Bool { fields != start }

    /// Two sides that mirror each other, all in the book's currency. Others keep
    /// their amounts, and only the accounts can be changed.
    public var isSimple: Bool { original.map { Self.twoSides(of: $0) != nil && isInBookCurrency } ?? true }

    public var kind: Kind {
        get { fields.kind }
        set {
            guard newValue != fields.kind else { return }
            fields.kind = newValue
            // A category for spending is not one for earning.
            fields.other = nil
            guess = nil
        }
    }

    public var amount: String {
        get { fields.amount }
        set { fields.amount = newValue }
    }

    public var what: String {
        get { fields.what }
        set {
            fields.what = newValue
            suggest()
        }
    }

    public var pickedDate: Date {
        get { when.date(of: fields.date) ?? .distantPast }
        set { fields.date = when.dayOf(newValue) }
    }

    public var date: Day { fields.date }

    public func title(of side: Side) -> String {
        switch (side, fields.kind) {
        case (.money, .expense): "Paid from"
        case (.money, .income): "Paid into"
        case (.money, .transfer): "From"
        case (.other, .transfer): "To"
        case (.other, _): "Category"
        case (.part, _): "Account"
        }
    }

    public func account(on side: Side) -> Guid? {
        switch side {
        case .money: fields.money
        case .other: fields.other
        case .part(let split): fields.parts[split]
        }
    }

    public func accountName(on side: Side) -> String? { account(on: side).flatMap(overview.account)?.name }

    public func choose(_ account: Guid, for side: Side) {
        switch side {
        case .money: fields.money = account
        case .other: (fields.other, guess) = (account, nil)
        case .part(let split): fields.parts[split] = account
        }
    }

    public func choices(for side: Side, search: String = "") -> CategoryList {
        guard let book = overview.overview else { return CategoryList(nothing: ()) }
        return switch (side, fields.kind) {
        case (.money, .expense): .paying(book, search: search)
        case (.money, .income): .receiving(book, search: search)
        case (.other, .expense): .spending(book, search: search)
        case (.other, .income): .earning(book, search: search)
        case (.money, .transfer): .everything(book, except: fields.other, search: search)
        case (.other, .transfer): .everything(book, except: fields.money, search: search)
        case (.part, _): .everything(book, except: nil, search: search)
        }
    }

    /// The sides of a transaction with more than two, or in several currencies.
    public var parts: [Part] {
        guard !isSimple, let original else { return [] }
        return original.splits.map { split in
            Part(
                id: split.splitId, account: accountName(on: .part(split.splitId)) ?? "",
                amount: AmountText.text(split.amount, currency: original.currency ?? "USD"))
        }
    }

    /// Whether another account can be chosen for the parts.
    public var canMoveParts: Bool { isInBookCurrency }

    /// Said before saving, not after.
    public var warning: String? {
        guard let original, changedSides.contains(where: { side in
            original.splits.contains { $0.splitId == side.splitId && $0.reconcileState == .reconciled }
        }) else { return nil }
        return "This side was reconciled with a statement. Saving takes that mark away."
    }

    public var canSave: Bool {
        guard !isSaving, !isSaved, isNew || hasChanges else { return false }
        guard !tidyWhat.isEmpty || original?.description.isEmpty == true else { return false }
        return !isSimple || (parsedAmount != nil && fields.money != nil && fields.other != nil && fields.money != fields.other)
    }

    // MARK: Saving

    /// Looks up what was chosen before.
    public func prepare() async {
        guard isNew, let book = overview.overview?.book.id else { return }
        habits = await cache.kept(NewReceiptModel.Habits.self, as: .receiptHabits(book: book))?.value ?? .init()
        if fields.money == nil, let usual = habits.paidFrom, overview.account(usual) != nil {
            fields.money = usual
            start.money = usual
        }
        suggest()
    }

    public func save() async {
        guard canSave else { return }
        (isSaving, problem) = (true, nil)
        defer { isSaving = false }
        do {
            if isNew {
                guard let amount = parsedAmount, let (from, to) = direction else { return }
                _ = try await tools.call(CreateEntry(
                    id: key, date: fields.date, description: tidyWhat, amount: amount, from: from, to: to))
                await remember()
            } else {
                _ = try await tools.call(ChangeEntry(
                    transactionId: key, date: fields.date, description: tidyWhat, sides: changedSides))
            }
            isSaved = true
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else {
                "That was not saved. Please try again."
            }
            return
        }
        await onSaved()
    }

    private var tidyWhat: String { fields.what.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var parsedAmount: Amount? { NewReceiptModel.amount(from: fields.amount) }

    private var direction: (from: Guid, to: Guid)? {
        guard let money = fields.money, let other = fields.other else { return nil }
        return fields.kind == .income ? (other, money) : (money, other)
    }

    private var isInBookCurrency: Bool {
        guard let original, let currency = overview.overview?.book.currency else { return original == nil }
        return original.splits.allSatisfy { overview.account($0.accountGuid)?.currency == currency }
    }

    private var changedSides: [ChangeEntry.Side] {
        guard let original else { return [] }
        let new: [ChangeEntry.Side]
        if isSimple {
            guard let (from, to) = Self.twoSides(of: original), let direction, let amount = parsedAmount,
                  let less = Amount("-\(amount.rawValue)")
            else { return [] }
            new = [
                .init(splitId: to.splitId, accountId: direction.to, amount: amount),
                .init(splitId: from.splitId, accountId: direction.from, amount: less),
            ]
        } else {
            new = original.splits.map {
                .init(splitId: $0.splitId, accountId: fields.parts[$0.splitId] ?? $0.accountGuid, amount: $0.amount)
            }
        }
        func value(_ amount: Amount) -> Money? { try? Money.parseExact(amount.rawValue).normalized() }
        return new.filter { side in
            original.splits.contains {
                $0.splitId == side.splitId
                    && ($0.accountGuid != side.accountId || value($0.amount) != value(side.amount))
            }
        }
    }

    private static func twoSides(
        of transaction: BookTransaction
    ) -> (from: BookTransaction.Split, to: BookTransaction.Split)? {
        guard transaction.splits.count == 2,
              let to = transaction.splits.first(where: { AmountText.direction($0.amount) == .positive }),
              let from = transaction.splits.first(where: { AmountText.direction($0.amount) == .negative })
        else { return nil }
        return (from, to)
    }

    private func suggest() {
        guard isNew, fields.kind == .expense, fields.other == nil || fields.other == guess else { return }
        let usual = habits.categories[tidyWhat.lowercased()].flatMap(overview.account)?.id
        (fields.other, guess) = (usual, usual)
    }

    private func remember() async {
        guard fields.kind == .expense, let book = overview.overview?.book.id else { return }
        habits.paidFrom = fields.money
        habits.categories[tidyWhat.lowercased()] = fields.other
        await cache.keep(habits, as: .receiptHabits(book: book))
    }
}
