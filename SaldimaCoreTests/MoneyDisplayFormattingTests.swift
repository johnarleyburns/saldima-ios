// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaCore

/// `Money.formatted(fraction:)` stays a plain decimal on purpose --
/// QIF/CSV export (`RegisterExport`) and XML `<split:value>` formulas
/// (`XMLBookDocument`) both round-trip through it, and a currency symbol
/// or thousands separator would corrupt either. `displayFormatted`
/// is the separate, UI-only formatter the approved mockup's own `usd()`
/// helper models: a currency symbol, thousands-grouped whole part, and
/// the sign (when negative) before the symbol, matching the mockup's
/// `(c<0?"-$":"$")+fmt(Math.abs(c))` exactly.
@Suite("Money display formatting")
struct MoneyDisplayFormattingTests {
    @Test("groups the whole part by thousands and prefixes a currency symbol")
    func groupsAndPrefixes() throws {
        let value = try Money.parse("14603.12", fraction: 100)
        #expect(try value.displayFormatted(fraction: 100, currencyCode: "USD") == "$14,603.12")
    }

    @Test("a negative amount puts the minus sign before the symbol, not after it")
    func negativeSignBeforeSymbol() throws {
        let value = try Money.parse("-1234.56", fraction: 100)
        #expect(try value.displayFormatted(fraction: 100, currencyCode: "USD") == "-$1,234.56")
    }

    @Test("amounts under a thousand get no separator")
    func noSeparatorUnderAThousand() throws {
        let value = try Money.parse("500.00", fraction: 100)
        #expect(try value.displayFormatted(fraction: 100, currencyCode: "USD") == "$500.00")
    }

    @Test("groups every thousands place, not just the first")
    func groupsMillions() throws {
        let value = try Money.parse("1234567.89", fraction: 100)
        #expect(try value.displayFormatted(fraction: 100, currencyCode: "USD") == "$1,234,567.89")
    }

    @Test("recognizes EUR and GBP symbols")
    func knownSymbols() throws {
        let value = try Money.parse("2500.00", fraction: 100)
        #expect(try value.displayFormatted(fraction: 100, currencyCode: "EUR") == "\u{20AC}2,500.00")
        #expect(try value.displayFormatted(fraction: 100, currencyCode: "GBP") == "\u{A3}2,500.00")
    }

    @Test("an unrecognized currency code is shown plainly rather than guessing a symbol")
    func unknownCurrencyFallsBackToCode() throws {
        let value = try Money.parse("42.00", fraction: 100)
        #expect(try value.displayFormatted(fraction: 100, currencyCode: "XYZ") == "XYZ 42.00")
    }

    @Test("exactly zero needs no sign and still shows the symbol")
    func zero() throws {
        #expect(try Money.zero.displayFormatted(fraction: 100, currencyCode: "USD") == "$0.00")
    }
}
