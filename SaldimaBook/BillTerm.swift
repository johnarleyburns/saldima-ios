// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// When an invoice or a bill is to be paid: GnuCash's billing terms.
///
/// A posted invoice has a hidden copy of its own, so that a change does not move its due day.
public struct BillTerm: Sendable, Hashable, Identifiable {
    public let guid: Guid
    public let name: String
    public let description: String
    public let refcount: Int
    public let invisible: Bool
    public let type: BillTermType
    /// `.days`: a flat day count added to the posting date
    /// (`bt-days:due-days`). `.proximo`: the calendar day of the due
    /// month (`bt-prox:due-day`), clamped to that month's last day.
    public let dueDays: Int
    /// `.days`: a flat day count added to the posting date
    /// (`bt-days:disc-days`). `.proximo`: the calendar day of the
    /// discount month (`bt-prox:disc-day`), clamped to that month's last
    /// day.
    public let discountDays: Int
    /// What is taken off for paying early, as it stands in the file.
    public let discount: Money
    /// Day of the month deciding which month `dueDays`/`discountDays`
    /// fall in (`bt-prox:cutoff-day`) -- only meaningful for `.proximo`;
    /// `nil` for `.days`.
    public let cutoffDay: Int?
    /// Set on a hidden copy: the terms it was made from.
    public let parent: Guid?

    public var id: Guid { guid }

    public init(
        guid: Guid,
        name: String,
        description: String = "",
        refcount: Int = 0,
        invisible: Bool = false,
        type: BillTermType,
        dueDays: Int,
        discountDays: Int = 0,
        discount: Money = .zero,
        cutoffDay: Int? = nil, parent: Guid? = nil
    ) {
        self.guid = guid
        self.name = name
        self.description = description
        self.refcount = refcount
        self.invisible = invisible
        self.type = type
        self.dueDays = dueDays
        self.discountDays = discountDays
        self.discount = discount
        self.cutoffDay = cutoffDay
        self.parent = parent
    }

    /// Asks for the same.
    func isSame(as other: BillTerm) -> Bool {
        (type, dueDays, discountDays, cutoffDay ?? 0) == (other.type, other.dueDays, other.discountDays, other.cutoffDay ?? 0)
            && discount.normalized() == other.discount.normalized()
    }
}

/// In the file it is the element that is there: `billterm:days` or `billterm:proximo`.
public enum BillTermType: String, Sendable, Hashable, Codable {
    /// So many days after the invoice.
    case days
    /// On a day of the next month, or of the one after for what is posted late in the month.
    case proximo
}

public enum BillTermDateError: Error, Equatable, Sendable {
    case invalidDate
}

/// The last day to pay. `Fixtures/answers/due-days.json` has what GnuCash answers.
public func billTermDueDate(postingDate: String, term: BillTerm) throws -> String {
    try day(term.dueDays, after: postingDate, term)
}

/// The last day to pay less.
public func billTermDiscountDate(postingDate: String, term: BillTerm) throws -> String {
    try day(term.discountDays, after: postingDate, term)
}

private func day(_ count: Int, after posted: String, _ term: BillTerm) throws -> String {
    let parts = posted.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, (1...12).contains(parts[1]), (1...daysInMonth(parts[0], parts[1])).contains(parts[2]) else {
        throw BillTermDateError.invalidDate
    }
    if term.type == .days { return try addDays(posted, count) }
    // Zero or less counts from the end of the month: with -3, its last three days are late.
    let cutoff = term.cutoffDay ?? 0
    let lastInTime = cutoff > 0 ? cutoff : daysInMonth(parts[0], parts[1]) + cutoff
    let months = parts[0] * 12 + parts[1] - 1 + (parts[2] > lastInTime ? 2 : 1)
    let (year, month) = (months / 12, months % 12 + 1)
    return try addDays("\(padded(year, 4))-\(padded(month, 2))-01", min(count, daysInMonth(year, month)) - 1)
}

private func padded(_ number: Int, _ width: Int) -> Substring {
    ("0000" + String(number)).suffix(width)
}
