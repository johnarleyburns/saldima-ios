// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The lots of an account.
extension LocalBook {
    func lots(_ account: Guid) async throws -> GetLots.Reply {
        let store = try opened().store, found = try await store.lots(of: account)
        guard let one = Self.flat(try await store.accounts()).map(\.account).first(where: { $0.guid == account }) else { throw Self.invalid(say("This account is no longer in your book")) }
        let isShares = ["STOCK", "MUTUAL"].contains(one.accountType)
        func text(_ amount: Money) throws -> String { isShares ? Self.countText(amount) : try Self.cents(amount).rawValue }
        func sides(_ sides: [AccountLots.Side]) throws -> [GetLots.Side] {
            try sides.compactMap { side in
                guard let day = Day(side.day) else { return nil }
                return .init(id: side.id, transaction: side.transaction, day: day, text: side.text, amount: try text(side.amount))
            }
        }
        return .init(
            currency: isShares ? nil : found.currency,
            lots: try found.lots.map { .init(
                id: $0.id, title: $0.title, notes: $0.notes, isOfBusiness: $0.isOfBusiness, isClosed: $0.isClosed, balance: try text($0.balance), sides: try sides($0.sides)) },
            loose: try sides(found.loose))
    }

    func saveLot(_ call: SaveLot) async throws -> SaveLot.Reply {
        let store = try opened().store, title = Self.short(call.title), ids = ids
        guard !title.isEmpty else { throw Self.invalid(say("Enter a name.")) }
        try await changing {
            let id = if let id = call.id { id } else { try await store.makeLot(in: call.account, titled: title, ids: ids) }
            try await store.changeLot(id, in: call.account, title: title, notes: call.notes)
        }
        return .init()
    }

    func deleteLot(_ call: DeleteLot) async throws -> DeleteLot.Reply {
        let store = try opened().store
        try await changing { try await store.deleteLot(call.id, in: call.account) }
        return .init()
    }

    func putIntoLot(_ call: PutIntoLot) async throws -> PutIntoLot.Reply {
        let store = try opened().store
        try await changing { try await store.put(call.side, in: call.account, intoLot: call.lot) }
        return .init()
    }

    /// What speaks against it is told; everything else is trouble with saving.
    private func changing(_ work: () async throws -> Void) async throws {
        do {
            try await work()
        } catch let error as LotError {
            let words = switch error {
            case .gone: say("This is no longer in your book.")
            case .isOfBusiness: say("This belongs to an invoice, a bill or a payment, so it changes only with them.")
            case .isNotEmpty: say("There are entries in this lot. Take them out first.")
            }
            throw Self.invalid(words)
        } catch {
            try await saving { throw error }
        }
    }
}
