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
            case .expense: say("Expense")
            case .income: say("Income")
            case .transfer: say("Transfer")
            }
        }
    }

    /// An account that can be chosen.
    public enum Side: Hashable, Identifiable, Sendable {
        /// The bank account, card or cash.
        case money
        /// The category, or where a transfer goes. The first one, when it is split.
        case other
        /// One line of a split.
        case line(Guid)

        public var id: Self { self }
    }

    /// A category and its part of the amount.
    private struct Line: Equatable {
        let id: Guid
        /// Nil while it is not in the book.
        var split: Guid?
        var account: Guid?
        var amount = ""
        var memo = ""
    }

    private struct Fields: Equatable {
        var kind = Kind.expense
        var amount = ""
        var what = ""
        var date: Day
        var number = ""
        var notes = ""
        var money: Guid?
        var moneySplit: Guid?
        var moneyMemo = ""
        var lines: [Line]
        var usesFormulas = false
        /// What was typed for other currencies: all that is in one of them together.
        var totals: [String: String] = [:]
        /// How many shares a side has, without its sign. By the line, and for the side with the money by its split.
        var counts: [Guid: String] = [:]
    }

    public private(set) var isSaving = false
    public private(set) var isSaved = false
    public private(set) var problem: String?

    /// How often it happens, for a plan.
    public let repeats: RepeatModel?

    private var fields: Fields
    private var start: Fields
    /// Filled in from last time, and not by the person.
    private var guess: Guid?
    private var habits = NewReceiptModel.Habits()
    private let original: BookTransaction?
    private let plan: Plan?
    private let key: Guid
    /// What the transaction in the book is in, and how much of another currency there was for one of it.
    private var wasIn: String?
    private var paid: [String: Money] = [:]
    /// The same from the prices in the book, by what is asked for.
    private var rates: [String: Money] = [:]
    private let ids: any IDGenerator
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let cache: SecureCache
    private let when: WhenText
    private let onSaved: @MainActor () async -> Void

    /// A new one, that starts from the account it was asked for in.
    public init(
        in account: Overview.Account?, repeats: RepeatModel? = nil, tools: any ToolCaller, overview: OverviewModel, cache: SecureCache,
        clock: any Clock, ids: any IDGenerator, when: WhenText, onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        original = nil
        (self.repeats, plan) = (repeats, nil)
        key = ids.guid()
        (self.tools, self.overview, self.cache, self.when, self.onSaved) = (tools, overview, cache, when, onSaved)
        self.ids = ids
        var fields = Fields(date: when.dayOf(clock.now()), lines: [Line(id: ids.guid())])
        if let account, !account.placeholder, account.isShares != true,
           !LocalBook.isUnplaced(account.name) {
            switch account.type {
            case "EXPENSE": fields.lines[0].account = account.id
            case "INCOME": (fields.kind, fields.lines[0].account) = (.income, account.id)
            default: fields.money = account.id
            }
        }
        self.fields = fields
        start = fields
    }

    /// The amount and the day are known already.
    func start(_ amount: String, comesIn: Bool, on day: Day) {
        (fields.kind, fields.amount, fields.date) = (comesIn ? .income : .expense, amount, day)
    }

    func start(paying amount: String, to card: Guid, text: String) {
        (fields.kind, fields.amount, fields.what, fields.money, fields.lines[0].account) = (.transfer, amount, text, nil, card)
    }

    /// As an assistant proposed it. A refund of an expense is a transfer.
    func start(_ proposed: ProposedEntry) {
        (fields.amount, fields.what, fields.date) = (proposed.amount.rawValue, proposed.text, proposed.day)
        switch (proposed.from.type, proposed.to.type) {
        case ("INCOME", _): (fields.kind, fields.money, fields.lines[0].account) = (.income, proposed.to.id, proposed.from.id)
        case (_, "EXPENSE"): (fields.kind, fields.money, fields.lines[0].account) = (.expense, proposed.from.id, proposed.to.id)
        default: (fields.kind, fields.money, fields.lines[0].account) = (.transfer, proposed.from.id, proposed.to.id)
        }
    }

    /// A new one of today, like one that is in the book.
    public init(
        copying transaction: BookTransaction, repeats: RepeatModel? = nil, tools: any ToolCaller, overview: OverviewModel, cache: SecureCache,
        clock: any Clock, ids: any IDGenerator, when: WhenText, onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        original = nil
        (self.repeats, plan) = (repeats, nil)
        key = ids.guid()
        (self.tools, self.overview, self.cache, self.when, self.onSaved) = (tools, overview, cache, when, onSaved)
        self.ids = ids
        var fields = Self.fields(of: transaction, overview, ids)
        fields.date = when.dayOf(clock.now())
        fields.number = ""
        fields.moneySplit = nil
        for index in fields.lines.indices { fields.lines[index].split = nil }
        self.fields = fields
        start = fields
        let units = Self.units(of: transaction, fields.money)
        (wasIn, paid) = (units.own, units.paid)
    }

    /// One that is in the book.
    public init(
        changing transaction: BookTransaction, tools: any ToolCaller, overview: OverviewModel, cache: SecureCache,
        ids: any IDGenerator, when: WhenText, onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        original = transaction
        (repeats, plan) = (nil, nil)
        key = transaction.guid
        (self.tools, self.overview, self.cache, self.when, self.onSaved) = (tools, overview, cache, when, onSaved)
        self.ids = ids
        let fields = Self.fields(of: transaction, overview, ids)
        self.fields = fields
        start = fields
        let units = Self.units(of: transaction, fields.money)
        (wasIn, paid) = (units.own, units.paid)
    }

    /// A plan that is in the book.
    public init(
        planned plan: Plan, tools: any ToolCaller, overview: OverviewModel, cache: SecureCache, ids: any IDGenerator, when: WhenText,
        onSaved: @escaping @MainActor () async -> Void = {}
    ) {
        let transaction = BookTransaction(
            guid: plan.id, date: plan.start, description: plan.description, num: plan.number, notes: plan.notes, voided: false,
            splits: plan.sides.map { .init(splitId: ids.guid(), accountGuid: $0.accountId, accountPath: "", memo: $0.memo, amount: $0.amount, reconcileState: .new) })
        original = transaction
        self.plan = plan
        repeats = RepeatModel(plan, when: when)
        key = plan.id
        (self.tools, self.overview, self.cache, self.when, self.onSaved) = (tools, overview, cache, when, onSaved)
        self.ids = ids
        let fields = plan.sides.contains(where: \.isFormula) ? Self.fields(of: plan, overview, ids) : Self.fields(of: transaction, overview, ids)
        self.fields = fields
        start = fields
        wasIn = plan.currency ?? overview.overview?.book.currency
    }

    /// The same for one with formulas, which has no amounts to go by.
    private static func fields(of plan: Plan, _ overview: OverviewModel, _ ids: any IDGenerator) -> Fields {
        func isEmpty(_ text: String?) -> Bool { text?.allSatisfy(\.isWhitespace) ?? true }
        func rank(_ side: Plan.Side) -> Int {
            if !isEmpty(side.debit), !isEmpty(side.credit) { return 3 }
            switch overview.account(side.accountId)?.type {
            case "BANK", "CASH", "CREDIT": return 0
            case "EXPENSE", "INCOME": return 2
            default: return 1
            }
        }
        var fields = Fields(what: plan.description, date: plan.start, number: plan.number, notes: plan.notes, lines: [])
        fields.usesFormulas = true
        guard let place = plan.sides.indices.min(by: { (rank(plan.sides[$0]), $0) < (rank(plan.sides[$1]), $1) }) else { return fields }
        let money = plan.sides[place], isIn = isEmpty(money.credit)
        var others = plan.sides
        others.remove(at: place)
        let hasCategory = others.contains { ["EXPENSE", "INCOME"].contains(overview.account($0.accountId)?.type) }
        fields.kind = isIn ? .income : hasCategory ? .expense : .transfer
        fields.amount = (isIn ? money.debit : money.credit) ?? ""
        (fields.money, fields.moneyMemo) = (money.accountId, money.memo)
        fields.lines = others.map { side in
            let (own, other) = isIn ? (side.credit, side.debit) : (side.debit, side.credit)
            let text = isEmpty(other) ? own ?? "" : isEmpty(own) ? "-(\(other ?? ""))" : "\(own ?? "") - (\(other ?? ""))"
            return Line(id: ids.guid(), split: nil, account: side.accountId, amount: text, memo: side.memo)
        }
        return fields
    }

    /// Picks the side that money came from or went to. The others are its lines.
    private static func fields(
        of transaction: BookTransaction, _ overview: OverviewModel, _ ids: any IDGenerator
    ) -> Fields {
        var fields = Fields(
            what: transaction.description, date: transaction.date, number: transaction.num, notes: transaction.notes,
            lines: [])
        func account(_ split: BookTransaction.Split) -> Overview.Account? { overview.account(split.accountGuid) }
        func isLoose(_ split: BookTransaction.Split) -> Bool { LocalBook.isUnplaced(account(split)?.name ?? "") }
        func isCategory(_ split: BookTransaction.Split) -> Bool {
            // What lies in "Imbalance" is waiting for a category.
            ["EXPENSE", "INCOME"].contains(account(split)?.type) || isLoose(split)
        }
        func rank(_ split: BookTransaction.Split) -> Int {
            if isCategory(split) { return 2 }
            return ["BANK", "CASH", "CREDIT"].contains(account(split)?.type) ? 0 : 1
        }
        // Two accounts in euros are simply in euros, whatever the transaction is in.
        let isAllOther = Self.units(of: transaction, nil).isAllOther
        func amount(_ split: BookTransaction.Split) -> Amount { isAllOther ? split.quantity ?? split.amount : split.amount }
        func size(_ split: BookTransaction.Split) -> Int64 { Mils.of(amount(split))?.magnitudeOrMax ?? 0 }
        let used = transaction.splits.filter { size($0) != 0 }
        guard let first = used.min(by: { (rank($0), -size($0)) < (rank($1), -size($1)) }) else { return fields }
        var money = first
        let others = used.filter { $0.splitId != first.splitId }
        let isOut = AmountText.direction(first.amount) == .negative
        if isOut {
            fields.kind = others.contains(where: isCategory) ? .expense : .transfer
        } else if used.count == 2, let from = others.first, account(from)?.type != "INCOME", !isLoose(from) {
            // Between two accounts, or money back from a shop.
            (fields.kind, money) = (.transfer, from)
        } else {
            fields.kind = .income
        }
        if used.count == 2, isOut, let to = others.first, account(to)?.type == "INCOME" { fields.kind = .transfer }
        func plain(_ split: BookTransaction.Split) -> String {
            // The other way round for income, so that a sale is a positive line.
            guard let value = Mils.of(amount(split)) else { return AmountText.typed(split.amount.rawValue) }
            return Mils.typed(fields.kind == .income ? -value : value, in: transaction.currency ?? "")
        }
        fields.amount = Mils.typed(size(money), in: transaction.currency ?? "")
        (fields.money, fields.moneySplit, fields.moneyMemo) = (money.accountGuid, money.splitId, money.memo)
        fields.lines = transaction.splits.filter { $0.splitId != money.splitId }.map { split in
            Line(id: split.splitId, split: split.splitId, account: split.accountGuid, amount: plain(split), memo: split.memo)
        }
        for split in transaction.splits where overview.account(split.accountGuid)?.isShares == true {
            guard let quantity = split.quantity else { continue }
            var text = quantity.rawValue.filter { $0 != "-" }
            while text.contains("."), text.last == "0" || text.last == "." { text.removeLast() }
            fields.counts[split.splitId] = AmountText.typed(text)
        }
        return fields
    }

    /// What its amounts are in here, and how much each account in another currency got for one of that.
    private static func units(of transaction: BookTransaction, _ money: Guid?) -> (own: String?, paid: [String: Money], isAllOther: Bool) {
        let units = Set(transaction.splits.map(\.unit))
        if units.count == 1, let only = units.first, let only { return (only, [:], true) }
        var sums: [String: (quantity: Int64, value: Int64)] = [:]
        let byMoney = transaction.splits.first { $0.accountGuid == money }?.unit
        for split in transaction.splits where split.unit != byMoney || split.accountGuid == money {
            guard let unit = split.unit, let quantity = split.quantity.flatMap(Mils.of), let value = Mils.of(split.amount) else { continue }
            let before = sums[unit] ?? (0, 0)
            sums[unit] = (before.quantity &+ quantity, before.value &+ value)
        }
        return (transaction.currency, sums.compactMapValues { sum in
            sum.quantity.signum() * sum.value.signum() > 0 ? try? Money(num: Int64(clamping: sum.quantity.magnitude), denom: Int64(clamping: sum.value.magnitude)) : nil
        }, false)
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    // MARK: The form

    public var isNew: Bool { original == nil }
    public var hasChanges: Bool { fields != start || repeats?.hasChanges == true }
    /// Shares keep their accounts and amounts.
    public var canChangeSides: Bool {
        guard let original else { return true }
        if let plan, !plan.canEnter { return false }
        guard let currency = overview.overview?.book.currency, !fields.lines.isEmpty else { return false }
        let units = original.splits.map { overview.account($0.accountGuid) }
        guard units.allSatisfy({ $0 != nil }) else { return false }
        // Shares go the same way as their money. Where they do not, or where there is no money, this form has no words for it.
        guard repeats != nil || original.splits.allSatisfy({ split in
            guard overview.account(split.accountGuid)?.isShares == true else { return true }
            return AmountText.direction(split.amount) != .zero && AmountText.direction(split.quantity ?? split.amount) == AmountText.direction(split.amount)
        }) else { return false }
        return wasIn == nil || currency == wasIn || units.contains { $0?.currency == wasIn && $0?.isShares != true }
    }

    public var isSplit: Bool { fields.lines.count > 1 }

    /// The amounts are formulas, and are worked out each time.
    public var usesFormulas: Bool {
        get { fields.usesFormulas }
        set { if repeats != nil { fields.usesFormulas = newValue } }
    }

    /// A loan is paid so often that a year has a whole number of payments.
    public var newLoan: LoanModel? { repeats?.timesPerYear.map(LoanModel.init) }

    /// The payment, with a line for what pays back and one for the interest.
    public func take(_ loan: LoanModel) {
        guard let formulas = loan.formulas else { return }
        while fields.lines.count < 2 { fields.lines.append(Line(id: ids.guid())) }
        fields.usesFormulas = true
        fields.amount = formulas.whole
        fields.lines = Array(fields.lines.prefix(2))
        (fields.lines[0].amount, fields.lines[1].amount) = (formulas.back, formulas.interest)
        if fields.kind == .income { kind = .expense }
        // The category for the interest is one for spending. What pays back goes to the debt.
        if let first = fields.lines[0].account, overview.account(first)?.type == "EXPENSE", fields.lines[1].account == nil {
            (fields.lines[0].account, fields.lines[1].account) = (nil, first)
        }
        repeats?.ending = .afterTimes
        repeats?.times = loan.count ?? 1
    }

    /// A line that makes a debt smaller.
    public func paysBack(_ line: Guid) -> Bool { usesFormulas && self[amount: line].hasPrefix("ppmt") }

    public var kind: Kind {
        get { fields.kind }
        set {
            guard newValue != fields.kind else { return }
            fields.kind = newValue
            // A category for spending is not one for earning.
            for index in fields.lines.indices { fields.lines[index].account = nil }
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

    public var number: String {
        get { fields.number }
        set { fields.number = newValue }
    }

    public var notes: String {
        get { fields.notes }
        set { fields.notes = newValue }
    }

    public var pickedDate: Date {
        get { when.date(of: fields.date) ?? .distantPast }
        set { fields.date = when.dayOf(newValue) }
    }

    public var date: Day { fields.date }
    private var home: String { overview.overview?.book.currency ?? "USD" }

    /// A plan for shares is about money: how many that buys turns out on the day. In an entry they are counted beside it.
    private func unit(of account: Guid?) -> String? {
        guard let found = account.flatMap(overview.account) else { return nil }
        guard found.isShares == true else { return found.currency }
        return repeats != nil ? home : nil
    }

    // MARK: Other currencies

    /// What the amount is in: the currency of the account that pays or is paid, or what the transaction was in already.
    public var currency: String {
        if let wasIn, ([fields.money] + fields.lines.map(\.account)).contains(where: { unit(of: $0) == wasIn }) { return wasIn }
        return unit(of: fields.money) ?? home
    }

    /// The other currencies in it. Each needs an amount of its own, except in a plan, where the price of each day says it.
    public var others: [String] { repeats == nil ? foreign : [] }

    /// A plan that needs a price each time.
    public var isTurnedEachTime: Bool { repeats != nil && !foreign.isEmpty }

    private var foreign: [String] {
        var found: [String] = []
        for account in [fields.money] + fields.lines.map(\.account) {
            if let unit = unit(of: account), unit != currency, !found.contains(unit) { found.append(unit) }
        }
        return found
    }

    // MARK: Shares

    /// A side that is kept in shares, and not in money.
    public struct ShareSide: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let name: String
    }

    /// They are bought and sold on a page of their own. Here they can be put right.
    public var shareSides: [ShareSide] {
        guard repeats == nil, !isNew else { return [] }
        return ([(fields.moneySplit ?? key, fields.money)] + fields.lines.map { ($0.id, $0.account) }).compactMap { id, account in
            guard let account = account.flatMap(overview.account), account.isShares == true else { return nil }
            return ShareSide(id: id, name: account.name)
        }
    }

    public subscript(count side: Guid) -> String {
        get { fields.counts[side] ?? "" }
        set { fields.counts[side] = newValue }
    }

    private func count(_ side: Guid) -> Money? {
        guard let typed = fields.counts[side], let value = try? Money.parseExact(typed.trimmingCharacters(in: .whitespaces).replacing(NumberHabits.current.decimal, with: ".")), value.num > 0 else { return nil }
        return value
    }

    public var amountTitle: String { currency == home && foreign.isEmpty ? say("Amount") : say("Amount in \(currency)") }

    /// What was typed for another currency. Empty takes what the rate makes of it.
    public subscript(total code: String) -> String {
        get { fields.totals[code] ?? "" }
        set { fields.totals[code] = newValue.isEmpty ? nil : newValue }
    }

    /// The amount at the rate that is known, to stand in the empty field.
    public func suggestion(for code: String) -> String {
        suggested(code).map { Mils.typed($0, in: code) } ?? AmountText.zero(in: code)
    }

    /// "1 EUR is 1.10 USD."
    public func rateText(for code: String) -> String? {
        guard let there = total(in: code), let here = reference(code), here != 0 else { return nil }
        let isOwn = code == home, (top, bottom) = isOwn ? (there, here) : (here, there)
        let scaled = (Int128(top.magnitude) * 2_000_000 / Int128(bottom.magnitude) + 1) / 2
        guard scaled > 0, let amount = Int64(exactly: scaled), var digits = try? Money(num: amount, denom: 1_000_000).formatted(fraction: 1_000_000) else { return nil }
        while digits.hasSuffix("0"), digits.split(separator: ".").last.map({ $0.count > 2 }) == true { digits.removeLast() }
        let one = isOwn ? currency : code, worth = AmountText.typed(digits) + " " + (isOwn ? code : currency)
        return say("1 \(one) is \(worth).")
    }

    /// Changes when another rate has to be looked up.
    public var rateKey: String { others.map(key(for:)).joined(separator: " ") }

    private func key(for code: String) -> String { "\(currency)>\(code)@\(fields.date.rawValue)" }

    public func loadRates() async {
        for code in others {
            let key = key(for: code)
            guard rates[key] == nil, let found = try? await tools.call(GetRate(from: currency, to: code, day: fields.date)),
                  let num = found.num, let denom = found.denom, let rate = try? Money(num: num, denom: denom) else { continue }
            rates[key] = rate
        }
    }

    /// What the total in another currency stands for.
    private func reference(_ code: String) -> Int64? {
        guard let parts = lineParts, let total = Mils.read(fields.amount, in: currency) else { return nil }
        if unit(of: fields.money) == code { return total }
        return zip(fields.lines, parts).reduce(0) { sum, one in unit(of: one.0.account) == code ? sum &+ one.1 : sum }
    }

    private func suggested(_ code: String) -> Int64? {
        // One that is in the book keeps its rate. A copy of it is made at a new one.
        guard let part = reference(code), let rate = isNew ? rates[key(for: code)] ?? paid[code] : paid[code] ?? rates[key(for: code)] else { return nil }
        return Self.share(part, rate.num, rate.denom, code)
    }

    private func total(in code: String) -> Int64? {
        guard let typed = fields.totals[code], !typed.allSatisfy(\.isWhitespace) else { return suggested(code) }
        return Mils.read(typed, in: code).flatMap { $0 % Mils.coin(of: code) == 0 ? $0 : nil }
    }

    /// So much of a part as the whole is of another, to the smallest coin.
    private static func share(_ part: Int64, _ whole: Int64, _ other: Int64, _ code: String) -> Int64? {
        guard other != 0 else { return nil }
        let coin = Int128(Mils.coin(of: code)), bottom = Int128(other.magnitude) * coin
        let half = Int128(part.magnitude) * Int128(whole.magnitude) * 2 + bottom, count = half / (bottom * 2) * coin
        let isMinus = (part < 0) != ((whole < 0) != (other < 0))
        return Int64(exactly: isMinus ? -count : count)
    }

    /// What each account gets in its own currency, money first and then the lines. Nil while something is missing.
    private func quantities(_ parts: [Int64]) -> [Int64?]? {
        let units = ([fields.money] + fields.lines.map(\.account)).map(unit(of:))
        var found: [Int64?] = Array(repeating: nil, count: units.count)
        for code in others {
            guard let whole = total(in: code), let part = reference(code), whole.signum() == part.signum(), whole != 0 else { return nil }
            let places = units.indices.filter { $0 > 0 && units[$0] == code }
            var left = whole
            for place in places {
                guard let share = Self.share(parts[place - 1], whole, part, code) else { return nil }
                found[place] = share
                left -= share
            }
            if units[0] == code { found[0] = whole } else if let last = places.last { found[last] = (found[last] ?? 0) + left }
            // Every side has to be something, and on the side that it is on.
            guard places.allSatisfy({ found[$0]?.signum() == parts[$0 - 1].signum() }) else { return nil }
        }
        return found
    }

    public func title(of side: Side) -> String {
        switch (side, fields.kind) {
        case (.money, .expense): say("Paid from")
        case (.money, .income): say("Paid into")
        case (.money, .transfer): say("From", about: "account")
        case (_, .transfer): say("To", about: "account")
        case (_, _): say("Category")
        }
    }

    /// The lines of a split, from top to bottom.
    public var lines: [Guid] { fields.lines.map(\.id) }

    private func index(of side: Side) -> Int? {
        switch side {
        case .money: nil
        case .other: fields.lines.indices.first
        case .line(let id): fields.lines.firstIndex { $0.id == id }
        }
    }

    public func account(on side: Side) -> Guid? {
        if side == .money { return fields.money }
        return index(of: side).flatMap { fields.lines[$0].account }
    }

    public func accountName(on side: Side) -> String? { account(on: side).flatMap(overview.account)?.name }

    public func choose(_ account: Guid, for side: Side) {
        if side == .money { return fields.money = account }
        guard let index = index(of: side) else { return }
        fields.lines[index].account = account
        if index == 0 { guess = nil }
    }

    public subscript(memo side: Side) -> String {
        get { side == .money ? fields.moneyMemo : index(of: side).map { fields.lines[$0].memo } ?? "" }
        set {
            if side == .money { return fields.moneyMemo = newValue }
            if let index = index(of: side) { fields.lines[index].memo = newValue }
        }
    }

    /// What was typed for one line. One that is empty takes what is left.
    public subscript(amount line: Guid) -> String {
        get { index(of: .line(line)).map { fields.lines[$0].amount } ?? "" }
        set { if let index = index(of: .line(line)) { fields.lines[index].amount = newValue } }
    }

    /// Another line, for the part that is not placed yet.
    public func addLine() {
        // Empty, so that the first number typed is not put beside an old one.
        if fields.lines.count == 1 { fields.lines[0].amount = "" }
        fields.lines.append(Line(id: ids.guid()))
    }

    public func removeLine(_ id: Guid) {
        guard isSplit else { return }
        fields.lines.removeAll { $0.id == id }
    }

    /// What an empty line gets: "12.00".
    public var rest: String {
        if usesFormulas { return say("The rest") }
        guard let total = Mils.read(fields.amount, in: currency) else { return Mils.typed(0, in: currency) }
        let typed = fields.lines.compactMap { Mils.read($0.amount, in: currency) }
        return Mils.typed(typed.reduce(total) { $0.subtractingReportingOverflow($1).partialValue }, in: currency)
    }

    /// Nil when the lines come to the amount.
    public var difference: String? {
        guard isSplit, !usesFormulas, let total = Mils.read(fields.amount, in: currency), lineParts == nil,
              fields.lines.allSatisfy({ Mils.read($0.amount, in: currency) != nil }) else { return nil }
        let left = fields.lines.compactMap { Mils.read($0.amount, in: currency) }.reduce(total, -)
        guard left != 0, let amount = Amount(Mils.text(abs(left))) else { return nil }
        let text = AmountText.text(amount, currency: currency)
        return left > 0 ? say("\(text) is not placed yet.") : say("The parts come to \(text) too much.")
    }

    public func choices(for side: Side, search: String = "") -> CategoryList {
        guard let book = overview.overview else { return CategoryList(nothing: ()) }
        let shares = repeats != nil || !isNew
        return switch (side, fields.kind) {
        case (.money, .expense): .paying(book, search: search, anyCurrency: true)
        case (.money, .income): .receiving(book, search: search, anyCurrency: true)
        case (.money, .transfer): .everything(book, except: isSplit ? nil : account(on: .other), search: search, anyCurrency: true, shares: shares)
        case (_, .transfer): .everything(book, except: fields.money, search: search, anyCurrency: true, shares: shares)
        // A pay slip has taxes among its income, and a loan payment has a debt.
        case (_, _) where isSplit: .everything(book, except: fields.money, search: search, anyCurrency: true, shares: shares)
        case (_, .expense): .spending(book, search: search, anyCurrency: true)
        case (_, .income): .earning(book, search: search, anyCurrency: true)
        }
    }

    /// Said before saving, not after.
    public var warning: String? {
        guard let original, let sides, original.splits.contains(where: { split in
            guard split.reconcileState == .reconciled else { return false }
            guard let side = sides.first(where: { $0.splitId == split.splitId }) else { return true }
            return side.accountId != split.accountGuid || Mils.of(side.quantity ?? side.amount) != Mils.of(split.quantity ?? split.amount)
        }) else { return nil }
        return say("This side was reconciled with a statement. Saving takes that mark away.")
    }

    public var canSave: Bool {
        guard !isSaving, !isSaved, isNew || hasChanges else { return false }
        guard !tidyWhat.isEmpty || original?.description.isEmpty == true else { return false }
        return !canChangeSides || (usesFormulas ? formulaSides != nil : sides != nil)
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
            if let repeats {
                _ = try await tools.call(SavePlan(plan: planned(repeats), isNew: isNew))
            } else if isNew {
                guard let sides else { return }
                _ = try await tools.call(CreateEntry(
                    id: key, date: fields.date, description: tidyWhat, number: fields.number, notes: fields.notes,
                    currency: currency == home ? nil : currency, sides: sides))
                await remember()
            } else {
                _ = try await tools.call(ChangeEntry(
                    transactionId: key, date: fields.date, description: tidyWhat,
                    number: fields.number == start.number ? nil : fields.number,
                    notes: fields.notes == start.notes ? nil : fields.notes, currency: canChangeSides && movesMoney ? currency : nil,
                    sides: canChangeSides && movesMoney ? sides : nil))
            }
            isSaved = true
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else {
                say("That was not saved. Please try again.")
            }
            return
        }
        await onSaved()
    }

    private func planned(_ repeats: RepeatModel) -> Plan {
        // Formulas that nobody touched stay as they are.
        let sides: [Plan.Side] = if !canChangeSides || plan?.isPlain == false && !movesMoney {
            []
        } else {
            usesFormulas ? formulaSides ?? [] : (sides ?? []).map { Plan.Side(accountId: $0.accountId, amount: $0.amount, memo: $0.memo) }
        }
        let name = repeats.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Plan(
            id: key, name: name.isEmpty ? tidyWhat : name, description: tidyWhat, number: fields.number, notes: fields.notes, isOn: repeats.isOn,
            entersItself: repeats.entersItself, daysAhead: repeats.daysAhead, remindDays: repeats.remindDays, start: fields.date, next: nil,
            end: repeats.end(from: fields.date), rules: repeats.rules(from: fields.date), sides: sides, isPlain: plan?.isPlain ?? true, currency: currency == home ? nil : currency)
    }

    private var tidyWhat: String { fields.what.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Something besides the day and the words is different.
    private var movesMoney: Bool {
        (fields.kind, fields.amount, fields.money, fields.moneyMemo) != (start.kind, start.amount, start.money, start.moneyMemo)
            || fields.lines != start.lines || fields.totals != start.totals || fields.counts != start.counts || fields.usesFormulas != start.usesFormulas
    }

    /// The part of each line, or nil while they do not come to the amount.
    private var lineParts: [Int64]? {
        guard let total = Mils.read(fields.amount, in: currency), total > 0 else { return nil }
        guard isSplit else { return [total] }
        var parts: [Int64] = []
        let isEmpty = fields.lines.map { $0.amount.allSatisfy(\.isWhitespace) }
        guard isEmpty.count(where: { $0 }) <= 1 else { return nil }
        for (line, isEmpty) in zip(fields.lines, isEmpty) {
            guard let part = Mils.read(isEmpty ? rest : line.amount, in: currency), part != 0 || line.split != nil && !isEmpty
            else { return nil }
            parts.append(part)
        }
        var sum: Int64 = 0
        for part in parts {
            let (next, overflow) = sum.addingReportingOverflow(part)
            guard !overflow else { return nil }
            sum = next
        }
        return sum == total ? parts : nil
    }

    /// Both sides as the book wants them, or nil while something is missing.
    private var sides: [EntrySide]? {
        guard let money = fields.money, let parts = lineParts, let total = Mils.read(fields.amount, in: currency) else { return nil }
        guard fields.lines.contains(where: { $0.account != money }) else { return nil }
        let sign: Int64 = fields.kind == .income ? 1 : -1
        guard let whole = Amount(Mils.text(total * sign)), let quantities = quantities(parts) else { return nil }
        let shares = Dictionary(uniqueKeysWithValues: shareSides.map { ($0.id, count($0.id)) })
        guard shares.values.allSatisfy({ $0 != nil }) else { return nil }
        // Amounts that nobody touched stay what they are, whatever each of them was changed at.
        let isSame = (fields.kind, fields.amount, fields.money, fields.totals) == (start.kind, start.amount, start.money, start.totals)
            && fields.lines.map(\.account) == start.lines.map(\.account) && fields.lines.map(\.amount) == start.lines.map(\.amount)
        func quantity(_ place: Int, _ id: Guid, _ split: Guid?, _ sign: Int64) -> Amount? {
            if let count = shares[id] ?? nil { return Amount((sign < 0 ? "-" : "") + LocalBook.countText(count)) }
            if isSame, let split, let old = original?.splits.first(where: { $0.splitId == split }), let quantity = old.quantity, old.unit != currency { return quantity }
            return quantities[place].flatMap { Amount(Mils.text($0 * (place == 0 ? sign : fields.kind == .income ? -1 : 1))) }
        }
        var lines: [EntrySide] = []
        for (place, (line, part)) in zip(fields.lines, parts).enumerated() {
            guard let account = line.account, let amount = Amount(Mils.text(part * -sign)) else { return nil }
            lines.append(.init(splitId: line.split, accountId: account, amount: amount, quantity: quantity(place + 1, line.id, line.split, part < 0 ? sign : -sign), memo: line.memo))
        }
        return lines + [.init(splitId: fields.moneySplit, accountId: money, amount: whole, quantity: quantity(0, fields.moneySplit ?? key, fields.moneySplit, sign), memo: fields.moneyMemo)]
    }

    /// The same with formulas. Whether they come to the same is only known each time.
    private var formulaSides: [Plan.Side]? {
        func text(_ typed: String) -> String { typed.trimmingCharacters(in: .whitespaces) }
        let whole = text(fields.amount), isEmpty = fields.lines.map { text($0.amount).isEmpty }
        guard let money = fields.money, LocalBook.isFormula(whole), let zero = Amount("0"), isEmpty.count(where: { $0 }) <= 1 || !isSplit,
              fields.lines.contains(where: { $0.account != money }) else { return nil }
        let typed = zip(fields.lines, isEmpty).filter { !$0.1 }.map { text($0.0.amount) }
        guard !isSplit || typed.allSatisfy(LocalBook.isFormula) else { return nil }
        let rest = !isSplit ? whole : ([whole] + typed.map { "(\($0))" }).joined(separator: " - ")
        let isIn = fields.kind == .income
        func side(_ account: Guid, _ formula: String, _ memo: String, isDebit: Bool) -> Plan.Side {
            .init(accountId: account, amount: zero, memo: memo, debit: isDebit ? formula : "", credit: isDebit ? "" : formula)
        }
        var sides: [Plan.Side] = []
        for (line, isEmpty) in zip(fields.lines, isEmpty) {
            guard let account = line.account else { return nil }
            sides.append(side(account, isEmpty || !isSplit ? rest : text(line.amount), line.memo, isDebit: !isIn))
        }
        return sides + [side(money, whole, fields.moneyMemo, isDebit: isIn)]
    }

    private func suggest() {
        guard isNew, fields.kind == .expense, !isSplit, fields.lines[0].account == nil || fields.lines[0].account == guess
        else { return }
        let usual = habits.categories[tidyWhat.lowercased()].flatMap(overview.account)?.id
        (fields.lines[0].account, guess) = (usual, usual)
    }

    private func remember() async {
        guard fields.kind == .expense, let book = overview.overview?.book.id else { return }
        habits.paidFrom = fields.money
        if !isSplit { habits.categories[tidyWhat.lowercased()] = fields.lines[0].account }
        await cache.keep(habits, as: .receiptHabits(book: book))
    }
}

private extension Int64 {
    var magnitudeOrMax: Int64 { self == .min ? .max : abs(self) }
}
