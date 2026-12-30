// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// The form for shares: bought, sold, a dividend or a split.
@MainActor
@Observable
public final class TradeModel: Identifiable {
    public typealias Kind = RecordTrade.Kind

    public enum Side: Hashable, Identifiable, Sendable {
        case money, fee, income

        public var id: Self { self }
    }

    public static func title(of kind: Kind) -> String {
        switch kind {
        case .buy: say("Buy")
        case .sell: say("Sell")
        case .dividend: say("Dividend")
        case .split: say("Split", about: "shares")
        case .capital: say("Return of capital")
        case .distribution: say("Distribution without money")
        }
    }

    public let account: Overview.Account
    public var kind = Kind.buy
    /// As typed.
    public var count = ""
    public var amount = ""
    public var fee = ""
    /// Empty takes what the oldest shares had cost.
    public var profit = ""
    public var what = ""
    public var pickedDate: Date
    public private(set) var money: Guid?
    /// Nil when the fee is a part of the cost.
    public private(set) var feeAccount: Guid?
    public private(set) var income: Guid?
    public private(set) var known: GetHolding.Reply?
    public private(set) var problem: String?
    public private(set) var isSaving = false
    public private(set) var isSaved = false

    private let key: Guid
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let when: WhenText
    private let onSaved: @MainActor () async -> Void

    public init(
        of account: Overview.Account, tools: any ToolCaller, overview: OverviewModel, clock: any Clock, ids: any IDGenerator, when: WhenText,
        onSaved: @escaping @MainActor () async -> Void
    ) {
        (self.account, self.tools, self.overview, self.when, self.onSaved) = (account, tools, overview, when, onSaved)
        (key, pickedDate) = (ids.guid(), clock.now())
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    public var hasChanges: Bool { ![count, amount, fee, profit, what].allSatisfy(\.isEmpty) }
    public var code: String { known?.security.code ?? account.currency }
    public var held: String { AmountText.typed(known?.held ?? "0") }
    /// More were sold than there were.
    public var isShort: Bool { known?.held.hasPrefix("-") == true }
    public var hasNone: Bool { known?.held == "0" }
    /// Shares come or go.
    public var trades: Bool { kind == .buy || kind == .sell }
    /// This one ends with a profit or a loss.
    public var ends: Bool { kind == .buy ? isShort : kind == .sell && !isShort && !hasNone }
    public var currency: String { money.flatMap(overview.account)?.currency ?? overview.overview?.book.currency ?? "USD" }
    private var day: Day { when.dayOf(pickedDate) }

    public var countTitle: String { kind == .split ? say("Shares after it") : say("Shares") }

    /// "Buy 10 ACME", unless the person says something else.
    public var usualWords: String {
        let count = count.trimmingCharacters(in: .whitespaces)
        return switch kind {
        case .buy: count.isEmpty ? say("Bought \(code)") : say("Bought \(count) \(code)")
        case .sell: count.isEmpty ? say("Sold \(code)") : say("Sold \(count) \(code)")
        case .dividend: say("Dividend of \(code)")
        case .split: say("Split of \(code)")
        case .capital: say("Return of capital of \(code)")
        case .distribution: say("Distribution of \(code)")
        }
    }

    // MARK: What it comes to

    private var number: String? {
        let text = AmountText.plain(count.trimmingCharacters(in: .whitespaces))
        guard let value = try? Money.parseExact(text), value.num > 0 else { return nil }
        return text
    }

    /// Changes when the book has to be asked again.
    public var question: String { "\(kind) \(day.rawValue) \(number ?? "") \(currency)" }

    public func ask() async {
        guard let found = try? await tools.call(GetHolding(account.id, day: day, count: trades ? number : nil, currency: currency)) else { return }
        known = found
        // A category for profits is one in the same currency.
        if money == nil { money = found.money }
        if income == nil, let usual = found.income, overview.account(usual)?.currency == currency { income = usual }
    }

    /// Proceeds without what the shares had cost, and without a fee that is not counted on its own. Of shares that were owed, what they had
    /// brought without what they cost now.
    private var usualProfit: Int64? {
        guard ends, let whole = Mils.read(amount, in: currency), let cost = known?.cost.flatMap(Mils.of) else { return nil }
        return (isShort ? cost - whole : whole - cost) - (feeAccount == nil ? Mils.read(fee, in: currency) ?? 0 : 0)
    }

    public var profitSuggestion: String {
        Mils.typed(usualProfit ?? 0, in: currency)
    }

    /// "One share: $131.06."
    public var priceText: String? {
        guard trades, let whole = Mils.read(amount, in: currency), whole > 0, let number, let count = try? Money.parseExact(number) else { return nil }
        let scaled = (Int128(whole) * Int128(count.denom) * 20 / Int128(count.num) + 1) / 2
        guard let value = Int64(exactly: scaled), var text = try? Money(num: value, denom: 10_000).formatted(fraction: 10_000) else { return nil }
        while text.hasSuffix("0"), text.split(separator: ".").last.map({ $0.count > 2 }) == true { text.removeLast() }
        return say("One share: \(AmountText.typed(text)) \(currency)")
    }

    // MARK: Accounts

    public func title(of side: Side) -> String {
        switch side {
        // Who owes shares pays the dividends.
        case .money: kind == .buy || !trades && isShort ? say("Paid from") : say("Paid into")
        case .fee: say("Fee counts as")
        case .income: kind == .dividend ? say("Dividend counts as") : kind == .distribution ? say("Distribution counts as") : say("Profit counts as")
        }
    }

    public func name(on side: Side) -> String {
        switch side {
        case .money: money.flatMap(overview.account)?.name ?? say("Choose")
        case .fee: feeAccount.flatMap(overview.account)?.name ?? (kind == .buy ? say("Part of the cost") : say("Less profit"))
        case .income: income.flatMap(overview.account)?.name ?? say("Choose")
        }
    }

    public func choices(for side: Side, search: String) -> CategoryList {
        guard let book = overview.overview else { return CategoryList(nothing: ()) }
        let list: CategoryList = switch side {
        // What was called a dividend at first may turn out to be capital.
        case .money: kind == .capital ? .everything(book, except: account.id, search: search, anyCurrency: true) : .receiving(book, search: search, anyCurrency: true)
        case .fee: .spending(book, search: search, anyCurrency: true)
        case .income: isShort && !trades ? .everything(book, except: account.id, search: search, anyCurrency: true) : .earning(book, search: search, anyCurrency: true)
        }
        guard side != .money else { return list }
        // The rest is in the currency of the account that pays.
        return CategoryList(list.sections.compactMap { section in
            let rows = section.rows.filter { overview.account($0.id)?.currency == currency }
            return rows.isEmpty ? nil : .init(title: section.title, rows: rows)
        })
    }

    public func choose(_ account: Guid?, for side: Side) {
        switch side {
        case .money:
            money = account
            if feeAccount.flatMap(overview.account)?.currency != currency { feeAccount = nil }
            if income.flatMap(overview.account)?.currency != currency { income = nil }
        case .fee: feeAccount = account
        case .income: income = account
        }
    }

    // MARK: Saving

    public var canSave: Bool {
        guard !isSaving, !isSaved else { return false }
        if kind == .split { return number != nil }
        guard let whole = Mils.read(amount, in: currency), whole > 0, money != nil || kind == .distribution, fee.isEmpty || Mils.read(fee, in: currency) != nil else { return false }
        return switch kind {
        case .dividend, .distribution: income != nil
        case .capital, .split: true
        case .buy, .sell: number != nil && (!ends || profitNow == 0 || profitNow != nil && income != nil)
        }
    }

    /// Nil while nobody can say it.
    private var profitNow: Int64? { profit.allSatisfy(\.isWhitespace) ? usualProfit : Mils.read(profit, in: currency) }

    public func save() async {
        guard canSave else { return }
        (isSaving, problem) = (true, nil)
        defer { isSaving = false }
        let words = what.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await tools.call(RecordTrade(
                id: key, kind: kind, accountId: account.id, day: day, description: words.isEmpty ? usualWords : words, count: number ?? "",
                amount: kind == .split ? nil : Mils.read(amount, in: currency).flatMap(Mils.amount), moneyId: [.split, .distribution].contains(kind) ? nil : money,
                fee: trades ? Mils.read(fee, in: currency).flatMap(Mils.amount) : nil, feeAccountId: trades && !fee.isEmpty ? feeAccount : nil,
                profit: ends ? profitNow.flatMap(Mils.amount) : nil, incomeId: ends && profitNow != 0 || kind == .dividend || kind == .distribution ? income : nil))
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return
        }
        isSaved = true
        await onSaved()
    }
}
