// SPDX-License-Identifier: AGPL-3.0-only

import Testing

@testable import SaldimaBook
import SaldimaCore

/// `billTermDueDate`/`billTermDiscountDate` port real GnuCash's
/// `gncBillTermComputeDueDate`/`compute_time`/`compute_monthyear`
/// (`libgnucash/engine/gncBillTerm.c`) -- these cases are chosen to match
/// that source's own worked examples and edge cases, not invented: the
/// days-type flat offset, the proximo-type cutoff/month selection (both
/// the positive-cutoff and relative-to-month-end negative-cutoff forms),
/// the day-of-month clamp for a short due month, and year rollover.
@Suite("BillTerm due/discount date computation")
struct BillTermTests {
    private func daysTerm(dueDays: Int, discountDays: Int = 0, discount: Money = .zero) -> BillTerm {
        BillTerm(
            guid: Guid(String(repeating: "1", count: 32))!,
            name: "Net \(dueDays)",
            type: .days,
            dueDays: dueDays,
            discountDays: discountDays,
            discount: discount
        )
    }

    private func proximoTerm(
        dueDay: Int,
        discountDay: Int = 0,
        discount: Money = .zero,
        cutoffDay: Int
    ) -> BillTerm {
        BillTerm(
            guid: Guid(String(repeating: "2", count: 32))!,
            name: "Proximo",
            type: .proximo,
            dueDays: dueDay,
            discountDays: discountDay,
            discount: discount,
            cutoffDay: cutoffDay
        )
    }

    // MARK: - Days type

    @Test("days type adds a flat day count to the posting date")
    func daysTypeFlatOffset() throws {
        let net30 = daysTerm(dueDays: 30)
        #expect(try billTermDueDate(postingDate: "2026-03-01", term: net30) == "2026-03-31")

        // Crosses a month boundary.
        let net15 = daysTerm(dueDays: 15)
        #expect(try billTermDueDate(postingDate: "2026-03-20", term: net15) == "2026-04-04")
    }

    @Test("days type discount date uses discountDays independently of dueDays")
    func daysTypeDiscountDate() throws {
        // "2/10 net 30": 2% off if paid within 10 days, due in 30.
        let term = daysTerm(dueDays: 30, discountDays: 10, discount: try Money(num: 2, denom: 100))
        #expect(try billTermDueDate(postingDate: "2026-03-01", term: term) == "2026-03-31")
        #expect(try billTermDiscountDate(postingDate: "2026-03-01", term: term) == "2026-03-11")
    }

    @Test("days type rolls over a year boundary")
    func daysTypeYearRollover() throws {
        let term = daysTerm(dueDays: 30)
        #expect(try billTermDueDate(postingDate: "2026-12-20", term: term) == "2027-01-19")
    }

    // MARK: - Proximo type: due month selection (`compute_monthyear`)

    @Test("proximo: posting day at or before the cutoff is due next month")
    func proximoBeforeCutoffDueNextMonth() throws {
        // Real source's own worked example: cutoff = 19, due day = 20,
        // post date 14-06-2010 (day <= cutoff) -> due 20-07-2010.
        let term = proximoTerm(dueDay: 20, cutoffDay: 19)
        #expect(try billTermDueDate(postingDate: "2010-06-14", term: term) == "2010-07-20")
    }

    @Test("proximo: posting day after the cutoff is due the month after next")
    func proximoAfterCutoffDueMonthAfterNext() throws {
        // Real source's own worked example: cutoff = 19, due day = 20,
        // post date 22-06-2010 (day > cutoff) -> due 20-08-2010 (the
        // month after next -- the source comment's own "20-02-2010" looks
        // like a typo for 20-08-2010 given the stated algorithm).
        let term = proximoTerm(dueDay: 20, cutoffDay: 19)
        #expect(try billTermDueDate(postingDate: "2010-06-22", term: term) == "2010-08-20")
    }

    @Test("proximo: a non-positive cutoff counts back from the posting month's last day")
    func proximoNegativeCutoffRelativeToMonthEnd() throws {
        // cutoff = -3 in a 28-day February means an effective cutoff of 25.
        let term = proximoTerm(dueDay: 15, cutoffDay: -3)
        // Day 25 <= effective cutoff 25 -> due next month.
        #expect(try billTermDueDate(postingDate: "2026-02-25", term: term) == "2026-03-15")
        // Day 26 > effective cutoff 25 -> due the month after next.
        #expect(try billTermDueDate(postingDate: "2026-02-26", term: term) == "2026-04-15")
    }

    @Test("proximo: zero cutoff behaves like a non-positive cutoff")
    func proximoZeroCutoff() throws {
        let term = proximoTerm(dueDay: 10, cutoffDay: 0)
        // Effective cutoff becomes the posting month's last day, so every
        // posting day in that month is "at or before" it.
        #expect(try billTermDueDate(postingDate: "2026-04-30", term: term) == "2026-05-10")
    }

    @Test("proximo: due day is clamped to the due month's last day")
    func proximoClampsShortMonth() throws {
        // Posting day 2 is at or before the cutoff of 15, so this is due
        // next month (February); due day 31 clamps to 28 (2026 is not a
        // leap year).
        let term = proximoTerm(dueDay: 31, cutoffDay: 15)
        #expect(try billTermDueDate(postingDate: "2026-01-02", term: term) == "2026-02-28")
    }

    @Test("proximo: due day is clamped to 29 in a leap February")
    func proximoClampsLeapFebruary() throws {
        let term = proximoTerm(dueDay: 31, cutoffDay: 15)
        #expect(try billTermDueDate(postingDate: "2024-01-02", term: term) == "2024-02-29")
    }

    @Test("proximo: discount day and due day resolve independently within the same selected month")
    func proximoDiscountDayIndependent() throws {
        let term = proximoTerm(dueDay: 25, discountDay: 10, cutoffDay: 19)
        #expect(try billTermDueDate(postingDate: "2010-06-14", term: term) == "2010-07-25")
        #expect(try billTermDiscountDate(postingDate: "2010-06-14", term: term) == "2010-07-10")
    }

    @Test("proximo: month rolls from December into January of the next year")
    func proximoYearRollover() throws {
        let term = proximoTerm(dueDay: 5, cutoffDay: 25)
        // Day 28 > cutoff 25 -> due the month after next: December's
        // "next month" is January, "month after next" is February.
        #expect(try billTermDueDate(postingDate: "2026-12-28", term: term) == "2027-02-05")
    }

    @Test("rejects a malformed posting date")
    func rejectsMalformedDate() throws {
        let term = daysTerm(dueDays: 30)
        #expect(throws: BillTermDateError.invalidDate) {
            try billTermDueDate(postingDate: "not-a-date", term: term)
        }
    }
}
