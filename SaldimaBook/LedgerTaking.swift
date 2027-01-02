// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Where what a file names goes in the book.
public enum LedgerTarget: Equatable, Sendable {
    case existing(Guid)
    /// An account with the name from the file.
    case new
    /// Somebody has to say it.
    case unknown
}

public struct LedgerOutcome: Equatable, Sendable {
    public var targets: [LedgerTarget]
    /// How many entries are new, and how many the book has already.
    public var new = 0
    public var known = 0
    /// What cannot be taken, and why.
    public var warnings: [String] = []
}

extension BookStore {
    /// Says what a file would do, and does it with one save unless it is only a trial. `chosen` counts more than what the names say.
    public func take(_ file: LedgerFile, chosen: [Int: LedgerTarget] = [:], isTrial: Bool, isUnplaced: (String) -> Bool, ids: any IDGenerator) throws -> LedgerOutcome {
        guard let document else { throw BookStoreError.cannotOpen }
        let own = document.currency()?.code ?? "USD", rows = document.accounts(), root = rows.first { $0.type == "ROOT" }?.guid
        let accounts = Dictionary(rows.map { ($0.guid, $0) }) { one, _ in one }, foreign = document.foreignAccounts()
        var whole: [Guid: String] = [:]
        for account in rows where account.type != "ROOT" {
            var names = [account.name], next = account.parentGuid, seen: Set<Guid> = [account.guid]
            while let place = next, place != root, seen.insert(place).inserted, let above = accounts[place] { (names, next) = ([above.name] + names, above.parentGuid) }
            whole[account.guid] = names.joined(separator: ":")
        }
        let paths = whole
        let usable = rows.filter { $0.type != "ROOT" && !$0.placeholder }.sorted { (paths[$0.guid] ?? "") < (paths[$1.guid] ?? "") }

        func fits(_ type: String, _ place: LedgerFile.Place) -> Bool {
            switch place.type {
            case .stock, .mutual: type == "STOCK" || type == "MUTUAL"
            case .income, .expense, .equity: type == place.type?.rawValue
            default: ["BANK", "CASH", "ASSET", "CREDIT", "LIABILITY"].contains(type) || place.type == nil
            }
        }
        /// The account that the name says, if it says one clearly.
        func suggestion(_ place: LedgerFile.Place) -> LedgerTarget {
            guard place.path != LedgerFile.unnamed else { return .unknown }
            if place.path.isEmpty { return usable.first { isUnplaced($0.name) && !foreign.keys.contains($0.guid) }.map { .existing($0.guid) } ?? .new }
            if file.isWholePaths, let same = rows.first(where: { paths[$0.guid] == place.path }) { return .existing(same.guid) }
            if let security = place.security {
                let same = usable.filter { account in
                    guard let old = document.security(of: account.guid) else { return false }
                    return old.code.lowercased() == security.code.lowercased() || !security.name.isEmpty && old.name.lowercased() == security.name.lowercased()
                }
                if same.count == 1 { return .existing(same[0].guid) }
            }
            let wanted = place.path.lowercased(), some = usable.filter { fits($0.type, place) }
            if let same = some.first(where: { paths[$0.guid]?.lowercased() == wanted }) { return .existing(same.guid) }
            let inside = some.filter { paths[$0.guid]?.lowercased().hasSuffix(":" + wanted) == true }
            return inside.count == 1 ? .existing(inside[0].guid) : .new
        }
        let targets = file.places.enumerated().map { chosen[$0.offset] ?? suggestion($0.element) }
        var outcome = LedgerOutcome(targets: targets)

        // What is there counts once for each that comes, so that two coffees on one day stay two.
        struct Key: Hashable { let day: String, sides: [String] }
        struct Side: Hashable { let day: String, account: Guid, value: Money, text: String }
        var same: [Key: [Guid]] = [:], alike: [Side: [Guid]] = [:], used: Set<Guid> = []
        func text(_ account: Guid, _ value: Money) -> String { let plain = value.normalized(); return "\(account) \(plain.num)/\(plain.denom)" }
        for one in try transactions() where !one.voided {
            let day = String(one.date.prefix(10))
            same[Key(day: day, sides: one.splits.map { text($0.accountGuid, $0.value) }.sorted()), default: []].append(one.guid)
            for split in one.splits { alike[Side(day: day, account: split.accountGuid, value: split.value.normalized(), text: one.description.lowercased()), default: []].append(one.guid) }
        }
        func units(_ place: Int) -> String {
            if case .existing(let id) = targets[place] { return foreign[id]?.code ?? own }
            return file.places[place].security?.code ?? file.places[place].currency ?? own
        }

        var wanted: [LedgerFile.Entry] = []
        for entry in file.entries {
            let guids = entry.sides.map { side -> Guid? in if case .existing(let id) = targets[side.place] { id } else { nil } }
            let places = guids.compactMap(\.self)
            var found: Guid?
            if places.count == guids.count {
                found = same[Key(day: entry.date, sides: zip(places, entry.sides).map { text($0, $1.value) }.sorted())]?.first { !used.contains($0) }
            }
            if found == nil {
                for (guid, side) in zip(guids, entry.sides) where found == nil && !file.places[side.place].isCategory && !file.places[side.place].path.isEmpty {
                    guard let guid, side.value.num != 0 else { continue }
                    found = alike[Side(day: entry.date, account: guid, value: side.value.normalized(), text: entry.text.lowercased())]?.first { !used.contains($0) }
                }
            }
            if let found {
                used.insert(found)
                outcome.known += 1
                continue
            }
            // Money of one kind does not become another without a rate.
            let money = entry.currency ?? own
            guard entry.sides.allSatisfy({ $0.quantity != nil || units($0.place) == money }) else {
                outcome.warnings.append(entry.date + " " + say("\"\(entry.text)\" is in another currency. That is not possible here yet."))
                continue
            }
            outcome.new += 1
            wanted.append(entry)
        }
        guard !isTrial, !wanted.isEmpty else { return outcome }
        guard !targets.contains(.unknown) else { throw ImportFormatError(say("Choose an account.")) }

        // MARK: Accounts
        var made: [String: (guid: Guid, type: String)] = Dictionary(paths.compactMap { id, path in accounts[id].map { (path.lowercased(), (id, $0.type)) } }) { one, _ in one }
        var guids: [Int: Guid] = [:]
        func top(_ type: LedgerFile.Kind) -> Guid? {
            let held: [String] = switch type {
            case .income, .expense, .equity: [type.rawValue]
            case .card, .liability: ["LIABILITY"]
            default: ["ASSET"]
            }
            return usable.first { $0.parentGuid == root && held.contains($0.type) && $0.placeholder }?.guid
                ?? rows.first { $0.parentGuid == root && held.contains($0.type) && document.accountCount(withParent: $0.guid) > 0 }?.guid
        }
        func create(_ name: String, _ type: LedgerFile.Kind, in parent: Guid?, _ parentType: String, _ place: LedgerFile.Place?) -> Guid {
            let guid = ids.guid(), above = parent.flatMap { _ in AccountType.can(type.rawValue, standBelow: parentType) ? parent : nil } ?? root
            document.createAccount(guid: guid, name: String(name.prefix(200)), type: type.rawValue, parentGuid: above, code: "", description: "", hidden: false, placeholder: false, commodityGuid: nil)
            if var security = place?.security {
                let known = document.securities().first { $0.ref.id == security.code && (security.market.isEmpty || $0.ref.space == security.market) }?.ref
                security = Security(market: known?.space ?? (security.market.isEmpty ? "STOCK" : security.market), code: security.code, name: security.name, isFund: type == .mutual)
                if known == nil {
                    // As fine as the smallest part that somebody has.
                    let parts = file.entries.flatMap(\.sides).filter { file.places[$0.place].security?.code == security.code }.compactMap { $0.quantity?.normalized().denom }.max() ?? 1
                    var fine: Int64 = 10_000
                    while fine < parts, fine < 1_000_000_000 { fine *= 10 }
                    document.setSecurity(nil, to: ListedSecurity(ref: .init(space: security.market, id: security.code), name: security.name.isEmpty ? security.code : security.name, parts: fine))
                }
                document.keep(guid, in: security)
            } else {
                document.keep(guid, in: place?.currency ?? own)
            }
            return guid
        }
        /// The account of a place, with those around it.
        func resolve(_ path: String, _ type: LedgerFile.Kind, _ place: LedgerFile.Place?) -> (guid: Guid, type: String) {
            if let known = made[path.lowercased()] { return known }
            if let index = file.places.firstIndex(where: { $0.path == path }), case .existing(let id) = targets[index], let row = accounts[id] { return (id, row.type) }
            let parts = path.split(separator: ":").map(String.init), name = parts.last ?? path
            var parent: (guid: Guid, type: String)?
            if parts.count > 1 {
                parent = resolve(parts.dropLast().joined(separator: ":"), type.isShares ? .asset : type, nil)
            } else if let guid = top(type) {
                parent = (guid, document.account(guid)?.type ?? "")
                // The same name can be there, as what the names said was only looked for among what can have entries.
                if let old = made[((paths[guid] ?? "") + ":" + name).lowercased()] { return old }
            }
            let guid = create(name, type, in: parent?.guid, parent?.type ?? "ROOT", place)
            made[path.lowercased()] = (guid, type.rawValue)
            return (guid, type.rawValue)
        }
        for index in Set(wanted.flatMap { $0.sides.map(\.place) }).sorted() {
            let place = file.places[index]
            if case .existing(let id) = targets[index] {
                guard accounts[id] != nil else { throw JournalError.unknownAccount(id) }
                guids[index] = id
            } else {
                guids[index] = place.path.isEmpty ? try unplacedAccount("Imbalance", nil, ids: ids) : resolve(place.path, place.type ?? .bank, place).guid
            }
        }

        // MARK: Entries
        var priced = Set(document.prices().map { "\($0.commodity.today.space)\n\($0.commodity.today.id)\n\($0.date.prefix(10))" })
        for entry in wanted {
            let guid = ids.guid(), sides = entry.sides.compactMap { side in guids[side.place].map { (guid: ids.guid(), account: $0, side: side) } }
            let currency = entry.currency ?? own
            document.postTransaction(
                guid: guid, date: entry.date, description: entry.text, splits: sides.map { (accountGuid: $0.account, value: $0.side.value, splitGuid: $0.guid) },
                currency: currency == own ? nil : currency, quantities: Dictionary(uniqueKeysWithValues: sides.compactMap { one in one.side.quantity.map { (one.guid, $0) } }))
            document.setDetails(guid, number: entry.number, notes: entry.notes, memos: Dictionary(uniqueKeysWithValues: sides.filter { !$0.side.memo.isEmpty }.map { ($0.guid, $0.side.memo) }), isTyped: true)
            for one in sides where one.side.state != "n" {
                document.setSplitReconcileState(transactionGuid: guid, splitGuid: one.guid, state: one.side.state, reconcileDate: one.side.state == "y" ? entry.date : nil)
            }
            for one in sides {
                // What shares were bought or sold for is a price.
                guard let count = one.side.quantity, let security = document.security(of: one.account), let price = Self.each(one.side.value, count) else { continue }
                let unit = CommodityRef(space: security.market, id: security.code), day = String(entry.date.prefix(10))
                guard priced.insert("\(unit.space)\n\(unit.id)\n\(day)").inserted else { continue }
                document.createPrice(guid: ids.guid(), commodity: unit, currency: .init(space: "CURRENCY", id: currency), date: entry.date, type: "last", value: price, source: "user:price")
            }
        }
        try save()
        return outcome
    }

    /// What one cost, to a millionth.
    private static func each(_ value: Money, _ count: Money) -> Money? {
        guard value.num != 0, count.num != 0 else { return nil }
        let top = Int128(value.num.magnitude) * Int128(count.denom) * 1_000_000, bottom = Int128(value.denom) * Int128(count.num.magnitude)
        return Int64(exactly: (top + bottom / 2) / bottom).flatMap { $0 == 0 ? nil : try? Money(num: $0, denom: 1_000_000).normalized() }
    }
}
