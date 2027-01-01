// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// The lots of one account: which entries belong together, as in "View Lots" of GnuCash.
public struct AccountLots: Equatable, Sendable {
    /// One side of an entry in the account.
    public struct Side: Equatable, Sendable {
        public let id: Guid
        public let transaction: Guid
        public let day: String
        public let text: String
        /// In the account's own unit.
        public let amount: Money
    }

    public struct Lot: Equatable, Sendable {
        public let id: Guid
        public let title: String
        public let notes: String
        /// It is about an invoice or a bill, or about what somebody paid ahead. Payments change it, and nobody by hand.
        public let isOfBusiness: Bool
        public let sides: [Side]
        public let balance: Money
        /// Nothing of it is left.
        public var isClosed: Bool { !sides.isEmpty && balance.num == 0 }
    }

    public let lots: [Lot]
    /// What is in no lot.
    public let loose: [Side]
    /// What the account is kept in.
    public let currency: String
}

public enum LotError: Error, Equatable {
    case gone
    /// It is about an invoice, a bill or something paid ahead.
    case isOfBusiness
    case isNotEmpty
}

extension BookStore {
    public func lots(of account: Guid) throws -> AccountLots {
        guard let document else { throw BookStoreError.cannotOpen }
        let inside = document.shareLots(of: account).sides
        var found: [Guid: [AccountLots.Side]] = [:], loose: [AccountLots.Side] = []
        for transaction in try transactions().filter({ !$0.voided }).sorted(by: { ($0.date, $0.guid.rawValue) < ($1.date, $1.guid.rawValue) }) {
            for split in transaction.splits where split.accountGuid == account {
                guard let id = split.guid else { continue }
                let side = AccountLots.Side(
                    id: id, transaction: transaction.guid, day: String(transaction.date.prefix(10)), text: transaction.description, amount: (split.quantity ?? split.value).normalized())
                if let lot = inside[id] { found[lot, default: []].append(side) } else { loose.append(side) }
            }
        }
        let lots = try document.lotCards(of: account).map { card in
            let sides = found[card.id] ?? []
            return AccountLots.Lot(
                id: card.id, title: card.title, notes: card.notes, isOfBusiness: card.isOfBusiness, sides: sides, balance: try sides.reduce(Money.zero) { try Money.add($0, $1.amount) }.normalized())
        }
        return .init(lots: lots, loose: loose, currency: document.foreignAccounts()[account]?.code ?? document.currency()?.code ?? "USD")
    }

    public func makeLot(in account: Guid, titled title: String, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        guard try flatAccounts().contains(account) else { throw LotError.gone }
        let id = ids.guid()
        document.addShareLot(id, titled: title, to: account)
        try save()
        return id
    }

    public func changeLot(_ id: Guid, in account: Guid, title: String, notes: String) throws {
        guard let document, try lots(of: account).lots.contains(where: { $0.id == id }) else { throw LotError.gone }
        document.setLot(id, of: account, title: title, notes: notes)
        try save()
    }

    /// Only one without entries.
    public func deleteLot(_ id: Guid, in account: Guid) throws {
        guard let document, let lot = try lots(of: account).lots.first(where: { $0.id == id }) else { throw LotError.gone }
        guard !lot.isOfBusiness else { throw LotError.isOfBusiness }
        guard lot.sides.isEmpty else { throw LotError.isNotEmpty }
        document.dropLot(id, of: account)
        try save()
    }

    /// Into a lot, or out of the one that it is in. The entry itself stays as it is.
    public func put(_ side: Guid, in account: Guid, intoLot lot: Guid?) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        let now = try lots(of: account), old = now.lots.first { $0.sides.contains { $0.id == side } }
        guard let found = (old?.sides ?? now.loose).first(where: { $0.id == side }) else { throw LotError.gone }
        let new = now.lots.first { $0.id == lot }
        guard lot == nil || new != nil else { throw LotError.gone }
        guard old?.isOfBusiness != true, new?.isOfBusiness != true else { throw LotError.isOfBusiness }
        guard old?.id != lot else { return }
        document.put(side, of: found.transaction, intoLot: lot)
        try save()
    }

    private func flatAccounts() throws -> Set<Guid> {
        func flat(_ accounts: [Account]) -> [Guid] { accounts.flatMap { [$0.guid] + flat($0.children) } }
        return Set(flat(try accounts()))
    }
}

extension XMLBookDocument {
    func lotCards(of account: Guid) -> [(id: Guid, title: String, notes: String, isOfBusiness: Bool)] {
        lotNodes(of: account).map { id, node in
            let about = lotWords(node)
            return (id, about["title"] ?? "", about["notes"] ?? "", about["gncInvoice"] != nil || about["gncOwner"] != nil)
        }
    }
}
