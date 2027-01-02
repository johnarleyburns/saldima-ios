// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Puts the entries of an `EntryFile` into the book, with the accounts that it does not have yet.
extension BookStore {
    private struct Target {
        let guid: Guid
        let type: String
    }

    /// What an entry says about one account on one day. An entry that is in the book already is known by it.
    private struct Mark: Hashable {
        let day: String, account: Guid, num: Int64, denom: Int64

        init(_ day: String, _ account: Guid, _ value: Money) {
            let value = value.normalized()
            (self.day, self.account, num, denom) = (day, account, value.num, value.denom)
        }
    }

    func planEntries(_ data: Data, _ choices: ListChoices, in document: XMLBookDocument, _ ids: any IDGenerator) throws -> (ListOutcome, [() -> Void]) {
        let own = document.currency()?.code ?? "USD"
        let file = try EntryFile(data, named: choices.fileName, dayFirst: choices.dayFirst, coins: Money.coins(of: own))
        var changes: [() -> Void] = [], shown: [ListOutcome.Place] = []
        let all = document.accounts(), root = all.first { $0.type == "ROOT" && $0.name != "Template Root" }?.guid
        let byId = Dictionary(all.map { ($0.guid, $0) }, uniquingKeysWith: { one, _ in one }), foreign = document.foreignAccounts()
        var paths: [Guid: String] = [:], byPath: [String: Guid] = [:], types: [Guid: String] = [:]
        for account in all where account.type != "ROOT" {
            var names = [account.name], next = account.parentGuid, seen: Set<Guid> = [account.guid]
            while let place = next, place != root, seen.insert(place).inserted, let above = byId[place] { (names, next) = ([above.name] + names, above.parentGuid) }
            guard next == root else { continue }
            let path = names.joined(separator: ":")
            (paths[account.guid], types[account.guid]) = (path, account.type)
            if byPath[path.lowercased()] == nil { byPath[path.lowercased()] = account.guid }
        }
        var securityOf: [Guid: (code: String, name: String)] = [:]
        for (guid, type) in types where type == "STOCK" || type == "MUTUAL" {
            if let security = document.security(of: guid) { securityOf[guid] = (security.code, security.name) }
        }
        let money: Set<String> = ["BANK", "CASH", "CREDIT", "ASSET", "LIABILITY"], listed = document.securities()

        // Where everything goes.
        func usable(_ guid: Guid) -> Bool { byId[guid]?.placeholder == false && byId[guid]?.hidden == false }
        func fits(_ type: String, _ kind: EntryFile.Kind) -> Bool {
            switch kind {
            case .income, .expense, .equity, .stock, .fund: kind.isShares ? type == "STOCK" || type == "MUTUAL" : type == kind.rawValue
            case .unknown: true
            default: money.contains(type)
            }
        }
        func known(_ place: EntryFile.Place) -> Guid? {
            if let chosen = choices.accounts[place.name], types[chosen] != nil { return chosen }
            guard !place.name.isEmpty else { return nil }
            if let security = place.security {
                return paths.keys.filter { guid in
                    securityOf[guid].map { $0.code.lowercased() == security.code.lowercased() || (!security.name.isEmpty && $0.name.lowercased() == security.name.lowercased()) } == true && usable(guid)
                }.min { paths[$0]! < paths[$1]! }
            }
            let name = place.name.lowercased()
            if let guid = byPath[name], usable(guid), fits(types[guid]!, place.kind) { return guid }
            guard !file.isList else { return nil }
            // "Auto:Fuel" is "Expenses:Auto:Fuel" here. Only when there is just one.
            let found = paths.filter { $0.value.lowercased().hasSuffix(":" + name) && usable($0.key) && fits(types[$0.key]!, place.kind) }
            return found.count == 1 ? found.first?.key : nil
        }
        var targets: [String: Target] = [:], madeIn: [Guid: Security] = [:]

        /// Makes an account and all above it that are not there.
        func make(_ path: [String], _ type: String) -> Guid? {
            var above = root, place = ""
            for (index, name) in path.enumerated() {
                place += (place.isEmpty ? "" : ":") + name
                let isLast = index == path.count - 1
                if let there = byPath[place.lowercased()], !isLast || usable(there) || byId[there] == nil {
                    above = there
                    continue
                }
                if let there = byPath[place.lowercased()], isLast {
                    // A group of that name only holds others, so the new one goes inside.
                    above = there
                    place += ":" + name
                }
                if let above, let over = types[above], !AccountType.can(type, standBelow: over) { return nil }
                let guid = ids.guid(), parent = above
                let kind = isLast || type != "STOCK" && type != "MUTUAL" ? type : "ASSET"
                (paths[guid], byPath[place.lowercased()], types[guid]) = (place, guid, kind)
                changes.append {
                    document.createAccount(guid: guid, name: name, type: kind, parentGuid: parent, code: "", description: "", hidden: false, placeholder: false, commodityGuid: nil)
                    document.keep(guid, in: own)
                }
                above = guid
            }
            return above
        }
        /// The one at the top that holds others, such as "Expenses".
        func top(_ kinds: [String]) -> String? {
            for kind in kinds {
                if let found = all.first(where: { one in one.type == kind && one.parentGuid == root && (one.placeholder || all.contains { $0.parentGuid == one.guid }) }) { return found.name }
            }
            return nil
        }
        func newPath(_ place: EntryFile.Place) -> (path: [String], type: String)? {
            let names = place.name.split(separator: ":").map(String.init)
            guard !names.isEmpty else { return nil }
            if file.isList {
                // The nearest account above says what it is.
                for count in stride(from: names.count - 1, to: 0, by: -1) {
                    if let above = byPath[names.prefix(count).joined(separator: ":").lowercased()], let type = types[above], !["RECEIVABLE", "PAYABLE", "STOCK", "MUTUAL", "TRADING"].contains(type) {
                        return (names, type)
                    }
                }
                return nil
            }
            if let inside = place.inside, let above = targets[inside].flatMap({ paths[$0.guid] }) {
                let name = place.security.map { $0.name.isEmpty ? $0.code : $0.name } ?? names.last!
                return (above.split(separator: ":").map(String.init) + [name.replacing(":", with: " ")], place.kind.rawValue)
            }
            let above: String? = switch place.kind {
            case .income: top(["INCOME"])
            case .expense: top(["EXPENSE"])
            case .equity: top(["EQUITY"])
            case .card, .liability: top(["LIABILITY", "CREDIT"])
            default: top(["ASSET"])
            }
            let type = place.kind == .unknown ? "ASSET" : place.kind.rawValue
            return ((above.map { [$0] } ?? []) + names, type)
        }
        // Accounts first, because shares go inside them.
        for place in file.places.sorted(by: { ($0.inside == nil ? 0 : 1) < ($1.inside == nil ? 0 : 1) }) {
            if let guid = known(place) {
                targets[place.name] = Target(guid: guid, type: types[guid]!)
                shown.append(.init(name: place.name, account: guid, newPath: nil))
                continue
            }
            guard let (path, type) = newPath(place), let guid = make(path, type) else {
                shown.append(.init(name: place.name, account: nil, newPath: nil))
                continue
            }
            if let security = place.security {
                let there = listed.first { $0.ref.id.lowercased() == security.code.lowercased() || (!security.name.isEmpty && $0.name.lowercased() == security.name.lowercased()) }
                let unit = Security(market: there?.ref.space ?? "OTHER", code: there?.ref.id ?? security.code, name: there?.name ?? security.name, isFund: type == "MUTUAL")
                madeIn[guid] = unit
                changes.append { document.keep(guid, in: unit) }
            }
            targets[place.name] = Target(guid: guid, type: type)
            shown.append(.init(name: place.name, account: nil, newPath: paths[guid]))
        }
        // Entries without a category wait where GnuCash puts them, too.
        var unplaced: Target?
        func nowhere() -> Target {
            if let unplaced { return unplaced }
            let name = "Imbalance-" + own
            let guid = byPath[name.lowercased()] ?? make([name], "BANK")!
            let target = Target(guid: guid, type: "BANK")
            unplaced = target
            return target
        }

        // What is there already.
        var there: [Mark: Int] = [:], held: [Guid: Money] = [:], idsThere: Set<String> = []
        let stored = try transactions(), days = Set(file.entries.map(\.day)), last = days.max() ?? ""
        for transaction in stored {
            idsThere.insert(transaction.guid.rawValue)
            let day = String(transaction.date.prefix(10))
            if days.contains(day) { for side in transaction.splits where side.quantity?.num != 0 || side.value.num != 0 { there[Mark(day, side.accountGuid, side.quantity ?? side.value), default: 0] += 1 } }
        }
        let shareAccounts = Set(targets.values.filter { $0.type == "STOCK" || $0.type == "MUTUAL" }.map(\.guid))
        var before = stored.filter { !$0.voided && $0.date.prefix(10) <= last && $0.splits.contains { shareAccounts.contains($0.accountGuid) } }.sorted { $0.date.prefix(10) < $1.date.prefix(10) }[...]
        func hold(_ account: Guid, _ count: Money) { held[account] = (try? Money.add(held[account] ?? .zero, count)) ?? held[account] }

        var rows: [ListOutcome.Row] = [], prices: [(place: Guid, day: String, value: Money, currency: String)] = []
        for entry in file.entries {
            while let next = before.first, next.date.prefix(10) <= entry.day {
                for side in next.splits where shareAccounts.contains(side.accountGuid) { hold(side.accountGuid, side.quantity ?? side.value) }
                before.removeFirst()
            }
            let currency = entry.currency ?? own, coins = Money.coins(of: currency)
            func add(_ note: String, _ fate: ListOutcome.Row.Fate) { rows.append(.init(title: [entry.day, entry.text].filter { !$0.isEmpty }.joined(separator: "  "), note: note, fate: fate)) }
            if let problem = entry.problem {
                add(problem, .unusable)
                continue
            }
            if entry.isVoided {
                add(say("Voided"), .unusable)
                continue
            }
            if let id = entry.id, idsThere.contains(id) {
                add(Self.note(entry, coins), .same)
                continue
            }
            var sides: [(target: Target, side: EntryFile.Side, count: Money?)] = [], problem: String?
            for side in entry.sides {
                guard let target = targets[side.place] ?? (side.place.isEmpty ? nowhere() : nil) else {
                    problem = side.place + ": " + say("Choose an account.")
                    break
                }
                let isShares = target.type == "STOCK" || target.type == "MUTUAL", unit = foreign[target.guid]?.code ?? own
                var count = side.count
                if let ratio = side.ratio {
                    // As many more as there are for each one that is there.
                    let now = held[target.guid] ?? .zero
                    guard now.num != 0, let all = EntryFile.times(now, ratio, coins: 1_000_000), let more = try? Money.subtract(all, now), more.num != 0 else {
                        problem = say("There were no shares on that day.")
                        break
                    }
                    count = more
                }
                if isShares, count == nil {
                    problem = say("Enter how many shares.")
                    break
                }
                if !isShares, unit != currency, count == nil || !file.isList {
                    problem = say("\"\(paths[target.guid] ?? side.place)\" is in another currency. That is not possible here yet.")
                    break
                }
                sides.append((target, side, isShares || unit != currency ? count : nil))
            }
            let total = EntryFile.sum(sides.map(\.side.value))
            if problem == nil, total.num != 0 { problem = say("The two sides are not the same amount.") }
            if problem == nil, sides.isEmpty || sides.allSatisfy({ $0.side.value.num == 0 && ($0.count ?? .zero).num == 0 }) { problem = say("That is not an amount.") }
            if let problem {
                add(problem, .unusable)
                continue
            }
            // The side of an account that the book has: cash before categories.
            if let main = sides.first(where: { byId[$0.target.guid] != nil && $0.target.type != "INCOME" && $0.target.type != "EXPENSE" }) {
                let mark = Mark(entry.day, main.target.guid, main.count ?? main.side.value)
                if let count = there[mark], count > 0 {
                    there[mark] = count - 1
                    add(Self.note(entry, coins), .same)
                    continue
                }
            }
            for one in sides where shareAccounts.contains(one.target.guid) { hold(one.target.guid, one.count ?? .zero) }
            add(Self.note(entry, coins), .new)
            if let price = entry.price, let target = targets[price.place] { prices.append((target.guid, entry.day, price.value, currency)) }
            let guid = entry.id.flatMap(Guid.init) ?? ids.guid(), made = sides.map { (id: ids.guid(), one: $0) }
            changes.append {
                document.postTransaction(
                    guid: guid, date: entry.day, description: entry.text, splits: made.map { ($0.one.target.guid, $0.one.side.value, $0.id) }, currency: currency,
                    quantities: Dictionary(uniqueKeysWithValues: made.compactMap { one in one.one.count.map { (one.id, $0) } }))
                document.setDetails(
                    guid, number: entry.number, notes: entry.notes,
                    memos: Dictionary(uniqueKeysWithValues: made.filter { !$0.one.side.memo.isEmpty }.map { ($0.id, $0.one.side.memo) }), isTyped: true)
                for side in made where side.one.side.state != "n" {
                    document.setSplitReconcileState(transactionGuid: guid, splitGuid: side.id, state: side.one.side.state, reconcileDate: side.one.side.state == "y" ? entry.day : nil)
                }
            }
        }
        // Accounts that only entries needed which are not taken stay out of the book.
        guard rows.contains(where: { $0.fate == .new }) else {
            return (.init(rows: rows, asksForDates: file.hasUnclearDates, asksForUnit: false, places: shown), [])
        }
        changes.append {
            // One price for a day, unless the book has one.
            var known = Set(document.prices().map { [$0.commodity.space, $0.commodity.id, String($0.date.prefix(10))] })
            for price in prices {
                guard let unit = madeIn[price.place]?.ref ?? document.security(of: price.place)?.ref, known.insert([unit.space, unit.id, price.day]).inserted else { continue }
                document.createPrice(
                    guid: ids.guid(), commodity: unit, currency: .init(space: "CURRENCY", id: price.currency), date: price.day, type: "transaction", value: price.value,
                    source: "user:stock-transaction")
            }
            if document.usesTrading { try? document.balanceTrading(inAll: true) }
        }
        return (.init(rows: rows, asksForDates: file.hasUnclearDates, asksForUnit: false, places: shown), changes)
    }

    /// "Checking -100, Groceries 60, Household 40"
    private static func note(_ entry: EntryFile.Entry, _ coins: Int64) -> String {
        entry.sides.map { side in
            let name = side.place.split(separator: ":").last.map(String.init) ?? say("Without a category")
            guard side.value.num != 0 || side.count != nil else { return name }
            return name + " " + Csv.number(side.value.num == 0 ? side.count ?? .zero : side.value, coins: side.value.num == 0 ? 1 : coins)
        }.joined(separator: ", ")
    }
}
