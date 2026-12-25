// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `AccountRollup`'s GnuCash-faithful display conventions: a parent's
/// balance is its own balance plus every descendant (already covered by
/// `totals`), and desktop GnuCash's default "Reverse Balanced Accounts:
/// Credit accounts" preference negates a credit-normal type (Liability,
/// Credit, Payable, Income, Equity) for display so a real liability/
/// income/equity balance reads positive -- the gap the redesign audit
/// found in `AccountsView`'s account tree and net-worth card.
@Suite("Account rollups")
struct RollupsTests {
    private func guid(_ byte: String) -> Guid {
        Guid(String(repeating: byte, count: 32))!
    }

    private func money(_ text: String) -> Money {
        try! Money.parseHalfUp(text, fraction: 100)
    }

    private func leaf(_ id: String, type: String, children: [Account] = []) -> Account {
        Account(
            guid: guid(id),
            name: id,
            accountType: type,
            parentGuid: nil,
            hidden: false,
            placeholder: children.isEmpty ? false : true,
            children: children
        )
    }

    // MARK: isCreditNormal

    @Test("liability, credit, payable, income and equity are credit-normal")
    func creditNormalTypes() {
        for type in ["LIABILITY", "CREDIT", "PAYABLE", "INCOME", "EQUITY"] {
            #expect(AccountType.isCreditNormal(forRawValue: type), "\(type) should be credit-normal")
        }
    }

    @Test("asset, bank, cash, receivable and expense are debit-normal")
    func debitNormalTypes() {
        for type in ["ASSET", "BANK", "CASH", "RECEIVABLE", "EXPENSE"] {
            #expect(!AccountType.isCreditNormal(forRawValue: type), "\(type) should not be credit-normal")
        }
    }

    @Test("an unknown raw type is treated as debit-normal, never crashes")
    func unknownTypeFallsBackSafely() {
        #expect(!AccountType.isCreditNormal(forRawValue: "ROOT"))
        #expect(!AccountType.isCreditNormal(forRawValue: "TRADING"))
    }

    // MARK: displayTotals

    @Test("a debit-normal leaf's displayed total equals its raw balance")
    func debitNormalLeafUnchanged() throws {
        let checking = leaf("1", type: "BANK")
        let totals = try AccountRollup.displayTotals([checking], balances: [guid("1"): money("500.00")])
        #expect(totals[guid("1")] == money("500.00"))
    }

    @Test("a credit-normal leaf's displayed total negates its raw (credit) balance")
    func creditNormalLeafNegated() throws {
        // Borrowing increases a liability with a credit (negative, in the
        // debit-positive split convention) raw balance.
        let loan = leaf("2", type: "LIABILITY")
        let totals = try AccountRollup.displayTotals([loan], balances: [guid("2"): money("-500.00")])
        #expect(totals[guid("2")] == money("500.00"))
    }

    @Test("a credit-normal parent rolls up its children's raw balances before negating once")
    func creditNormalParentRollsUpThenNegates() throws {
        let electric = leaf("3", type: "LIABILITY")
        let internetBill = leaf("4", type: "LIABILITY")
        let utilities = leaf("5", type: "LIABILITY", children: [electric, internetBill])
        let balances: [Guid: Money] = [
            guid("3"): money("-120.00"),
            guid("4"): money("-80.00"),
        ]
        let totals = try AccountRollup.displayTotals([utilities], balances: balances)
        // The parent's figure passed through `Money.add` while rolling up
        // its children, which reduces to lowest terms -- normalize the
        // expected value the same way, matching this repo's convention
        // (see e.g. `CashFlowTests`) rather than asserting an exact
        // denominator `Money.add` never promises.
        #expect(totals[guid("5")] == money("200.00").normalized())
        #expect(totals[guid("3")] == money("120.00"))
        #expect(totals[guid("4")] == money("80.00"))
    }

    @Test("income displays positive from a negative raw balance")
    func incomeDisplaysPositive() throws {
        let salary = leaf("6", type: "INCOME")
        let totals = try AccountRollup.displayTotals([salary], balances: [guid("6"): money("-3000.00")])
        #expect(totals[guid("6")] == money("3000.00"))
    }

    // MARK: netWorth

    @Test("net worth is unchanged when a loan increases both an asset and a liability equally")
    func netWorthUnaffectedByBalancedLoan() throws {
        let cash = leaf("7", type: "BANK")
        let loan = leaf("8", type: "LIABILITY")
        let balances: [Guid: Money] = [
            guid("7"): money("500.00"),
            guid("8"): money("-500.00"),
        ]
        let result = try AccountRollup.netWorth([cash, loan], balances: balances)
        // `netWorth` sums through `Money.add`, which reduces to lowest
        // terms -- normalize the expected values the same way.
        #expect(result.assets == money("500.00").normalized())
        #expect(result.liabilities == money("500.00").normalized())
        #expect(result.netAssets == Money.zero)
    }

    @Test("net worth subtracts what is owed from what is owned")
    func netWorthSubtractsLiabilities() throws {
        let cash = leaf("9", type: "BANK")
        let creditCard = leaf("a", type: "CREDIT")
        let balances: [Guid: Money] = [
            guid("9"): money("1000.00"),
            guid("a"): money("-300.00"),
        ]
        let result = try AccountRollup.netWorth([cash, creditCard], balances: balances)
        #expect(result.netAssets == money("700.00").normalized())
    }
}
