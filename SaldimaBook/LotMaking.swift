// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// What is in each lot after each entry of an account. Entries that are in a lot already may still come.
private struct Held {
    private var moves: [Guid: [(place: Int, count: Int128)]] = [:]
    private var order: [Guid] = []

    mutating func put(_ count: Int128, into lot: Guid, at place: Int) {
        if moves[lot] == nil { order.append(lot) }
        moves[lot, default: []].append((place, count))
    }

    private func opened(_ lot: Guid) -> Int { moves[lot, default: []].map(\.place).min() ?? .max }

    /// The oldest first.
    func open(at place: Int) -> [Guid] { order.map { ($0, opened($0)) }.filter { $0.1 < place }.sorted { $0.1 < $1.1 }.map(\.0) }

    private func balance(_ lot: Guid, at place: Int) -> Int128 { moves[lot, default: []].reduce(0) { $1.place <= place ? $0 + $1.count : $0 } }

    func balances(of lots: [Guid], at place: Int) -> [(lot: Guid, count: Int128)] { lots.map { ($0, balance($0, at: place)) }.filter { $0.1 != 0 } }

    /// As much as nothing later needs.
    func free(_ lot: Guid, at place: Int) -> Int128 {
        var now = balance(lot, at: place), least = now
        for move in moves[lot, default: []].sorted(by: { $0.place < $1.place }) where move.place > place {
            now += move.count
            if now.signum() * least.signum() <= 0 { return 0 }
            if now.magnitude < least.magnitude { least = now }
        }
        return least
    }
}

extension BookStore {
    /// Puts every purchase and sale that is in no lot into one, as GnuCash does it: what is sold comes from the oldest shares that are
    /// left. A sale from several lots is divided, and its sides are together what it was. Says how many entries that were.
    /// A split belongs to all the shares there are, so each lot gets its part. No gains are written down: most books have them already.
    @discardableResult
    public func makeLots(of chosen: Set<Guid>? = nil, named name: String, ids: any IDGenerator) throws -> Int {
        guard let document else { throw BookStoreError.cannotOpen }
        var shown: [Guid] = []
        func visit(_ accounts: [Account]) {
            for account in accounts {
                if ["STOCK", "MUTUAL"].contains(account.accountType), chosen?.contains(account.guid) ?? true { shown.append(account.guid) }
                visit(account.children)
            }
        }
        visit(try accounts())
        let all = try transactions().filter { !$0.voided }.reversed().enumerated()
            .sorted { ($0.element.date.prefix(10), $0.offset) < ($1.element.date.prefix(10), $1.offset) }.map(\.element)
        var made = 0
        for account in shown {
            let (titles, sides) = document.shareLots(of: account)
            var entries: [(transaction: Guid, side: Guid, value: Money, count: Money, lot: Guid?)] = []
            for transaction in all {
                for split in transaction.splits where split.accountGuid == account {
                    guard let side = split.guid, let count = split.quantity ?? Optional(split.value), count.num != 0 else { continue }
                    entries.append((transaction.guid, side, split.value, count, sides[side]))
                }
            }
            guard entries.contains(where: { $0.lot == nil }) else { continue }
            // Whole numbers of the smallest part that there is of these shares.
            let parts = entries.map(\.count.denom).filter { $0 > 0 }.reduce(document.shareParts(of: account), max)
            func whole(_ count: Money) throws -> Int128 {
                guard parts.isMultiple(of: count.denom) else { throw MoneyError.overflow }
                return Int128(count.num) * Int128(parts / count.denom)
            }
            func shares(_ count: Int128) throws -> Money {
                guard let num = Int64(exactly: count) else { throw MoneyError.overflow }
                return try Money(num: num, denom: parts)
            }
            var held = Held()
            for (place, entry) in entries.enumerated() { if let lot = entry.lot { held.put(try whole(entry.count), into: lot, at: place) } }
            var number = titles.compactMap { $0.title.split(separator: " ").last.flatMap { Int($0) } }.max() ?? 0
            for (place, entry) in entries.enumerated() where entry.lot == nil {
                let count = try whole(entry.count)
                var pieces: [(lot: Guid, count: Int128)] = []
                let open = held.open(at: place)
                if entry.value.num == 0, case let full = held.balances(of: open, at: place), !full.isEmpty {
                    let sum = full.reduce(0) { $0 + $1.count }
                    var left = count
                    for (index, (lot, there)) in full.enumerated() {
                        let part = index == full.count - 1 || sum == 0 ? left : try share(count, there, of: sum)
                        if part != 0 { pieces.append((lot, part)) }
                        left -= part
                        if left == 0 { break }
                    }
                } else {
                    var left = count
                    for lot in open where left != 0 {
                        let there = held.free(lot, at: place)
                        guard there.signum() * left.signum() < 0 else { continue }
                        let part = there.magnitude < left.magnitude ? -there : left
                        pieces.append((lot, part))
                        left -= part
                    }
                    if left != 0 {
                        let lot = ids.guid()
                        number += 1
                        document.addShareLot(lot, titled: "\(name) \(number)", to: account)
                        pieces.append((lot, left))
                    }
                }
                for piece in pieces { held.put(piece.count, into: piece.lot, at: place) }
                // The last one takes what rounding leaves.
                let coins = max(entry.value.denom, 100)
                var value = coins.isMultiple(of: entry.value.denom) ? Int128(entry.value.num) * Int128(coins / entry.value.denom) : Int128(entry.value.num)
                let denom = coins.isMultiple(of: entry.value.denom) ? coins : entry.value.denom, all = value
                var divided: [(id: Guid, value: Money, count: Money, lot: Guid)] = []
                for (index, piece) in pieces.enumerated() {
                    let part = index == pieces.count - 1 ? value : try share(all, piece.count, of: count)
                    value -= part
                    guard let num = Int64(exactly: part) else { throw MoneyError.overflow }
                    divided.append((index == 0 ? entry.side : ids.guid(), try Money(num: num, denom: denom), try shares(piece.count), piece.lot))
                }
                document.divide(entry.side, of: entry.transaction, into: divided)
                made += 1
            }
        }
        if made > 0 { try save() }
        return made
    }
}
