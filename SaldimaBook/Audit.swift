// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Something in a book that adds up, and still looks wrong. Nobody but the owner of the book can know whether it is.
public struct AuditFinding: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable, Codable {
        /// A side lies in "Imbalance" or "Orphan".
        case unplaced
        /// There is less than nothing in a bank account.
        case belowZero = "below_zero"
        /// The same twice within a few days.
        case twice
        /// What comes every month did not come in this one.
        case missing
        /// The same shop is nearly always somewhere else.
        case misplaced
        /// Paid by a business, and probably not for it.
        case personal
        /// Much more than usual.
        case unusual
        case future
        /// Older than the last statement that was reconciled, and not on it.
        case leftOver = "left_over"
        case notReconciled = "not_reconciled"
    }

    public let kind: Kind
    public var transaction: Guid?
    /// The side that it is about.
    public var split: Guid?
    public var account: Guid?
    /// Where the side belongs, going by the other entries of the book.
    public var better: Guid?
    /// The one that is the same.
    public var other: Guid?
    /// `YYYY-MM-DD`. The first of a month for what is missing. Nil when it never was.
    public var day: String?
    public var words = ""
    /// More than zero, but for an account that is below it.
    public var amount: Money?
    public var usual: Money?
    /// How many entries it is about, when it is more than the one.
    public var count = 1

    /// Stays the same as long as it is about the same thing.
    public var key: String {
        switch kind {
        case .missing: [kind.rawValue, account?.description ?? "", String(day?.prefix(7) ?? ""), words.lowercased()].joined(separator: "|")
        case .belowZero, .notReconciled: [kind.rawValue, account?.description ?? "", day ?? ""].joined(separator: "|")
        // A shop is private or not, whenever it comes again.
        case .personal where split == nil: [kind.rawValue, account?.description ?? "", words.lowercased()].joined(separator: "|")
        default: [kind.rawValue, transaction?.description ?? "", split?.description ?? ""].joined(separator: "|")
        }
    }
}

/// Looks through every entry. It works on what is in the book alone, and the same book always gives the same answer.
struct BookAudit {
    struct Account {
        let type: String
        let isUnplaced: Bool
    }

    /// An entry between one account and one category.
    private struct Plain {
        let place: Int
        let category: StoredSplit
        let day: Int
        var size: Money { category.value.num < 0 ? category.value.negated() : category.value }
    }

    private struct Name: Hashable {
        let words: String
        /// Money back from a shop is another thing than money for it.
        let isIn: Bool
    }

    /// The newest first.
    let transactions: [StoredTransaction]
    let accounts: [Guid: Account]
    let numbers: (Guid) -> String
    /// `YYYY-MM-DD`
    let today: String
    /// In the books of a business, what is private should not count as its expense.
    var isBusiness = false

    func run() throws -> [AuditFinding] {
        let live = transactions.filter { !$0.voided }
        var names: [String: String] = [:]
        func words(_ text: String) -> String {
            if let known = names[text] { return known }
            // "Zelle 48213" and "Zelle 48377" are the same.
            let plain = Finding.plain(text).split { $0.isWhitespace || $0 == "#" || $0 == "*" }.filter { !$0.contains(where: \.isNumber) }.joined(separator: " ")
            names[text] = plain
            return plain
        }
        var groups: [Name: [Plain]] = [:]
        for (place, one) in live.enumerated() where one.splits.count == 2 {
            let categories = one.splits.filter { ["INCOME", "EXPENSE"].contains(accounts[$0.accountGuid]?.type) }
            let name = words(one.description)
            guard categories.count == 1, let category = categories.first, category.value.num != 0, !name.isEmpty, let day = Self.number(one.date) else { continue }
            groups[Name(words: name, isIn: category.value.num < 0), default: []].append(Plain(place: place, category: category, day: day))
        }

        var found = unplaced(live, groups, words) + belowZero(live)
        found += try twice(live, words)
        // In the order of names, so that it is always the same.
        let sorted = groups.filter { $0.value.count >= 6 }.sorted { ($0.key.words, $0.key.isIn ? 1 : 0) < ($1.key.words, $1.key.isIn ? 1 : 0) }.map(\.value)
        found += sorted.flatMap { missing($0, live) } + sorted.flatMap { misplaced($0, live) }
        found += try sorted.flatMap { try unusual($0, live) }
        if isBusiness { found += try personal(live, words) }
        found += future(live) + reconciling(live)
        let order = Dictionary(uniqueKeysWithValues: AuditFinding.Kind.allCases.enumerated().map { ($1, $0) })
        return found.enumerated().sorted { one, two in
            let places = (order[one.element.kind] ?? 0, order[two.element.kind] ?? 0)
            if places.0 != places.1 { return places.0 < places.1 }
            let days = (one.element.day ?? "", two.element.day ?? "")
            return days.0 == days.1 ? one.offset < two.offset : days.0 > days.1
        }.map(\.element)
    }

    private static func number(_ day: String) -> Int? {
        let parts = day.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        // Days since some day long ago, in the calendar that every book is in.
        let (year, month) = parts[1] > 2 ? (parts[0], parts[1] - 3) : (parts[0] - 1, parts[1] + 9)
        return 365 * year + year / 4 - year / 100 + year / 400 + (153 * month + 2) / 5 + parts[2]
    }

    private func finding(_ kind: AuditFinding.Kind, _ one: StoredTransaction, _ split: StoredSplit) -> AuditFinding {
        AuditFinding(kind: kind, transaction: one.guid, split: split.guid, account: split.accountGuid, day: String(one.date.prefix(10)), words: one.description, amount: Self.size(split.value))
    }

    private static func size(_ money: Money) -> Money { money.num < 0 ? money.negated() : money }

    /// Where most of them are, if that is clear.
    private static func usual(_ group: [Plain], atLeast share: Int) -> Guid? {
        let counts = Dictionary(grouping: group, by: \.category.accountGuid).mapValues(\.count)
        guard let most = counts.max(by: { ($0.value, $0.key.description) < ($1.value, $1.key.description) }), most.value * 100 >= group.count * share else { return nil }
        return most.key
    }

    private func unplaced(_ live: [StoredTransaction], _ groups: [Name: [Plain]], _ words: (String) -> String) -> [AuditFinding] {
        live.flatMap { one in
            one.splits.filter { accounts[$0.accountGuid]?.isUnplaced == true && $0.value.num != 0 }.map { split in
                var found = finding(.unplaced, one, split)
                let group = groups[Name(words: words(one.description), isIn: split.value.num < 0)] ?? []
                found.better = group.count >= 2 ? Self.usual(group, atLeast: 67) : nil
                return found
            }
        }
    }

    private func belowZero(_ live: [StoredTransaction]) -> [AuditFinding] {
        var sums: [Guid: Money] = [:]
        for one in live where one.date.prefix(10) <= today {
            for split in one.splits where ["BANK", "CASH"].contains(accounts[split.accountGuid]?.type) && accounts[split.accountGuid]?.isUnplaced == false {
                sums[split.accountGuid] = try? Money.add(sums[split.accountGuid] ?? .zero, split.quantity ?? split.value)
            }
        }
        return sums.filter { $0.value.num < 0 }.sorted { $0.key.description < $1.key.description }.map { AuditFinding(kind: .belowZero, account: $0.key, amount: $0.value) }
    }

    private func twice(_ live: [StoredTransaction], _ words: (String) -> String) throws -> [AuditFinding] {
        struct Same: Hashable {
            let account: Guid
            let amount: Money
            let words: String
        }
        struct Place: Hashable {
            let account: Guid
            let words: String
        }
        var groups: [Same: [(one: StoredTransaction, split: StoredSplit, day: Int)]] = [:], days: [Place: (count: Int, first: Int, last: Int)] = [:]
        for one in live {
            guard let day = Self.number(one.date) else { continue }
            let text = words(one.description)
            guard !text.isEmpty else { continue }
            for split in one.splits where ["BANK", "CASH", "CREDIT"].contains(accounts[split.accountGuid]?.type) && accounts[split.accountGuid]?.isUnplaced == false && split.value.num != 0 {
                groups[Same(account: split.accountGuid, amount: split.value.normalized(), words: text), default: []].append((one, split, day))
                let place = Place(account: split.accountGuid, words: text), old = days[place] ?? (0, day, day)
                days[place] = (old.count + 1, min(old.first, day), max(old.last, day))
            }
        }
        var found: [AuditFinding] = []
        for (same, group) in groups where group.count > 1 {
            // What a shop sells every day is often sold twice for the same amount.
            if let all = days[Place(account: same.account, words: same.words)], all.count >= 10, all.count * 2 > all.last - all.first { continue }
            // The newest is the first, and the one that is too many.
            let pairs = zip(group, group.dropFirst()).filter { $0.day - $1.day <= 3 && $0.one.guid != $1.one.guid }
            // A bus ticket every day is a habit.
            guard !pairs.isEmpty, group.count < 6 || pairs.count * 4 <= group.count else { continue }
            for (new, old) in pairs {
                // The bank had both.
                if ["c", "y"].contains(new.split.reconcileState), ["c", "y"].contains(old.split.reconcileState) { continue }
                let checks = (numbers(new.one.guid), numbers(old.one.guid))
                if !checks.0.isEmpty, !checks.1.isEmpty, checks.0 != checks.1 { continue }
                // The one that the bank has is the right one.
                let extra = ["c", "y"].contains(new.split.reconcileState) ? old : new, right = extra.one.guid == new.one.guid ? old : new
                var one = finding(.twice, extra.one, extra.split)
                one.other = right.one.guid
                found.append(one)
            }
        }
        return found.sorted { $0.key < $1.key }
    }

    private static func month(_ day: String) -> Int? {
        let parts = day.prefix(7).split(separator: "-").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 12 + parts[1] - 1 : nil
    }

    private func missing(_ group: [Plain], _ live: [StoredTransaction]) -> [AuditFinding] {
        let months = Set(group.compactMap { Self.month(live[$0.place].date) })
        guard let first = months.min(), let last = months.max(), let now = Self.month(today), months.count >= 5, group.count * 4 <= months.count * 5 else { return [] }
        // What ended long ago has ended. What was due this month may still come.
        let days = group.compactMap { Int(live[$0.place].date.prefix(10).suffix(2)) }.sorted(), due = days[days.count / 2]
        let isDue = (Int(today.suffix(2)) ?? 0) >= due + 10
        let end = last >= now - 3 ? max(last, isDue ? now : now - 1) : last
        let gaps = (first...end).filter { !months.contains($0) }
        guard !gaps.isEmpty, gaps.count * 5 <= end - first + 1, let newest = group.first else { return [] }
        let sizes = group.map(\.size).sorted { Self.isLess($0, $1) }
        return gaps.map { month in
            let text = "\(String(repeating: "0", count: max(0, 4 - "\(month / 12)".count)))\(month / 12)-\(month % 12 < 9 ? "0" : "")\(month % 12 + 1)-01"
            return AuditFinding(kind: .missing, account: newest.category.accountGuid, day: text, words: live[newest.place].description, usual: sizes[sizes.count / 2])
        }
    }

    private static func isLess(_ one: Money, _ two: Money) -> Bool { ((try? Money.add(one, two.negated()))?.num ?? 0) < 0 }

    private func misplaced(_ group: [Plain], _ live: [StoredTransaction]) -> [AuditFinding] {
        guard let usual = Self.usual(group, atLeast: 85) else { return [] }
        return group.filter { $0.category.accountGuid != usual }.map { one in
            var found = finding(.misplaced, live[one.place], one.category)
            found.better = usual
            return found
        }
    }

    private func unusual(_ group: [Plain], _ live: [StoredTransaction]) throws -> [AuditFinding] {
        let sizes = group.map(\.size).sorted { Self.isLess($0, $1) }, middle = sizes[sizes.count / 2]
        let limit = try Money.multiply(middle, Money(num: 4, denom: 1))
        let large = group.filter { Self.isLess(limit, $0.size) }
        // Where many are, it is a shop for small and for large things.
        guard large.count * 10 <= group.count + 4 else { return [] }
        return large.map { one in
            var found = finding(.unusual, live[one.place], one.category)
            found.usual = middle
            return found
        }
    }

    /// What was once taken as the owner's own money is that again. And some shops sell hardly anything that a business needs.
    private func personal(_ live: [StoredTransaction], _ words: (String) -> String) throws -> [AuditFinding] {
        func type(_ id: Guid) -> String { accounts[id]?.type ?? "" }
        struct Shop: Hashable {
            let words: String
            let account: Guid
        }
        var drawn: [String: [Guid]] = [:], spent: [Shop: [(one: StoredTransaction, split: StoredSplit)]] = [:], expenses: [String: Int] = [:]
        for one in live {
            let text = words(one.description)
            guard !text.isEmpty else { continue }
            for split in one.splits where split.value.num > 0 {
                if type(split.accountGuid) == "EQUITY", one.splits.count == 2, accounts[split.accountGuid]?.isUnplaced == false { drawn[text, default: []].append(split.accountGuid) }
                if type(split.accountGuid) == "EXPENSE" {
                    spent[Shop(words: text, account: split.accountGuid), default: []].append((one, split))
                    expenses[text, default: 0] += 1
                }
            }
        }
        var found: [AuditFinding] = []
        for (shop, entries) in spent.sorted(by: { ($0.key.words, $0.key.account.description) < ($1.key.words, $1.key.account.description) }) {
            if let own = drawn[shop.words], own.count >= expenses[shop.words] ?? 0 {
                for (one, split) in entries {
                    var finding = finding(.personal, one, split)
                    // By name, so that the same book gives the same answer.
                    finding.better = Dictionary(grouping: own, by: \.self).max { ($0.value.count, $0.key.description) < ($1.value.count, $1.key.description) }?.key
                    found.append(finding)
                }
            } else if PrivateShops.has(shop.words), let newest = entries.first {
                var finding = finding(.personal, newest.one, newest.split)
                (finding.split, finding.count) = (nil, entries.count)
                finding.amount = try entries.reduce(.zero) { try Money.add($0, $1.split.value) }
                found.append(finding)
            }
        }
        return found
    }

    private func future(_ live: [StoredTransaction]) -> [AuditFinding] {
        guard let now = Self.number(today) else { return [] }
        return live.compactMap { one in
            guard let day = Self.number(one.date), day > now + 31, let split = one.splits.first else { return nil }
            return finding(.future, one, split)
        }
    }

    private func reconciling(_ live: [StoredTransaction]) -> [AuditFinding] {
        var found: [AuditFinding] = [], last: [Guid: (day: Int, text: String)] = [:], newest: [Guid: Int] = [:], counts: [Guid: Int] = [:]
        func isOne(_ split: StoredSplit) -> Bool { ["BANK", "CREDIT"].contains(accounts[split.accountGuid]?.type) && accounts[split.accountGuid]?.isUnplaced == false }
        guard let now = Self.number(today) else { return [] }
        for one in live {
            guard let day = Self.number(one.date) else { continue }
            for split in one.splits where isOne(split) {
                counts[split.accountGuid, default: 0] += 1
                if day <= now { newest[split.accountGuid] = max(newest[split.accountGuid] ?? 0, day) }
                // The day of the statement, or the last entry on it when that is later than it can be.
                guard split.reconcileState == "y", day > last[split.accountGuid]?.day ?? 0 else { continue }
                last[split.accountGuid] = (day, String(one.date.prefix(10)))
            }
        }
        for (account, day) in newest.sorted(by: { $0.key.description < $1.key.description }) where day > now - 400 && (counts[account] ?? 0) >= 10 && day - (last[account]?.day ?? 0) > 62 {
            found.append(AuditFinding(kind: .notReconciled, account: account, day: last[account]?.text))
        }
        for one in live {
            guard let day = Self.number(one.date) else { continue }
            for split in one.splits where isOne(split) && split.reconcileState != "y" && split.value.num != 0 {
                if let end = last[split.accountGuid]?.day, day < end - 45 { found.append(finding(.leftOver, one, split)) }
            }
        }
        return found
    }
}

extension BookStore {
    /// What looks wrong in the book, the most important first. `isUnplaced` knows the accounts for what nobody placed.
    public func audit(today: String, isBusiness: Bool = false, isUnplaced: @Sendable (String) -> Bool) throws -> [AuditFinding] {
        guard let document else { throw BookStoreError.cannotOpen }
        let accounts = Dictionary(document.accounts().map { ($0.guid, BookAudit.Account(type: $0.type, isUnplaced: isUnplaced($0.name))) }) { one, _ in one }
        return try BookAudit(transactions: transactions(), accounts: accounts, numbers: { document.numberAndNotes(of: $0).number }, today: today, isBusiness: isBusiness).run()
    }

    /// Puts sides of entries into other accounts, all with one save. Amounts stay as they are.
    public func move(_ sides: [(transaction: Guid, split: Guid, account: Guid)]) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        let known = Set(document.accounts().map(\.guid))
        var changes: [(StoredTransaction, [SplitChange])] = []
        let all = Dictionary(try transactions().map { ($0.guid, $0) }) { one, _ in one }
        for (id, sides) in Dictionary(grouping: sides, by: \.transaction) {
            guard let one = all[id] else { throw JournalError.unknownTransaction(id) }
            guard !one.voided, document.readOnlyReason(of: id) == nil else { throw JournalError.readOnly(id) }
            changes.append((one, try sides.map { side in
                guard known.contains(side.account) else { throw JournalError.unknownAccount(side.account) }
                guard let split = one.splits.first(where: { $0.guid == side.split }) else { throw JournalError.unknownSplit(side.split) }
                return SplitChange(guid: side.split, accountGuid: side.account, value: split.value)
            }))
        }
        for (one, splits) in changes { document.changeTransaction(one.guid, date: one.date, description: one.description, splits: splits) }
        try save()
    }
}
