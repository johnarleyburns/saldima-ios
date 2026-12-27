<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Reports

What `gnucash-cli --report list` prints for GnuCash 5.5: 62 reports. Each is written anew for Saldima.

How one is made, so that it stays our own work:

1. Run GnuCash's report on an openly licensed or made-up book, and read its manual and its options.
   Never open the files in which GnuCash writes its reports.
2. Write a test that holds the numbers GnuCash gave, for more than one book and set of options.
3. Write the report. It is ticked when all of its numbers and options agree.

The balance sheet and the income statement that the app has today are not ticked: their options are
missing, and they have not been compared yet.

Later versions of GnuCash can add some. The list is compared again before the release.

## Assets and liabilities

- [ ] Balance Sheet
- [ ] Balance Sheet (Multicolumn)
- [ ] Balance Sheet (eguile)
- [ ] Account Summary
- [ ] Trial Balance
- [ ] General Ledger
- [ ] General Journal
- [ ] Equity Statement
- [ ] Assets
- [ ] Liabilities
- [ ] Assets Over Time
- [ ] Liabilities Over Time
- [ ] Net Worth Barchart
- [ ] Net Worth Linechart
- [ ] Average Balance
- [ ] Balance Forecast

## Income and expenses

- [ ] Income Statement
- [ ] Income Statement (Multicolumn)
- [ ] Profit & Loss
- [ ] Income and GST Statement
- [ ] Cash Flow
- [ ] Cash Flow Barchart
- [ ] Income Accounts
- [ ] Expense Accounts
- [ ] Income Over Time
- [ ] Expense Over Time
- [ ] Income/Expense Chart
- [ ] Income & Expense Linechart
- [ ] Income vs. Day of Week
- [ ] Expenses vs. Day of Week

## Transactions

- [ ] Transaction Report
- [ ] Reconciliation Report
- [ ] Future Scheduled Transactions Summary

## Budgets

- [ ] Budget Report
- [ ] Budget Balance Sheet
- [ ] Budget Income Statement
- [ ] Budget Profit & Loss
- [ ] Budget Flow
- [ ] Budget Chart

## Business

- [ ] Receivable Aging
- [ ] Payable Aging
- [ ] Customer Summary
- [ ] Customer Report
- [ ] Vendor Report
- [ ] Employee Report
- [ ] Job Report
- [ ] Printable Invoice
- [ ] Easy Invoice
- [ ] Fancy Invoice
- [ ] Tax Invoice
- [ ] Australian Tax Invoice
- [ ] Receipt

## Taxes

- [ ] Tax Schedule Report/TXF Export

## Investments

- [ ] Investment Portfolio
- [ ] Advanced Portfolio
- [ ] Investment Lots
- [ ] IFRS weighted-average cost basis report
- [ ] Securities
- [ ] Price

## Samples and layout

- [ ] Multicolumn View
- [ ] Sample Report
- [ ] Sample Graphs

## Reports in Scheme

- [ ] Your own `.scm` report opens and draws what GnuCash draws.
- [ ] Saved report settings are read from GnuCash, and written for it.
