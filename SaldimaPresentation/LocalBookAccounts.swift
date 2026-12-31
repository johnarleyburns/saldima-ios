// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Accounts made, changed and removed by hand.
extension LocalBook {
    func getAccount(_ id: Guid) async throws -> GetAccount.Reply {
        let store = try opened().store, found = try await details(of: id, in: store), account = found.account, security = try await store.security(of: id)
        let isTop = if let parent = account.parentGuid { try await store.account(parent)?.accountType == "ROOT" } else { true }
        return .init(
            card: .init(
                name: account.name, type: account.accountType, parentId: isTop ? nil : account.parentGuid, unit: found.unit, code: account.code,
                about: account.description, notes: found.notes, isGroup: account.placeholder, isHidden: account.hidden, color: found.color, limits: found.limits.flatMap { Self.shown($0, account.accountType) },
                security: security.map { .init(market: $0.market, code: $0.code, name: $0.name) }),
            isUsed: found.isUsed, isShares: found.isShares, children: found.children.count)
    }

    private func details(of id: Guid, in store: BookStore) async throws -> AccountDetails {
        do { return try await store.details(ofAccount: id) } catch AccountEditError.unknownAccount {
            throw ToolFailure(code: .notFound, message: say("That account is no longer in your book."), retryable: false)
        }
    }

    func saveAccount(_ call: SaveAccount) async throws -> SaveAccount.Reply {
        let store = try opened().store, card = call.card
        @Sendable func tidy(_ text: String) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)) }
        let old: AccountDetails? = if let id = call.id { try await details(of: id, in: store) } else { nil }
        let security = try await security(for: card, in: store)
        // Shares have a kind of their own, which the security says.
        guard let type = AccountType(rawValue: card.type) ?? (security != nil ? .asset : nil) else { throw Self.invalid(say("Choose another kind of account.")) }
        if card.isGroup, old?.account.placeholder == false, try await store.transactions().contains(where: { $0.splits.contains { $0.accountGuid == call.id } }) {
            throw Self.invalid(say("It has transactions of its own, so it cannot only group others."))
        }
        var opening: OpeningBalance?
        if call.id == nil, !card.isGroup, let typed = call.opening, let day = call.openedOn {
            let value = try Money.parseHalfUp(typed.rawValue, fraction: Money.coins(of: card.unit))
            let isDebt = Kind(card.type).isCreditNormal
            opening = OpeningBalance(date: day.rawValue, value: isDebt ? value.negated() : value, description: say("Opening Balances"))
        }
        let limits = try card.limits.map { try Self.kept($0, card.type, card.unit) }
        let draft = AccountDraft(
            name: tidy(card.name), type: type, parentGuid: card.parentId, code: tidy(card.code), description: tidy(card.about), hidden: card.isHidden, placeholder: card.isGroup)
        let (ids, start) = (ids, opening)
        return .init(id: try await naming { try await store.saveAccount(call.id, as: draft, unit: security == nil ? card.unit : nil, security: security, notes: tidy(card.notes), color: card.color, limits: limits, opening: start, ids: ids) })
    }

    /// A debt has the other sign in the book, so its highest is the lower one there.
    private static func shown(_ limits: BalanceLimits, _ type: String) -> AccountLimits? {
        let isDebt = Kind(type).isCreditNormal
        func amount(_ money: Money?) -> Amount? { money.flatMap { try? Self.cents(isDebt ? $0.negated() : $0) } }
        return AccountLimits(highest: amount(isDebt ? limits.lower : limits.higher), lowest: amount(isDebt ? limits.higher : limits.lower), includesInside: limits.includesInside)
    }

    private static func kept(_ limits: AccountLimits, _ type: String, _ unit: String) throws -> BalanceLimits {
        let isDebt = Kind(type).isCreditNormal, coins = Money.coins(of: unit)
        let highest = try limits.highest.map { try Money.parseHalfUp($0.rawValue, fraction: coins) }, lowest = try limits.lowest.map { try Money.parseHalfUp($0.rawValue, fraction: coins) }
        if let highest, let lowest, try Money.subtract(highest, lowest).num <= 0 { throw invalid(say("The highest balance has to be more than the lowest.")) }
        return isDebt ? BalanceLimits(higher: lowest?.negated(), lower: highest?.negated(), includesInside: limits.includesInside)
            : BalanceLimits(higher: highest, lower: lowest, includesInside: limits.includesInside)
    }

    /// Nil for one that is kept in money. One that the book has keeps its market and its name.
    private func security(for card: AccountCard, in store: BookStore) async throws -> Security? {
        guard card.type == "STOCK" || card.type == "MUTUAL" else { return nil }
        let isFund = card.type == "MUTUAL"
        let code = (card.security?.code ?? "").trimmingCharacters(in: .whitespacesAndNewlines), market = (card.security?.market ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, code.count <= 50 else { throw Self.invalid(say("Enter the symbol of the shares.")) }
        let known = try await store.unitsInUse().first { $0.ref.space != "CURRENCY" && $0.ref.id == code && (market.isEmpty || $0.ref.space == market) }
        if let known { return Security(market: known.ref.space, code: code, name: known.name, isFund: isFund) }
        guard !["CURRENCY", "ISO4217", "TEMPLATE"].contains(market.uppercased()) else { throw Self.invalid(say("Enter another market.")) }
        let name = (card.security?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Security(market: market.isEmpty ? (isFund ? "FUND" : "OTHER") : String(market.prefix(50)), code: code, name: name.isEmpty ? card.name : String(name.prefix(200)), isFund: isFund)
    }

    func numberAccounts(_ call: NumberAccounts) async throws -> NumberAccounts.Reply {
        let store = try opened().store
        _ = try await details(of: call.inside, in: store)
        let prefix = String(call.prefix.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        try await naming { try await store.numberAccounts(inside: call.inside, prefix: prefix, interval: call.interval, digits: call.digits) }
        return .init()
    }

    func passOn(_ call: PassOnToAccounts) async throws -> PassOnToAccounts.Reply {
        let store = try opened().store
        _ = try await details(of: call.from, in: store)
        let color: PassedOn.Color? = call.changesColor ? call.color.map(PassedOn.Color.given) ?? .removed : nil
        let things = PassedOn(color: color, replacesColors: call.replacesColors, isGroup: call.isGroup, isHidden: call.isHidden)
        try await naming { try await store.passOn(things, from: call.from) }
        return .init()
    }

    func removeAccount(_ call: RemoveAccount) async throws -> RemoveAccount.Reply {
        let (book, store) = try opened()
        _ = try await details(of: call.id, in: store)
        guard try !record(of: book).links.contains(where: { $0.account == call.id }) else {
            throw Self.invalid(say("It is linked to a bank. Remove the link in Settings first."))
        }
        try await naming { try await store.removeAccount(call.id, movingTo: call.other) }
        return .init()
    }

    /// Says what is wrong in words, where the book has only a name for it.
    private func naming<Result: Sendable>(_ work: @Sendable () async throws -> Result) async throws -> Result {
        var wrong: AccountEditError?
        let done: Result? = try await saving { () async throws -> Result? in
            do { return try await work() } catch let error as AccountEditError {
                wrong = error
                return nil
            }
        }
        if let done { return done }
        guard let error = wrong else { throw ClientError.badReply }
        let words = switch error {
        case .invalidName: say("Give the account a name without a colon.")
        case .nameTaken: say("There is another account with that name in the same place.")
        case .invalidType: say("This kind of account cannot be there. Choose another kind or another place.")
        case .moveIntoSubtree: say("An account cannot be inside itself.")
        case .accountInUse, .accountHasChildren, .protectedAccount: say("Invoices or transactions need this account as it is.")
        case .unknownAccount: say("That account is no longer in your book.")
        }
        throw Self.invalid(words)
    }
}
