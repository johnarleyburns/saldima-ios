// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// A GnuCash `GncBillTerm` (desktop's "Billing Terms"): the real mechanism
/// an invoice or bill's `terms` reference uses to compute a due date (and
/// an early-payment discount deadline) from the date it's posted, instead
/// of requiring a manually entered due date. Confirmed against the real
/// engine source (`libgnucash/engine/gncBillTerm.c`/`.h`) and the real XML
/// backend (`libgnucash/backend/xml/gnc-bill-term-xml-v2.cpp`) rather than
/// guessed.
///
/// Shared across layers the same way `Recurrence`/`CommodityRef` are (see
/// `CommodityRef`'s own doc comment): `XMLBookDocument` parses/serializes
/// this type directly with no separate internal "Row" duplicate, since --
/// unlike `Customer`/`Vendor`/`Budget` -- it has no fields derived from a
/// join with other book data, and `BookStore` exposes it as-is.
///
/// `billterm:parent`/`billterm:child` (the real immutable-snapshot links
/// GnuCash's own UI writes when a term is attached to a posted invoice,
/// so later edits to the original term don't retroactively change
/// historical due dates) are deliberately not modeled as fields here --
/// implementing that snapshot mechanism is out of this task's scope. The
/// underlying `XNode` round trip still keeps them untouched on any real
/// file that already has them, matching this engine's "keep what we do
/// not model" invariant.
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
    /// The early-payment discount (`bt-days:discount`/`bt-prox:discount`):
    /// a `gnc_numeric`, real GnuCash's own ambiguous "absolute amount, not
    /// a flag of value-vs-percent" representation (the engine header's own
    /// comment on this field reads "??? huh?") -- preserved exactly as
    /// read, never reinterpreted.
    public let discount: Money
    /// Day of the month deciding which month `dueDays`/`discountDays`
    /// fall in (`bt-prox:cutoff-day`) -- only meaningful for `.proximo`;
    /// `nil` for `.days`.
    public let cutoffDay: Int?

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
        cutoffDay: Int? = nil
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
    }
}

/// The real `GncBillTermType` enum (`GNC_TERM_TYPE_DAYS`/
/// `GNC_TERM_TYPE_PROXIMO`, `gncBillTerm.h`). Not written as an explicit
/// XML field: real GnuCash infers it from which wrapper element
/// (`billterm:days` vs `billterm:proximo`) is present.
public enum BillTermType: String, Sendable, Hashable, Codable {
    case days
    case proximo
}

public enum BillTermDateError: Error, Equatable, Sendable {
    case invalidDate
}

/// The due date real GnuCash computes when posting an invoice/bill whose
/// `terms` reference `term` -- ported from `gncBillTermComputeDueDate`/
/// `compute_time`/`compute_monthyear` (`libgnucash/engine/gncBillTerm.c`),
/// not invented. `.days` is a flat day count added to `postingDate`.
/// `.proximo` first picks the due month: a cutoff `<= 0` is relative to
/// *postingDate's own month's* last day (e.g. `-3` in a 30-day month means
/// an effective cutoff of 27); if `postingDate`'s day is at or before that
/// cutoff the due month is next month, otherwise the month after next.
/// `dueDays` is then used as the day within that due month, clamped down
/// to the due month's last day if it's shorter.
///
/// Named `billTermDueDate` rather than a bare `dueDate` to avoid colliding
/// with `BookStore.postInvoice`'s existing `dueDate:` parameter at the one
/// real call site that needs both in scope together.
public func billTermDueDate(postingDate: String, term: BillTerm) throws -> String {
    try billTermDate(postingDate: postingDate, day: term.dueDays, term: term)
}

/// The early-payment discount deadline for `term`, computed the same way
/// as `billTermDueDate` but from `discountDays` instead of `dueDays`. Real
/// GnuCash's engine never defines a separate "discount date" function --
/// only `gncBillTermComputeDueDate` exists upstream, parametrized
/// internally over a generic `days`/day-of-month argument that it only
/// ever calls with the due fields. This function applies that same
/// documented algorithm to the discount fields instead, since nothing
/// about `compute_time`/`compute_monthyear` is specific to which pair of
/// fields it's given. Flagged here as a judgment call this task's brief
/// didn't fully resolve for me, not a verified-upstream function name.
public func billTermDiscountDate(postingDate: String, term: BillTerm) throws -> String {
    try billTermDate(postingDate: postingDate, day: term.discountDays, term: term)
}

private func billTermDate(postingDate: String, day: Int, term: BillTerm) throws -> String {
    switch term.type {
    case .days:
        do {
            return try addDays(postingDate, day)
        } catch {
            throw BillTermDateError.invalidDate
        }
    case .proximo:
        let posting = try parseYMD(postingDate)
        let resolved = proximoDate(from: posting, day: day, cutoff: term.cutoffDay ?? 0)
        return formatYMD(resolved)
    }
}

private struct YMD: Equatable {
    var y: Int
    var m: Int
    var d: Int
}

/// Ported from `compute_monthyear`/`compute_time`
/// (`libgnucash/engine/gncBillTerm.c`): picks the due month from the
/// posting date against `cutoff`, then clamps `day` to that month's last
/// day.
private func proximoDate(from posting: YMD, day: Int, cutoff: Int) -> YMD {
    var effectiveCutoff = cutoff
    if effectiveCutoff <= 0 {
        effectiveCutoff += daysInMonth(posting.y, posting.m)
    }
    var month = posting.m
    var year = posting.y
    if posting.d <= effectiveCutoff {
        month += 1
    } else {
        month += 2
    }
    if month > 12 {
        year += 1
        month -= 12
    }
    let resolvedDay = min(day, daysInMonth(year, month))
    return YMD(y: year, m: month, d: resolvedDay)
}

private func parseYMD(_ text: String) throws -> YMD {
    let chars = Array(text)
    guard chars.count == 10, chars[4] == "-", chars[7] == "-" else { throw BillTermDateError.invalidDate }
    func digits(_ range: Range<Int>) -> Int? {
        let slice = chars[range]
        guard slice.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(String(slice))
    }
    guard let y = digits(0..<4), let m = digits(5..<7), let d = digits(8..<10), m >= 1, m <= 12, d >= 1, d <= 31 else {
        throw BillTermDateError.invalidDate
    }
    return YMD(y: y, m: m, d: d)
}

private func formatYMD(_ parts: YMD) -> String {
    func pad(_ value: Int, _ width: Int) -> String {
        let text = String(value)
        return text.count < width ? String(repeating: "0", count: width - text.count) + text : text
    }
    return "\(pad(parts.y, 4))-\(pad(parts.m, 2))-\(pad(parts.d, 2))"
}
