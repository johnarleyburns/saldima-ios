// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

@Suite("AccountType display names")
struct AccountTypeDisplayNameTests {
    @Test(
        "matches desktop GnuCash's xaccAccountGetTypeStr label for every case this app models",
        arguments: [
            (AccountType.bank, "Bank"),
            (AccountType.cash, "Cash"),
            (AccountType.asset, "Asset"),
            (AccountType.credit, "Credit Card"),
            (AccountType.liability, "Liability"),
            (AccountType.income, "Income"),
            (AccountType.expense, "Expense"),
            (AccountType.equity, "Equity"),
            (AccountType.receivable, "A/Receivable"),
            (AccountType.payable, "A/Payable"),
        ]
    )
    func displayNameMatchesDesktopGnuCash(pair: (AccountType, String)) {
        #expect(pair.0.displayName == pair.1)
    }

    @Test("display name never falls back for a known case; raw value stays the storage code")
    func rawValueUnaffected() {
        #expect(AccountType.credit.rawValue == "CREDIT")
        #expect(AccountType.credit.displayName == "Credit Card")
    }

    @Test("an unrecognized raw type code falls back to itself instead of crashing")
    func unknownTypeFallsBackToRawValue() {
        #expect(AccountType.displayName(forRawValue: "TRADING") == "Trading")
        #expect(AccountType.displayName(forRawValue: "SOME_FUTURE_TYPE") == "SOME_FUTURE_TYPE")
    }
}
