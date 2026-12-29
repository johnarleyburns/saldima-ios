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
        guard let found = try? await tools.call(GetHolding(account.id, day: day, count: kind == .sell ? number : nil, currency: currency)) else { return }
        known = found
        // A category for profits is one in the same currency.
        if money == nil { money = found.money }
        if income == nil, let usual = found.income, overview.account(usual)?.currency == currency { income = usual }
    }

    private static func cents(_ text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespaces), isMinus = trimmed.hasPrefix("-") || trimmed.hasPrefix("\u{2212}")
        let digits = isMinus ? String(trimmed.dropFirst()) : trimmed
        if digits.isEmpty { return nil }
        if digits.contains("0"), digits.allSatisfy({ "0.,".contains($0) }) { return 0 }
        guard let amount = NewReceiptModel.amount(from: digits) else { return nil }
        return cents(amount).map { isMinus ? -$0 : $0 }
    }

    private static func cents(_ amount: Amount) -> Int64? {
        guard let money = try? Money.parseHalfUp(amount.rawValue, fraction: 100) else { return nil }
        let (cents, overflow) = money.num.multipliedReportingOverflow(by: 100 / money.denom)
        return overflow ? nil : cents
    }

    private static func amount(_ cents: Int64) -> Amount? { (try? Money(num: cents, denom: 100).formatted(fraction: 100)).flatMap(Amount.init) }

    /// Proceeds without what the shares had cost, and without a fee that is not counted on its own.
    private var usualProfit: Int64? {
        guard kind == .sell, let whole = Self.cents(amount), let cost = known?.cost.flatMap(Self.cents) else { return nil }
        return whole - cost - (feeAccount == nil ? Self.cents(fee) ?? 0 : 0)
    }

    public var profitSuggestion: String {
        usualProfit.flatMap { try? Money(num: $0, denom: 100).formatted(fraction: 100) }.map { AmountText.typed($0) } ?? AmountText.zero
    }

    /// "One share: $131.06."
    public var priceText: String? {
        guard kind == .buy || kind == .sell, let whole = Self.cents(amount), whole > 0, let number, let count = try? Money.parseExact(number) else { return nil }
        let scaled = (Int128(whole) * Int128(count.denom) * 200 / Int128(count.num) + 1) / 2
        guard let value = Int64(exactly: scaled), var text = try? Money(num: value, denom: 10_000).formatted(fraction: 10_000) else { return nil }
        while text.hasSuffix("0"), text.split(separator: ".").last.map({ $0.count > 2 }) == true { text.removeLast() }
        return say("One share: \(AmountText.typed(text)) \(currency)")
    }

    // MARK: Accounts

    public func title(of side: Side) -> String {
        switch side {
        case .money: kind == .buy ? say("Paid from") : say("Paid into")
        case .fee: say("Fee counts as")
        case .income: kind == .dividend ? say("Dividend counts as") : say("Profit counts as")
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
        case .money: .receiving(book, search: search, anyCurrency: true)
        case .fee: .spending(book, search: search, anyCurrency: true)
        case .income: .earning(book, search: search, anyCurrency: true)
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
        guard let whole = Self.cents(amount), whole > 0, money != nil, fee.isEmpty || Self.cents(fee) != nil else { return false }
        return switch kind {
        case .dividend: income != nil
        case .buy: number != nil
        default: number != nil && (profitNow == 0 || profitNow != nil && income != nil)
        }
    }

    /// Nil while nobody can say it.
    private var profitNow: Int64? { profit.allSatisfy(\.isWhitespace) ? usualProfit : Self.cents(profit) }

    public func save() async {
        guard canSave else { return }
        (isSaving, problem) = (true, nil)
        defer { isSaving = false }
        let words = what.trimmingCharacters(in: .whitespacesAndNewlines), trades = kind == .buy || kind == .sell
        do {
            _ = try await tools.call(RecordTrade(
                id: key, kind: kind, accountId: account.id, day: day, description: words.isEmpty ? usualWords : words, count: number ?? "",
                amount: kind == .split ? nil : Self.cents(amount).flatMap(Self.amount), moneyId: kind == .split ? nil : money,
                fee: trades ? Self.cents(fee).flatMap(Self.amount) : nil, feeAccountId: trades && !fee.isEmpty ? feeAccount : nil,
                profit: kind == .sell ? profitNow.flatMap(Self.amount) : nil, incomeId: kind == .sell && profitNow != 0 || kind == .dividend ? income : nil))
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return
        }
        isSaved = true
        await onSaved()
    }
}
