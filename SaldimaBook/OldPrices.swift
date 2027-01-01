// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Which old prices go.
public struct OldPrices: Equatable, Sendable {
    public enum Keep: String, CaseIterable, Sendable { case none, lastOfWeek, lastOfMonth, lastOfQuarter, lastOfYear }

    /// This day goes, too.
    public var to: String
    /// Nil for all.
    public var unit: CommodityRef?
    public var keep: Keep
    /// Also what somebody typed in by hand.
    public var alsoTyped: Bool

    public init(to: String, unit: CommodityRef? = nil, keep: Keep = .none, alsoTyped: Bool = false) { (self.to, self.unit, self.keep, self.alsoTyped) = (to, unit, keep, alsoTyped) }

    /// The part of the calendar that a day is in.
    private func period(_ day: String) -> String {
        let month = Int(day.dropFirst(5).prefix(2)) ?? 1
        switch keep {
        case .none: return ""
        // A week begins on Monday, as January 1, 1900 was one.
        case .lastOfWeek: return String(((try? daysBetween("1900-01-01", day)) ?? 0) / 7)
        case .lastOfMonth: return String(day.prefix(7))
        case .lastOfQuarter: return day.prefix(4) + "/" + String((month - 1) / 3)
        case .lastOfYear: return String(day.prefix(4))
        }
    }

    func picked(from prices: [Price]) -> [Guid] {
        let old = prices.filter { $0.date.prefix(10) <= to && (unit == nil || $0.commodity == unit) && (alsoTyped || $0.source != "user:price-editor") }
        guard keep != .none else { return old.map(\.guid) }
        // The last one of a period stays, whoever wrote it.
        func key(_ price: Price) -> String { [price.commodity.space, price.commodity.id, price.currency.id, period(String(price.date.prefix(10)))].joined(separator: "|") }
        var last: [String: String] = [:]
        for price in prices { last[key(price)] = max(last[key(price)] ?? "", price.date) }
        return old.filter { last[key($0)] != $0.date }.map(\.guid)
    }
}

extension BookStore {
    public func count(_ old: OldPrices) throws -> Int { old.picked(from: try prices()).count }

    @discardableResult
    public func delete(_ old: OldPrices) throws -> Int {
        guard let document else { throw BookStoreError.cannotOpen }
        let gone = old.picked(from: try prices())
        guard !gone.isEmpty else { return 0 }
        gone.forEach(document.deletePrice)
        try save()
        return gone.count
    }
}
