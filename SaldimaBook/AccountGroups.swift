// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// What each of these does was found by letting GnuCash 5.16 do it.

/// New numbers for the accounts inside another: "1-010", "1-020".
public struct AccountNumbering: Equatable, Sendable {
    public static let intervals = 1...1000, widths = 1...9

    public let prefix: String
    public let interval: Int
    public let digits: Int
    public let count: Int

    /// Never narrower than the last number.
    public init(prefix: String, interval: Int, digits: Int, count: Int) {
        (self.prefix, self.count) = (prefix, count)
        self.interval = min(max(interval, Self.intervals.lowerBound), Self.intervals.upperBound)
        self.digits = min(max(digits, String(self.interval * max(count, 1)).count), Self.widths.upperBound)
    }

    /// The first one is 0.
    public func number(_ index: Int) -> String {
        let number = String((index + 1) * interval), full = String(repeating: "0", count: max(0, digits - number.count)) + number
        return prefix.isEmpty ? full : "\(prefix)-\(full)"
    }
}

/// What an account and all below it get. Nil leaves a thing as it is.
public struct PassedOn: Equatable, Sendable {
    public enum Color: Equatable, Sendable {
        case removed
        case given(AccountColor)
    }

    public var color: Color?
    /// Otherwise only accounts without a color get one.
    public var replacesColors: Bool
    public var isGroup: Bool?
    public var isHidden: Bool?

    public init(color: Color? = nil, replacesColors: Bool = false, isGroup: Bool? = nil, isHidden: Bool? = nil) {
        (self.color, self.replacesColors, self.isGroup, self.isHidden) = (color, replacesColors, isGroup, isHidden)
    }
}

extension Account {
    /// As GnuCash sorts them: by number, then by kind, then by name.
    static func sorted(_ accounts: [Account]) -> [Account] {
        let types = ["STOCK", "MUTUAL", "CASH", "ASSET", "RECEIVABLE", "CREDIT", "LIABILITY", "PAYABLE", "INCOME", "EXPENSE", "EQUITY", "BANK"]
        return accounts.map { (account: $0, rank: types.firstIndex(of: $0.accountType) ?? types.count, name: $0.name.lowercased()) }
            .sorted { ($0.account.code, $0.rank, $0.name, $0.account.name) < ($1.account.code, $1.rank, $1.name, $1.account.name) }
            .map(\.account)
    }
}

extension BookStore {
    public func accountColors() throws -> [Guid: AccountColor] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.accountColors()
    }

    /// Only the ones right inside it, not those further down.
    public func numberAccounts(inside guid: Guid, prefix: String, interval: Int, digits: Int) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        let children = Account.sorted(try details(ofAccount: guid).children)
        guard !children.isEmpty else { return }
        let numbers = AccountNumbering(prefix: prefix, interval: interval, digits: digits, count: children.count)
        for (index, child) in children.enumerated() { document.setCode(numbers.number(index), ofAccount: child.guid) }
        try save()
    }

    public func passOn(_ things: PassedOn, from guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        _ = try details(ofAccount: guid)
        let inside = Dictionary(grouping: document.accounts().filter { $0.parentGuid != nil }, by: \.parentGuid), colors = document.accountColors()
        var waiting = [guid], done: Set<Guid> = []
        while let next = waiting.popLast() {
            guard done.insert(next).inserted else { continue }
            waiting += inside[next, default: []].map(\.guid)
            document.setFlags(hidden: things.isHidden, placeholder: things.isGroup, ofAccount: next)
            if let color = things.color, things.replacesColors || colors[next] == nil {
                let new: AccountColor? = if case .given(let given) = color { given } else { nil }
                document.setColor(new, ofAccount: next)
            }
        }
        try save()
    }
}
