// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

// The Invoices tab is missing the approved mockup's `#inv-sub` summary line
// (data-panel="invoices" line 729, populated by the mockup's own
// `renderInvoices()`: "N drafts · $X not yet posted") and each row's
// "Client · opened MM/DD" subtitle (the mockup's `renderInvoices()` row
// template). Both are pure string formatting with no SwiftUI dependency, so
// they live here, portable and testable, with `InvoicesView` as a thin
// wrapper -- matching `DesignTokens`'/`AccountSearch`'s own precedent.
@Suite("Invoice summary")
struct InvoiceSummaryTests {
    @Test("zero drafts reads as a plain 'No drafts', not '0 drafts'")
    func zeroDrafts() {
        #expect(invoiceSummaryLine(draftCount: 0, draftTotalFormatted: "$0.00") == "No drafts")
    }

    @Test("one draft is singular, not '1 drafts'")
    func oneDraft() {
        #expect(invoiceSummaryLine(draftCount: 1, draftTotalFormatted: "$80.00") == "1 draft · $80.00 not yet posted")
    }

    @Test("more than one draft is plural, matching the mockup's own phrasing")
    func multipleDrafts() {
        #expect(
            invoiceSummaryLine(draftCount: 2, draftTotalFormatted: "$1,650.00")
                == "2 drafts · $1,650.00 not yet posted"
        )
    }

    @Test("month/day slash matches the mockup's own mmdd(iso) helper")
    func monthDaySlashFromISODate() {
        #expect(monthDaySlash(fromISODate: "2026-11-28") == "11/28")
        #expect(monthDaySlash(fromISODate: "2026-01-05") == "01/05")
    }

    @Test("month/day slash tolerates a full timestamp, not just a bare date")
    func monthDaySlashFromTimestamp() {
        #expect(monthDaySlash(fromISODate: "2026-11-28T00:00:00Z") == "11/28")
    }

    @Test("month/day slash returns empty for a string too short to be a date")
    func monthDaySlashGuardsShortInput() {
        #expect(monthDaySlash(fromISODate: "2026") == "")
    }

    @Test("row subtitle joins client and opened date the way the mockup's row template does")
    func rowSubtitle() {
        #expect(
            invoiceRowSubtitle(client: "Joe Test", openedISODate: "2026-11-28")
                == "Joe Test · opened 11/28"
        )
    }

    @Test("row subtitle appends the due date once an invoice has one")
    func rowSubtitleWithDueDate() {
        #expect(
            invoiceRowSubtitle(client: "Joe Test", openedISODate: "2026-11-28", dueISODate: "2026-12-28")
                == "Joe Test · opened 11/28 · due 12/28"
        )
    }

    @Test("row subtitle omits the due clause for an empty due date, not a blank ' · due '")
    func rowSubtitleWithEmptyDueDate() {
        #expect(
            invoiceRowSubtitle(client: "Joe Test", openedISODate: "2026-11-28", dueISODate: "")
                == "Joe Test · opened 11/28"
        )
    }
}
