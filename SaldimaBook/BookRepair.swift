// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// What is wrong in a book that was edited by hand or written by another program. Each entry counts once for each fault.
public struct BookFaults: Equatable, Sendable {
    /// The sides do not add up to nothing.
    public var unbalanced = 0
    /// A side names no account, or one that is not there.
    public var lost = 0
    /// Two different amounts on a side whose account has the currency of the entry.
    public var uneven = 0
    /// No sides at all.
    public var empty = 0
    /// A side of nothing in "Imbalance", left over from something that was put right.
    public var idle = 0

    public init(unbalanced: Int = 0, lost: Int = 0, uneven: Int = 0, empty: Int = 0, idle: Int = 0) {
        (self.unbalanced, self.lost, self.uneven, self.empty, self.idle) = (unbalanced, lost, uneven, empty, idle)
    }

    public var isSound: Bool { self == BookFaults() }
}

extension BookStore {
    /// "Buy", "Check" or whatever else GnuCash's action column says on a side.
    public func action(of side: Guid, in transaction: Guid) throws -> String {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.sides(of: transaction).first { $0.guid == side }?.action ?? ""
    }

    /// What "Check & Repair" of GnuCash would find.
    public func faults() throws -> BookFaults { try check(repairing: nil) }

    /// Does what GnuCash does: what is missing goes to "Imbalance", what has no account goes to "Orphan", the amount in the entry's
    /// currency wins over the other one, and an entry without sides is deleted.
    /// Where a side has no account at all, GnuCash loses it and all that come after it. Here it is kept.
    @discardableResult
    public func repair(ids: any IDGenerator) throws -> BookFaults {
        let found = try check(repairing: ids), changes = document?.changes
        try document?.balanceTrading(inAll: true)
        if !found.isSound || document?.changes != changes { try save() }
        return found
    }

    private func check(repairing ids: (any IDGenerator)?) throws -> BookFaults {
        guard let document else { throw BookStoreError.cannotOpen }
        let own = document.currency()?.code ?? "", foreign = document.foreignAccounts(), known = Set(document.accounts().map(\.guid))
        var found = BookFaults()
        let leftover = Set(document.accounts().filter { $0.name.hasPrefix("Imbalance-") }.map(\.guid))
        for row in try transactions() where !row.voided {
            defer {
                let idle = leftover.isEmpty || !row.splits.contains { leftover.contains($0.accountGuid) } ? [] : document.idleSides(of: row.guid, in: leftover)
                if !idle.isEmpty {
                    found.idle += 1
                    if ids != nil { document.removeSides(idle) }
                }
            }
            let code = document.currency(of: row.guid) ?? own
            func isUneven(_ split: StoredSplit) -> Bool {
                guard let quantity = split.quantity, (foreign[split.accountGuid]?.code ?? own) == code, foreign[split.accountGuid]?.isCurrency != false else { return false }
                return quantity.normalized() != split.value.normalized()
            }
            // Of most entries this is all there is to see.
            guard try row.splits.isEmpty || row.splits.reduce(Money.zero, { try Money.add($0, $1.value) }).num != 0
                || row.splits.contains(where: { !known.contains($0.accountGuid) || isUneven($0) }) else { continue }
            let sides = document.rawSides(of: row.guid)
            if sides.isEmpty {
                found.empty += 1
                if ids != nil { document.deleteTransaction(row.guid) }
                continue
            }
            let lost = sides.indices.filter { sides[$0].account.map { !known.contains($0) } ?? true }
            if !lost.isEmpty {
                found.lost += 1
                if let ids { document.place(lost, of: row.guid, in: try unplacedAccount("Orphan", code, ids: ids)) }
            }
            if row.splits.contains(where: isUneven) {
                found.uneven += 1
                if ids != nil { document.even(Set(row.splits.filter(isUneven).compactMap(\.guid)), of: row.guid) }
            }
            let missing = try sides.reduce(Money.zero) { try Money.add($0, $1.value) }.negated()
            if missing.num != 0 {
                found.unbalanced += 1
                if let ids { try document.balance(row.guid, with: missing, in: try unplacedAccount("Imbalance", code, ids: ids), coins: Money.coins(of: code), side: ids.guid()) }
            }
        }
        return found
    }

    /// Whether each currency and share in an entry has a side of its own in a trading account, as an option of the book in GnuCash.
    public func usesTradingAccounts() throws -> Bool {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.usesTrading
    }

    /// Puts them into all entries at once. GnuCash waits until an entry is changed, or for "Check & Repair". Without the option, those that
    /// are there stay, and stay right.
    public func setTradingAccounts(_ isOn: Bool) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.usesTrading != isOn else { return }
        document.usesTrading = isOn
        try document.balanceTrading(inAll: isOn)
        try save()
    }
}
