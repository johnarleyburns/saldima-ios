// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The form for a new account, or for one in the book.
@MainActor
@Observable
public final class AccountFormModel: Identifiable {
    /// In the order that they are offered.
    public static let kinds = ["BANK", "CASH", "CREDIT", "EXPENSE", "INCOME", "ASSET", "LIABILITY", "EQUITY", "RECEIVABLE", "PAYABLE", "STOCK", "MUTUAL"]

    public static func title(of kind: String) -> String {
        switch kind {
        case "BANK": say("Bank account")
        case "CASH": say("Cash")
        case "CREDIT": say("Credit card")
        case "EXPENSE": say("Expense")
        case "INCOME": say("Income")
        case "ASSET": say("Something you own")
        case "LIABILITY": say("Something you owe")
        case "EQUITY": say("Equity")
        case "RECEIVABLE": say("Accounts Receivable")
        case "PAYABLE": say("Accounts Payable")
        case "STOCK": say("Shares")
        case "MUTUAL": say("Fund")
        default: kind
        }
    }

    /// Nil for a new one.
    public let account: Guid?
    public var card: AccountCard
    /// What is in it already, as typed.
    public var opening = ""
    public var openedOn: Date
    /// The most and the least that should be in it, as typed.
    public var highest = "" { didSet { setLimits() } }
    public var lowest = "" { didSet { setLimits() } }
    public var limitsInside = false { didSet { setLimits() } }
    public private(set) var known: GetAccount.Reply?
    public private(set) var trouble: LoadTrouble?
    public private(set) var problem: String?
    public private(set) var isWorking = false
    public private(set) var isDone = false
    /// The one that was made.
    public private(set) var made: Guid?

    private var start: AccountCard
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let when: WhenText
    private let changed: @MainActor () async -> Void

    /// A new one, inside another if it was asked for there.
    public init(in parent: Overview.Account?, tools: any ToolCaller, overview: OverviewModel, clock: any Clock, when: WhenText, changed: @escaping @MainActor () async -> Void) {
        (account, self.tools, self.overview, self.when, self.changed, openedOn) = (nil, tools, overview, when, changed, clock.now())
        let type = parent.map { Self.kinds.contains($0.type) ? $0.type : "ASSET" } ?? "BANK"
        let card = AccountCard(type: type, parentId: parent?.id, unit: overview.overview?.book.currency ?? "USD")
        (self.card, start) = (card, card)
        if parent == nil {
            self.card.parentId = usualPlace
            start = self.card
        }
    }

    public init(changing old: Overview.Account, tools: any ToolCaller, overview: OverviewModel, clock: any Clock, when: WhenText, changed: @escaping @MainActor () async -> Void) {
        (account, self.tools, self.overview, self.when, self.changed, openedOn) = (old.id, tools, overview, when, changed, clock.now())
        let card = AccountCard(name: old.name, type: old.type, parentId: old.parentId, unit: old.currency)
        (self.card, start) = (card, card)
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    public var isNew: Bool { account == nil }
    public var isKnown: Bool { isNew || known != nil }
    public var isShares: Bool { card.type == "STOCK" || card.type == "MUTUAL" }
    public var security: SecurityCard {
        get { card.security ?? .init() }
        set { card.security = newValue }
    }
    private func setLimits() {
        let most = limit(highest), least = limit(lowest)
        card.limits = most == nil && least == nil ? nil : AccountLimits(highest: most, lowest: least, includesInside: limitsInside)
    }

    /// One below zero is an overdraft.
    private func limit(_ text: String) -> Amount? {
        let text = text.trimmingCharacters(in: .whitespaces), isBelow = text.hasPrefix("-") || text.hasPrefix("\u{2212}")
        return NewReceiptModel.amount(from: isBelow ? String(text.dropFirst()) : text, in: card.unit).flatMap { Amount((isBelow && $0.rawValue.contains { "123456789".contains($0) } ? "-" : "") + $0.rawValue) }
    }

    private var hasOddLimit: Bool { [highest, lowest].contains { !$0.allSatisfy(\.isWhitespace) && limit($0) == nil } }

    /// Not once there are some.
    public var canChangeSecurity: Bool { known?.isUsed != true }
    public var hasChanges: Bool { card != start || !opening.isEmpty }
    public var canSave: Bool {
        !isWorking && isKnown && (isNew || hasChanges) && !card.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (opening.isEmpty || amount != nil) && !hasOddLimit
            && (!isShares || !security.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    public func load() async {
        guard known == nil else { return }
        await read()
    }

    private func read() async {
        guard let account else { return }
        do {
            let reply = try await tools.call(GetAccount(account))
            known = reply
            let limits = reply.card.limits
            (highest, lowest, limitsInside) = (limits?.highest.map { AmountText.typed($0.rawValue) } ?? "", limits?.lowest.map { AmountText.typed($0.rawValue) } ?? "", limits?.includesInside ?? false)
            (card, start, trouble) = (reply.card, reply.card, nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    public var hasInside: Bool { (known?.children ?? 0) > 0 }

    /// For what can be done with all accounts inside it.
    public func inside() -> AccountsInsideModel? {
        guard let account, let known, known.children > 0 else { return nil }
        return AccountsInsideModel(account, card: known.card, count: known.children, tools: tools) { [weak self] in
            await self?.changed()
            // It may have changed itself.
            await self?.read()
        }
    }

    // MARK: What can be chosen

    public var kind: String {
        get { card.type }
        set {
            guard newValue != card.type else { return }
            card.type = newValue
            if !isShares { card.security = nil }
            // Another kind belongs somewhere else, mostly.
            if !fits(card.parentId) { card.parentId = usualPlace }
        }
    }

    /// Only what it can become with what is in it. GnuCash has the same rules.
    public var kinds: [String] {
        guard known?.isUsed == true else { return Self.kinds }
        return Self.kinds.filter { AccountType.can(start.type, become: $0) }
    }

    /// Not once it has something in it.
    public var canChangeUnit: Bool { known?.isUsed != true && !isShares }

    public var units: [String] {
        let all = Locale.commonISOCurrencyCodes
        let used = Set(overview.overview?.accounts.filter { $0.isShares != true }.map(\.currency) ?? [])
        // The ones in the book first.
        return (used.union([card.unit])).sorted() + all.filter { !used.contains($0) && $0 != card.unit }
    }

    public func name(ofUnit code: String) -> String {
        let name = when.locale.localizedString(forCurrencyCode: code) ?? ""
        return name.isEmpty || name == code ? code : "\(name) (\(code))"
    }

    public var parentName: String { card.parentId.flatMap(overview.account)?.name ?? say("None") }

    /// Every account that it can stand below, but not itself or one below it.
    public func places(_ search: String) -> CategoryList {
        guard let accounts = overview.overview?.accounts else { return CategoryList(nothing: ()) }
        var own: Set<Guid> = account.map { [$0] } ?? []
        for one in accounts where one.parentId.map(own.contains) == true { own.insert(one.id) }
        let words = search.split(whereSeparator: \.isWhitespace)
        let rows = accounts.filter { account in
            !own.contains(account.id) && AccountType.can(card.type, standBelow: account.type) && words.allSatisfy { account.path.localizedStandardContains($0) }
        }.map { account in
            let above = account.path.split(separator: ":").dropLast()
            return CategoryList.Row(id: account.id, name: account.name, place: above.isEmpty ? nil : above.joined(separator: " \u{203A} "))
        }
        return CategoryList(rows.isEmpty ? [] : [.init(title: say("Accounts"), rows: rows)])
    }

    private func fits(_ parent: Guid?) -> Bool {
        guard let parent, let account = overview.account(parent) else { return parent == nil }
        return AccountType.can(card.type, standBelow: account.type)
    }

    /// Beside the others of its kind, or under the first one that can hold it.
    private var usualPlace: Guid? {
        let accounts = overview.overview?.accounts ?? []
        if let sister = accounts.first(where: { $0.type == card.type && !$0.placeholder && $0.id != account && !LocalBook.isUnplaced($0.name) && $0.parentId != nil }) { return sister.parentId }
        let group = ["LIABILITY", "CREDIT", "PAYABLE"].contains(card.type) ? "LIABILITY" : ["INCOME", "EXPENSE", "EQUITY"].contains(card.type) ? card.type : "ASSET"
        return accounts.first { $0.type == group && $0.parentId == nil && $0.id != account }?.id
    }

    /// GnuCash asks for it with a new account that has a balance of its own.
    public var takesOpening: Bool { isNew && !card.isGroup && ["BANK", "CASH", "CREDIT", "ASSET", "LIABILITY"].contains(card.type) }
    public var openingTitle: String { ["CREDIT", "LIABILITY"].contains(card.type) ? say("Owed so far") : say("In it so far") }
    private var amount: Amount? { NewReceiptModel.amount(from: opening, in: card.unit) }

    // MARK: Changes

    public func save() async {
        guard canSave else { return }
        let start = takesOpening ? amount : nil
        await run { [self] in made = try await tools.call(SaveAccount(id: account, card: card, opening: start, openedOn: start == nil ? nil : when.dayOf(openedOn))).id }
    }

    /// Something in it has to go somewhere.
    public var needsPlaceForContents: Bool { known?.isUsed == true }

    /// For everything in it: accounts in the same currency.
    public func heirs(_ search: String) -> CategoryList {
        guard let book = overview.overview else { return CategoryList(nothing: ()) }
        let all = CategoryList.everything(book, except: account, search: search, anyCurrency: true)
        return CategoryList(all.sections.compactMap { section in
            let rows = section.rows.filter { overview.account($0.id)?.currency == start.unit }
            return rows.isEmpty ? nil : .init(title: section.title, rows: rows)
        })
    }

    public var removalText: String {
        let children = known?.children ?? 0
        return children > 0 ? say("The accounts inside it move up. This cannot be undone.") : say("This cannot be undone.")
    }

    public func remove(movingTo other: Guid? = nil) async {
        guard let account, !isWorking else { return }
        await run { [self] in _ = try await tools.call(RemoveAccount(account, movingTo: other)) }
    }

    private func run(_ work: @MainActor () async throws -> Void) async {
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        do { try await work() } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return
        }
        await changed()
        isDone = true
    }
}
