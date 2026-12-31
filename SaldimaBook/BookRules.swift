// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// All of it is kept where GnuCash 5.16 keeps it, and does what it did there with the same book.

/// Two settings of a book that change how its entries are kept.
public struct BookRules: Equatable, Sendable {
    /// Entries from longer ago than so many days are only to be read. 0 is never.
    public var lockDays: Int
    /// The number belongs to the side in the bank account and not to the whole entry.
    public var numbersSides: Bool

    public init(lockDays: Int = 0, numbersSides: Bool = false) { (self.lockDays, self.numbersSides) = (lockDays, numbersSides) }

    /// The first day that can still be changed. Nil when all can.
    public func firstOpenDay(on today: String) -> String? { lockDays > 0 ? try? addDays(today, -lockDays) : nil }
}

/// What an account should not have more or less of. With the signs of the book, so less is more for a debt.
public struct BalanceLimits: Equatable, Sendable {
    public enum Place: Equatable, Sendable { case above, below }

    public var higher: Money?
    public var lower: Money?
    /// Counts the accounts inside it too.
    public var includesInside: Bool

    public init(higher: Money? = nil, lower: Money? = nil, includesInside: Bool = false) { (self.higher, self.lower, self.includesInside) = (higher, lower, includesInside) }

    public var isEmpty: Bool { higher == nil && lower == nil }

    /// Right at a limit is still inside it. Two limits that leave nothing between them say nothing.
    public func place(of balance: Money) -> Place? {
        func isMore(_ one: Money, _ other: Money) -> Bool {
            let left = one.num.multipliedFullWidth(by: other.denom), right = other.num.multipliedFullWidth(by: one.denom)
            return left.high > right.high || left.high == right.high && left.low > right.low
        }
        if let higher, let lower, !isMore(higher, lower) { return nil }
        if let higher, isMore(balance, higher) { return .above }
        if let lower, isMore(lower, balance) { return .below }
        return nil
    }
}

extension BookStore {
    public func rules() throws -> BookRules {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.rules
    }

    public func setRules(_ rules: BookRules) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard rules != document.rules else { return }
        document.rules = rules
        try save()
    }

    public func balanceLimits() throws -> [Guid: BalanceLimits] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.balanceLimits()
    }
}
