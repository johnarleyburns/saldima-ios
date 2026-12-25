// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// Pure formatting backing the Invoices tab's missing `#inv-sub` summary
/// line and per-row subtitle (the approved mockup's `data-panel="invoices"`,
/// `renderInvoices()`). No SwiftUI/`Money`/`Date` dependency, so these are
/// testable on Linux; `InvoicesView` supplies an already-formatted amount
/// string (via `BookSession.formatted`) and the invoice's own ISO date
/// strings.
///
/// Counts and totals only "drafts" (`datePosted == nil`), not every invoice
/// -- the mockup's own demo data happens to be all drafts, but the real
/// phrase ("not yet posted") only makes sense restricted to drafts once
/// posted invoices exist too.
public func invoiceSummaryLine(draftCount: Int, draftTotalFormatted: String) -> String {
    guard draftCount > 0 else { return "No drafts" }
    let noun = draftCount == 1 ? "draft" : "drafts"
    return "\(draftCount) \(noun) \u{b7} \(draftTotalFormatted) not yet posted"
}

/// Matches the mockup's own `mmdd(iso)` helper
/// (`iso.slice(5,7)+"/"+iso.slice(8,10)`): the month and day out of an
/// ISO-ish `"YYYY-MM-DD..."` string, zero-padded, with no year. Returns an
/// empty string for input too short to contain a full date, rather than
/// trapping or guessing.
public func monthDaySlash(fromISODate iso: String) -> String {
    guard iso.count >= 10 else { return "" }
    let chars = Array(iso)
    let month = String(chars[5...6])
    let day = String(chars[8...9])
    return "\(month)/\(day)"
}

/// Matches the mockup's own row template: `client + ' · opened ' +
/// mmdd(opened)`, plus `' · due ' + mmdd(due)` once `dueISODate` is set --
/// `Invoice.dueDate` is `nil` for a draft (GnuCash's own due date doesn't
/// exist until posting computes it), so the `due` clause only ever shows
/// for a posted invoice with one.
public func invoiceRowSubtitle(client: String, openedISODate: String, dueISODate: String? = nil) -> String {
    var text = "\(client) \u{b7} opened \(monthDaySlash(fromISODate: openedISODate))"
    if let dueISODate, !dueISODate.isEmpty {
        text += " \u{b7} due \(monthDaySlash(fromISODate: dueISODate))"
    }
    return text
}
