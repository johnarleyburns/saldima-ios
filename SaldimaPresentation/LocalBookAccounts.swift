// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Accounts made, changed and removed by hand.
extension LocalBook {
    func getAccount(_ id: Guid) async throws -> GetAccount.Reply {
        let store = try opened().store, found = try await details(of: id, in: store), account = found.account
        let isTop = try await account.parentGuid.map { try await store.account($0)?.accountType == "ROOT" } ?? true
        return .init(
            card: .init(
                name: account.name, type: account.accountType, parentId: isTop ? nil : account.parentGuid, unit: found.unit, code: account.code,
                about: account.description, notes: found.notes, isGroup: account.placeholder, isHidden: account.hidden),
            isUsed: found.isUsed, isShares: found.isShares, children: found.children.count)
    }

    private func details(of id: Guid, in store: BookStore) async throws -> AccountDetails {
        do { return try await store.details(ofAccount: id) } catch AccountEditError.unknownAccount {
            throw ToolFailure(code: .notFound, message: say("That account is no longer in your book."), retryable: false)
        }
    }

    func saveAccount(_ call: SaveAccount) async throws -> SaveAccount.Reply {
        let store = try opened().store, card = call.card
        func tidy(_ text: String) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)) }
        let old: AccountDetails? = if let id = call.id { try await details(of: id, in: store) } else { nil }
        // What shares are held in is not one of the kinds to choose from, and stays.
        guard let type = AccountType(rawValue: card.type) ?? (old?.isShares == true ? .asset : nil) else { throw Self.invalid(say("Choose another kind of account.")) }
        if card.isGroup, old?.account.placeholder == false, try await store.transactions().contains(where: { $0.splits.contains { $0.accountGuid == call.id } }) {
            throw Self.invalid(say("It has transactions of its own, so it cannot only group others."))
        }
        var opening: OpeningBalance?
        if call.id == nil, !card.isGroup, let typed = call.opening, let day = call.openedOn {
            let value = try Money.parseHalfUp(typed.rawValue, fraction: min(100, Money.coins(of: card.unit)))
            let isDebt = Kind(card.type).isCreditNormal
            opening = OpeningBalance(date: day.rawValue, value: isDebt ? value.negated() : value, description: say("Opening Balances"))
        }
        let draft = AccountDraft(
            name: tidy(card.name), type: type, parentGuid: card.parentId, code: tidy(card.code), description: tidy(card.about), hidden: card.isHidden, placeholder: card.isGroup)
        let (ids, start) = (ids, opening)
        return .init(id: try await naming { try await store.saveAccount(call.id, as: draft, unit: card.unit, notes: tidy(card.notes), opening: start, ids: ids) })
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
        do {
            throw Self.invalid(switch error {
            case .invalidName: say("Give the account a name without a colon.")
            case .nameTaken: say("There is another account with that name in the same place.")
            case .invalidType: say("This kind of account cannot be there. Choose another kind or another place.")
            case .moveIntoSubtree: say("An account cannot be inside itself.")
            case .accountInUse, .accountHasChildren, .protectedAccount: say("Invoices or transactions need this account as it is.")
            case .unknownAccount: say("That account is no longer in your book.")
            })
        }
    }
}
