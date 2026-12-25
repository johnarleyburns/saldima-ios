// SPDX-License-Identifier: AGPL-3.0-only

import Testing

@testable import SaldimaBook
import SaldimaCore

@Suite("Import date parsing")
struct ImportDateTests {
    @Test("accepts the date shapes banks export")
    func acceptsBankDateShapes() {
        #expect(parseImportDate("2024-01-31") == "2024-01-31")
        #expect(parseImportDate("2024/1/31") == "2024-01-31")
        #expect(parseImportDate("01/31/2024") == "2024-01-31")
        #expect(parseImportDate("31/01/2024") == "2024-01-31")
        #expect(parseImportDate("1/2/24") == "2024-01-02")
        #expect(parseImportDate("20240131120000[0:GMT]") == "2024-01-31")
    }

    @Test("rejects impossible and unrecognised dates")
    func rejectsImpossibleDates() {
        #expect(parseImportDate("2024-02-30") == nil)
        #expect(parseImportDate("13/13/2024") == nil)
        #expect(parseImportDate("yesterday") == nil)
        #expect(parseImportDate("") == nil)
    }

    @Test("handles leap years, short years and other separators")
    func handlesLeapYearsAndShortYears() {
        #expect(parseImportDate("02/29/2024") == "2024-02-29")
        #expect(parseImportDate("02/29/2023") == nil)
        #expect(parseImportDate("01/02/70") == "1970-01-02")
        #expect(parseImportDate("2024/13/01") == nil)
        #expect(parseImportDate("1 2 2024") == "2024-01-02")
        #expect(parseImportDate("20241301") == nil)
    }

    @Test("infers the statement's printed year for a 4-digit year found in the first ~2000 characters")
    func inferStatementYearFindsPrintedYear() {
        let text = "Statement Period: 08/15/2024 to 09/14/2024\nSome transactions follow."
        #expect(inferStatementYear(text, fallbackYear: 1999) == 2024)
    }

    @Test("falls back to the caller's injected year when no year is printed anywhere")
    func inferStatementYearFallsBack() {
        #expect(inferStatementYear("No year printed anywhere in this statement.", fallbackYear: 2025) == 2025)
    }

    @Test("resolves a bare month/day date (no year at all, e.g. the on-device model's own '09/05' example) using the statement's inferred year")
    func resolvesYearlessNumericDateFromStatementContext() {
        let statementText = "Checking Account Statement -- Period Ending 09/30/2024"
        #expect(parseImportDate("09/05", inferringYearFrom: statementText, fallbackYear: 1999) == "2024-09-05")
        // Day-first disambiguation (first component > 12) still applies with an inferred year.
        #expect(parseImportDate("25/12", inferringYearFrom: statementText, fallbackYear: 1999) == "2024-12-25")
    }

    @Test("resolves a bare month-name/day date with no year using the statement's inferred year")
    func resolvesYearlessMonthNameDateFromStatementContext() {
        let statementText = "Credit Card Statement for the period ending Sep 30, 2024"
        #expect(parseImportDate("Sep 15", inferringYearFrom: statementText, fallbackYear: 1999) == "2024-09-15")
        #expect(parseImportDate("September 5", inferringYearFrom: statementText, fallbackYear: 1999) == "2024-09-05")
    }

    @Test("falls back to the fallback year for a yearless date when the statement itself prints no year")
    func resolvesYearlessDateUsingFallbackYear() {
        #expect(parseImportDate("09/05", inferringYearFrom: "", fallbackYear: 2031) == "2031-09-05")
    }

    @Test("a date that already resolves fully never consults the statement text or fallback year")
    func fullyResolvedDateIgnoresInference() {
        #expect(parseImportDate("01/15/2024", inferringYearFrom: "", fallbackYear: 1999) == "2024-01-15")
    }

    @Test("still rejects an impossible yearless date even with a year inferred")
    func rejectsImpossibleYearlessDate() {
        #expect(parseImportDate("13/40", inferringYearFrom: "irrelevant", fallbackYear: 2024) == nil)
    }

    /// The real bug: the on-device model's own `@Guide` text documents
    /// "Sep 15, 2024" and "Jan 19, 2025" as valid example output shapes
    /// (full month name, day, comma, 4-digit year), but nothing in this
    /// file ever implemented that shape -- only a *yearless* month-name
    /// date ("Sep 15") was supported, via the inference overload.
    @Test("parses a full month-name date with its own 4-digit year, e.g. the model's own documented 'Sep 15, 2024' example")
    func parsesMonthNameWithFullYear() {
        #expect(parseImportDate("Feb 15, 2026") == "2026-02-15")
        #expect(parseImportDate("Sep 15, 2024") == "2024-09-15")
        #expect(parseImportDate("Jan 19, 2025") == "2025-01-19")
        #expect(parseImportDate("February 15, 2026") == "2026-02-15")
        #expect(parseImportDate("Feb 15 2026") == "2026-02-15")
    }

    @Test("rejects an impossible full-year month-name date")
    func rejectsImpossibleMonthNameWithYearDate() {
        #expect(parseImportDate("Feb 30, 2026") == nil)
    }

    /// Reproduces the real reported bug exactly: the owner saw a date
    /// value wrapped in literal quote characters. Traced end to end
    /// (`OnDeviceStatementExtractor` copies the model's string straight
    /// through with no decoding step; `ImportLocalAI.swift`'s own
    /// *warning message* for an unparseable date wraps the raw value in
    /// `\"...\"` for display) -- those quotes are this app's own
    /// warning-text formatting, not a corruption of the parsed value.
    /// Still, a defensive strip here is a real, cheap safety net in case
    /// guided generation itself ever does hand back a quoted string.
    @Test("strips literal quote characters wrapping an extracted date before parsing, as a defensive safety net")
    func stripsSurroundingQuotes() {
        #expect(parseImportDate("\"Feb 15, 2026\"") == "2026-02-15")
        #expect(parseImportDate("\"01/15/2024\"") == "2024-01-15")
        #expect(parseImportDate("'01/15/2024'") == "2024-01-15")
        #expect(parseImportDate("\"09/05\"", inferringYearFrom: "Period Ending 09/30/2024", fallbackYear: 1999) == "2024-09-05")
    }
}
