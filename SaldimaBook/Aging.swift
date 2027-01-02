// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// What one customer, vendor or employee owes or is owed at the end of a day, by how late it is.
public struct AgingRow: Equatable, Sendable {
    public let partner: Partner
    public let ages: PartyReport.Ages
    public let total: Money
}

public enum AgingOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case name, total
    /// What is late for the longest time decides, and then the next age.
    case oldest

    public var id: Self { self }
}

extension BookStore {
    /// Who ever had an invoice or bill up to the day, each in the currency of its invoices. `showsSettled` keeps those who owe nothing, and
    /// without `showsInactive` nobody is there who was marked as no longer active, whatever is still open.
    public func aging(
        ofReceivables: Bool, on day: String, isAgedByPosting: Bool = false, order: AgingOrder = .name, isDescending: Bool = false, showsSettled: Bool = false, showsInactive: Bool = true, hasEdgesOfGnuCash: Bool = false
    ) throws -> [AgingRow] {
        let kinds: [BusinessKind] = ofReceivables ? [.invoice] : [.bill, .voucher]
        let documents = Dictionary(grouping: try documents().filter { $0.posted != nil && $0.transaction != nil && kinds.contains($0.kind) }, by: \.partner)
        var rows: [AgingRow] = []
        for partner in try kinds.flatMap({ try partners($0) }) where showsInactive || partner.fields.isActive {
            let own = (documents[partner.id] ?? []).filter { $0.currency == partner.currency }
            let ahead = try paidAhead(by: partner.id).filter { $0.currency == partner.currency }.map { (day: $0.day, amount: $0.amount) }
            guard own.contains(where: { $0.posted.map { $0.prefix(10) <= day } == true }) || ahead.contains(where: { $0.day.prefix(10) <= day }) else { continue }
            let ages = try Self.ages(own, ahead, until: day, byPosting: isAgedByPosting, hasEdgesOfGnuCash)
            let total = try ages.late.reduce(Money.add(ages.ahead, ages.notDue), Money.add).normalized()
            if !showsSettled, ([ages.ahead, ages.notDue] + ages.late).allSatisfy({ $0.num == 0 }) { continue }
            rows.append(.init(partner: partner, ages: ages, total: total))
        }
        func keys(_ row: AgingRow) -> [Money] {
            switch order {
            case .name: []
            case .total: [row.total]
            case .oldest: row.ages.late.reversed() + [row.ages.notDue, row.ages.ahead]
            }
        }
        return rows.sorted { one, other in
            for (left, right) in zip(keys(one), keys(other)) {
                if let gap = try? Money.subtract(left, right), gap.num != 0 { return (gap.num < 0) != isDescending }
            }
            let names = one.partner.fields.name.localizedCompare(other.partner.fields.name)
            if names == .orderedSame { return one.partner.id.rawValue < other.partner.id.rawValue }
            return names == (isDescending ? .orderedDescending : .orderedAscending)
        }
    }
}
