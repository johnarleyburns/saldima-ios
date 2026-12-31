// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// Which kinds go together was found by asking GnuCash 5.16.

extension AccountType {
    private static let held: Set<String> = [
        "ASSET", "BANK", "CASH", "CREDIT", "LIABILITY", "RECEIVABLE", "PAYABLE", "STOCK", "MUTUAL", "CURRENCY",
    ]

    /// Whether an account of one kind can stand below one of another.
    public static func can(_ type: String, standBelow parent: String) -> Bool {
        switch parent {
        case "ROOT": true
        case "INCOME", "EXPENSE": type == "INCOME" || type == "EXPENSE"
        case "EQUITY": type == "EQUITY"
        default: held.contains(parent) && held.contains(type)
        }
    }

    /// Whether an account with entries can become one of another kind. Invoices need their own.
    public static func can(_ type: String, become other: String) -> Bool {
        let shares: Set<String> = ["STOCK", "MUTUAL", "CURRENCY"], own: Set<String> = ["RECEIVABLE", "PAYABLE", "TRADING", "ROOT"]
        return type == other || !own.contains(type) && !own.contains(other) && shares.contains(type) == shares.contains(other)
    }
}

/// All that can be said about an account.
public struct AccountDetails: Equatable, Sendable {
    public let account: Account
    public let notes: String
    public let color: AccountColor?
    public let limits: BalanceLimits?
    /// "EUR", or the sign of a share.
    public let unit: String
    public let isShares: Bool
    /// Has entries, or a schedule, an invoice or a tax goes to it.
    public let isUsed: Bool
    public let children: [Account]
}

/// What was in an account before the first entry.
public struct OpeningBalance: Sendable {
    public let date: String
    public let value: Money
    /// Words for the entry, and the name of the account for the other side if there is none.
    public let description: String

    public init(date: String, value: Money, description: String) { (self.date, self.value, self.description) = (date, value, description) }
}

extension BookStore {
    public func details(ofAccount guid: Guid) throws -> AccountDetails {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let account = try account(guid), account.accountType != "ROOT" else { throw AccountEditError.unknownAccount(guid) }
        let foreign = document.foreignAccounts()[guid]
        return AccountDetails(
            account: account, notes: document.notes(ofAccount: guid), color: document.accountColors()[guid], limits: document.balanceLimits()[guid], unit: foreign?.code ?? document.currency()?.code ?? "", isShares: foreign?.isCurrency == false,
            isUsed: document.splitCount(forAccount: guid) > 0 || document.isMentioned(guid),
            children: document.accounts().filter { $0.parentGuid == guid }.compactMap { try? self.account($0.guid) })
    }

    /// A new account, or another name, kind, place or currency for one that is there. Without a parent it stands at the top.
    public func saveAccount(
        _ guid: Guid?, as draft: AccountDraft, unit: String?, security: Security? = nil, notes: String, color: AccountColor? = nil, limits: BalanceLimits? = nil, opening: OpeningBalance? = nil, ids: any IDGenerator
    ) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        let all = document.accounts(), root = all.first { $0.type == "ROOT" }?.guid, name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200, !name.contains(":") else { throw AccountEditError.invalidName }
        let old = try guid.map { try details(ofAccount: $0) }
        let parent = draft.parentGuid ?? root, type = security.map { $0.isFund ? "MUTUAL" : "STOCK" } ?? draft.type.rawValue
        guard !all.contains(where: { $0.guid != guid && $0.name == name && ($0.parentGuid ?? root) == parent && $0.type != "ROOT" }) else { throw AccountEditError.nameTaken }
        if let parent, parent != root {
            guard let above = try account(parent) else { throw AccountEditError.unknownAccount(parent) }
            if let guid {
                var next: Guid? = parent, seen: Set<Guid> = []
                while let place = next, seen.insert(place).inserted {
                    guard place != guid else { throw AccountEditError.moveIntoSubtree }
                    next = all.first { $0.guid == place }?.parentGuid
                }
            }
            let isNewPlace = old.map { $0.account.parentGuid != parent || $0.account.accountType != type } ?? true
            guard !isNewPlace || AccountType.can(type, standBelow: above.accountType) else { throw AccountEditError.invalidType }
        }
        if let old, old.account.accountType != type {
            guard !old.isUsed || AccountType.can(old.account.accountType, become: type),
                  old.children.allSatisfy({ AccountType.can($0.accountType, standBelow: type) }) else { throw AccountEditError.invalidType }
        }
        let had = try guid.flatMap { try self.security(of: $0) }, isOther = had?.market != security?.market || had?.code != security?.code
        if let old, old.isUsed, isOther || security == nil && unit != nil && unit != old.unit { throw AccountEditError.accountInUse }

        let id: Guid
        if let guid {
            id = guid
            document.updateAccount(
                guid, name: name, type: type, parentGuid: parent, code: draft.code, description: draft.description, hidden: draft.hidden,
                placeholder: draft.placeholder)
        } else {
            id = ids.guid()
            document.createAccount(
                guid: id, name: name, type: type, parentGuid: parent, code: draft.code, description: draft.description, hidden: draft.hidden,
                placeholder: draft.placeholder, commodityGuid: nil)
        }
        document.setNotes(notes, ofAccount: id)
        if color != old?.color { document.setColor(color, ofAccount: id) }
        if limits != old?.limits { document.setBalanceLimits(limits, ofAccount: id) }
        if let security { if isOther { document.keep(id, in: security) } } else if let unit, unit != old?.unit || had != nil { document.keep(id, in: unit) }
        if guid == nil, let opening, opening.value.num != 0 {
            guard Self.isDate(opening.date) else { throw JournalError.invalidDate }
            let unit = unit ?? document.currency()?.code ?? "", equity = openingAccount(unit, opening.description, root, ids, in: document)
            document.postTransaction(
                guid: ids.guid(), date: opening.date, description: opening.description,
                splits: [(id, opening.value, ids.guid()), (equity, opening.value.negated(), ids.guid())], currency: unit.isEmpty ? nil : unit)
        }
        try save()
        return id
    }

    /// Where opening balances of a currency come from: the one that GnuCash has marked, one with that name, or a new one beside the others.
    private func openingAccount(_ unit: String, _ name: String, _ root: Guid?, _ ids: any IDGenerator, in document: XMLBookDocument) -> Guid {
        let own = document.currency()?.code ?? "", foreign = document.foreignAccounts()
        let all = document.accounts().filter { $0.type == "EQUITY" }, usable = all.filter { !$0.placeholder && (foreign[$0.guid]?.code ?? own) == unit }
        if let marked = usable.first(where: { document.takesOpeningBalances($0.guid) }) { return marked.guid }
        let full = unit == own ? name : "\(name) - \(unit)", names = [full, name, "Opening Balances", "Opening Balances - \(unit)"]
        if let named = names.lazy.compactMap({ name in usable.first { $0.name == name } }).first { return named.guid }
        let sister = all.first { names.contains($0.name) || document.takesOpeningBalances($0.guid) }
        let id = ids.guid(), top = all.first { one in !all.contains { $0.guid == one.parentGuid } }
        document.createAccount(
            guid: id, name: full, type: "EQUITY", parentGuid: sister?.parentGuid ?? top?.guid ?? root, code: "", description: "", hidden: false, placeholder: false,
            commodityGuid: nil)
        document.keep(id, in: unit)
        document.markOpeningBalances(id)
        return id
    }

    /// Takes an account out. Everything in it goes to another one, and the accounts below it move up.
    public func removeAccount(_ guid: Guid, movingTo other: Guid?) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        let old = try details(ofAccount: guid)
        guard !document.hasLots(guid) else { throw AccountEditError.accountInUse }
        if old.isUsed {
            guard let other, other != guid else { throw AccountEditError.accountInUse }
            let new = try details(ofAccount: other)
            guard !new.account.placeholder, new.unit == old.unit, new.isShares == old.isShares else { throw AccountEditError.invalidType }
            document.moveAll(from: guid, to: other)
        }
        let taken = Set(document.accounts().filter { $0.parentGuid == old.account.parentGuid }.map(\.name)).subtracting([old.account.name])
        for child in old.children {
            guard !taken.contains(child.name) else { throw AccountEditError.nameTaken }
        }
        for child in old.children { document.setParent(old.account.parentGuid, ofAccount: child.guid) }
        document.forgetBudgets(of: guid)
        document.deleteAccount(guid)
        try save()
    }
}
