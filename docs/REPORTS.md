<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Reports

What `gnucash-cli --report list` prints for GnuCash 5.16: 63 reports. Each is written anew for Saldima.

The answers in `Fixtures/answers` that belong to reports come from GnuCash 5.16 (`scripts/newer-gnucash.sh`). On January 2, 2027, GnuCash 5.18 gave the same
ones, but for the aging reports, which were taken over. Of 648 pages, 630 are
the same as in 5.5. Since then there are subtotals by number and a sum below each column of the subtotal table.

How one is made, so that it stays our own work:

1. Run GnuCash's report on an openly licensed or made-up book, and read its manual and its options.
   Never open the files in which GnuCash writes its reports.
2. Write a test that holds the numbers GnuCash gave, for more than one book and set of options.
3. Write the report. It is ticked when all of its numbers and options agree.

How each was compared. GnuCash only drew the pages, and the app's own reports have the same lines and amounts on every one:

| Reports | Pages | Script | Code |
| --- | --- | --- | --- |
| Balance Sheet, Income Statement, Profit & Loss, Account Summary, Trial Balance, Equity Statement, Cash Flow | 221 | `report-answers.py` | `AccountReports.swift` |
| Transaction Report, General Ledger, Reconciliation Report | 317 | `ledger-answers.py` | `LedgerReport.swift` |
| Income and GST Statement, General Journal, Register | 110 | `gst-answers.py` | `SalesTaxReport.swift` |
| Accounts over time, shares, net worth, income and expenses | 640 | `chart-answers.py` | `ChartReports.swift` |
| Average Balance, Cash Flow Barchart, days of the week | 354 | `flow-answers.py` | `FlowReports.swift` |
| Customer, Vendor, Employee and Job Report, Customer Summary | 231 | `party-answers.py`, `paid-answers.py` | `PartyReport.swift` |
| Receivable and Payable Aging | 180 | `aging-answers.py` | `Aging.swift` |
| Balance Forecast, Future Scheduled Transactions Summary | 206 | `forecast-answers.py` | `ForecastReport.swift` |
| The six budget reports | 321 | `budget-answers.py` | `BudgetReports.swift` |
| The two multicolumn statements ("Side by side") | 218 | `column-answers.py` | `ColumnReports.swift` |
| Transaction Breakdown Report | 144 | `breakdown-answers.py` | `BreakdownReport.swift` |
| Printable Invoice, Tax Invoice, Receipt | 20 | `style-answers.py` | `PrintedPage.swift` |

Options that came later, such as other currencies, price sources and chosen accounts, have scripts of their own (`more-options-answers.py`, `chosen-answers.py`,
`currency-*-answers.py`). `SavedReportsTests` holds every option of GnuCash's reports against the app: each is known here, or stands on the list of
those that only change how a page looks (`GnuCashReports.isOnlyLook`). Charts are drawn in the PDF on a page before the numbers.

On the phone, the charts over time are eight reports, each as bars or a line. An income statement and a profit and loss are the same. The reports about one
customer, vendor, employee or job open from there. The look ahead begins today, and what is planned for the first day counts once. GnuCash draws
income by the day of the week as negative, the app does not.

Where GnuCash slips (`docs/UPSTREAM.md` is what we can tell its makers), the app does not follow the drawing:

- Trial Balance, work sheet: with more than one level, GnuCash moves the first two amounts out of their columns, and
  the profit always stands under the adjustments. Here they are where they belong.

- Transaction Report: GnuCash forgets the descending order of the register when the first key is a date or the state.
  Beside a date, the state or the notes it puts number 103 before 11. "Don't change any displayed amounts" still turns
  them. West of Greenwich a week starts on Saturday. In the order of codes it puts all accounts without one together, below the
  name of one of them. Where lines are turned to read as positive, its totals are not. The app does what is written, and its week starts on Sunday.

- Income Statement (Multicolumn): GnuCash counts the entries that close a year, so that a closed year has no profit. The app leaves them out,
  as both do in the income statement with one column.

And where an option does nothing in GnuCash, it is not offered: "Depth limit behavior" of the Account Summary, and
"Account Display Depth" of the Cash Flow. "Table for Exporting" of the Transaction Report is the CSV file here. "Totals" of the General Journal and the Register changes
nothing, and the "Running Balance" of the journal adds up one side of each transaction without meaning: the app has the
totals and no such balance.

Later versions of GnuCash can add some. The list is compared again before the release.

## Assets and liabilities

- [x] Balance Sheet
- [x] Balance Sheet (Multicolumn)
- [x] Balance Sheet (eguile): an option of the balance sheet, "Income and expenses behind the earnings", as its amounts are the same. Saved ones are read and
      written. Its fonts, its two columns and its notes are left out. GnuCash itself warns not to rely on its numbers yet.
- [x] Account Summary
- [x] Trial Balance
- [x] General Ledger
- [x] General Journal
- [x] Equity Statement
- [x] Assets
- [x] Liabilities
- [x] Assets Over Time
- [x] Liabilities Over Time
- [x] Net Worth Barchart
- [x] Net Worth Linechart
- [x] Average Balance
- [x] Balance Forecast

## Income and expenses

- [x] Income Statement
- [x] Income Statement (Multicolumn)
- [x] Profit & Loss
- [x] Income and GST Statement
- [x] Cash Flow
- [x] Cash Flow Barchart
- [x] Income Accounts
- [x] Expense Accounts
- [x] Income Over Time
- [x] Expense Over Time
- [x] Income/Expense Chart
- [x] Income & Expense Linechart
- [x] Income vs. Day of Week
- [x] Expenses vs. Day of Week

## Transactions

- [x] Transaction Report
- [x] Transaction Breakdown Report (new in 5.16)
- [x] Reconciliation Report
- [x] Future Scheduled Transactions Summary

## Budgets

- [x] Budget Report
- [x] Budget Balance Sheet
- [x] Budget Income Statement
- [x] Budget Profit & Loss
- [x] Budget Flow
- [x] Budget Chart

## Business

- [x] Receivable Aging
- [x] Payable Aging (both the same in 180 pages: `scripts/aging-answers.py`, `SaldimaBook/Aging.swift`; each currency has its own sums)
- [x] Customer Summary
- [x] Customer Report
- [x] Vendor Report
- [x] Employee Report
- [x] Job Report
- [x] Printable Invoice
- [x] Easy Invoice (the same as the Printable Invoice, with another place for the date of today)
- [x] Fancy Invoice (the same, without it)
- [x] Tax Invoice (headings of one's own, letters and color; no style sheets or template files of one's own)
- [x] Australian Tax Invoice (the Tax Invoice with other headings)
- [x] Receipt (with one picture, at the top)

## Taxes

- [x] Schedule C (GnuCash has none): the form for 2025 line by line with its sums, for one person or for a couple. Its lines take what the tax report found.
- [x] Schedule E (GnuCash has none): part I of the form for 2025, for the rentals of one book together.
- [x] Tax Schedule Report/TXF Export, for a person's return (18 pages and their TXF files the same: `scripts/schedule-answers.py`, `SaldimaBook/TaxSchedule.swift`).
      The names and numbers of the 331 lines come from the public description of the Tax Exchange Format (version 042), not from GnuCash.
      Different on purpose: entries that close a year are left out, March 1 counts for the year that begins there, and sales of securities are left
      out of the file until their days and costs are known here (6).
- [x] The same for a company (1065, 1120, 1120-S and 8825): 334 lines, with the balances of Schedule L. Six pages and their TXF files are the same
      (`scripts/business-schedule-answers.py`, `SaldimaBook/TaxLinesBusiness.swift`). The names are those of the IRS's forms.
- [x] Tax Report / TXF Export as it is in German ("German VAT return"), which only a GnuCash in German lists. The form USt 1 A of 2026 with all its lines and
      sums, and the same file for Winston, number by number (`scripts/german-vat-answers.py`, `SaldimaBook/GermanVat.swift`).
      Different on purpose: accounts for what is owed can be on it, entries that only clear them are not counted, the sums of the form are there, and the
      file names the month or quarter and has cents that do not depend on the amount.

## Investments

- [x] Investment Portfolio ("Investments") and
- [x] Advanced Portfolio ("Investment gains"), the same numbers in 56 pages (`scripts/portfolio-answers.py`, `SaldimaBook/Portfolio.swift`).
      Different on purpose: a fee for two kinds of shares is divided between them, shares can be sold before they are bought, and the price
      that is shown is the one that the value is made with.
- [x] Investment Lots ("Shares by lot"), the same numbers in 12 pages (`scripts/lots-answers.py`, `SaldimaBook/ShareLots.swift`). Its chart, its columns for each entry and a year of another length are not there.
      It puts shares into lots, too, the oldest first as GnuCash does. Different on purpose: a split belongs to every lot and does not make one that cost
      nothing, and gains that are in the book already are not written down a second time.
- [x] IFRS weighted-average cost basis report ("Shares at average cost"), the same numbers in 18 pages (`scripts/average-answers.py`, `SaldimaBook/AverageCost.swift`).
      Different on purpose: it finds out by itself which account is for the money, the fees and the gains; costs of buying that are an expense count, too;
      left out of the cost they are taken from the gain and not added to it; and money in another currency is exchanged at the rate of its day.
- [x] Securities ("Currencies and shares") and
- [x] Price ("Prices over time"), the same numbers in 59 pages (`scripts/share-chart-answers.py`).
      Different on purpose: days between two prices are as wide as they were long, so there is no step to choose; one price alone is
      shown, too; and a price that is only listed the other way around counts.

## Samples and layout

- [x] Multicolumn View ("Several on one page"): saved reports and usual ones below each other on the phone and in one PDF, each with its own days
      and options. GnuCash's file of it is read (`scripts/make-columns-fixture.py`) and written. How many stand beside each other is left out: a phone has no room.
- [x] Sample Report and Sample Graphs are left out: they show people who write reports how options and charts look, and say nothing about a book.

## Options

`Fixtures/reports/options.json` has every option of every report, as GnuCash 5.18 itself lists them (`scripts/report-options.py`). A test holds each one against what
the app knows; what is not here yet stands in `SavedReportsTests.stillMissing`, and may only become shorter. What only changes the look is not on it.

- [x] Which accounts a statement, the trial balance, the net worth and the income chart are about (`scripts/chosen-answers.py`, 108 pages), the source of prices of
      every chart, and the exchange rates below a statement. Different on purpose: without amounts for accounts that have others in them, GnuCash is silent about one
      whose own children were not chosen, though its total counts it.
- [x] Lists of transactions: account codes, invoices, prices and numbers of shares as columns, descriptions of accounts, and each currency by itself with a total
      for each (`scripts/own-units-answers.py`, 40 pages). A price of 1 for every dollar is not written. Saldima starts with all in one currency, GnuCash with each.
- [x] Account summary: code, kind, description and notes.
- [x] Trial balance: accounts whose adjustments stay apart, and accounts that belong to the income statement.
- [x] Trading accounts: the option of the book, and the sides that it adds to entries, kept right with every change (`scripts/make-trading-fixtures.py`). They are not
      shown. GnuCash's balance sheet has "Trading Gains" instead of "Unrealized Gains" then, with the amount that Saldima always has; its other reports are the same but for
      a cash flow without "Include Trading Accounts", which counts these sides as money in and out.
- [x] Budgets for some accounts (`scripts/budget-chosen-answers.py`, 36 pages), with notes, with all earlier and all later periods put together, and at any source of prices
      (`scripts/more-options-answers.py`). A planned statement counts euros at the price of the evening before its first day, as GnuCash does. Different on purpose: the
      flow of one period is counted at the end of that period, and not at the end of the one after it.
- [x] Shares by lot: how long is long, returns, sales told apart by age, every purchase and sale, accounts without lots, and all six warnings
      (`scripts/lots-options-answers.py`, 21 pages). Different on purpose: without a price GnuCash takes the shares for lost, and the app says that they have no price.
- [x] Customer summary by chosen accounts, the tax report's day of exchange, another word for fees, and statements side by side in each currency
      (`scripts/each-currency-answers.py`, 28 pages).

Nothing is missing any more. "Levels" of the trial balance and the depth of a cash flow only move the names in GnuCash, and no number depends on them.

## Reports in Scheme

- [x] Your own `.scm` report opens and draws what GnuCash draws, also one in several files. A file that uses what GnuCash 5.16 itself no longer has says what it is.
- [x] A report keeps its settings under a name of its own, with the book and in every copy of it.
- [x] Saved report settings are read from GnuCash's own file (`saved-reports-2.8`), and written for it: 46 kinds of reports, each option in both directions
      (`SaldimaPresentation/GnuCashReportFields.swift`). `scripts/make-saved-reports.py` lets GnuCash 5.16 write the file for the tests, and GnuCash opened
      `Fixtures/reports/saved-by-saldima.scm` with every option as it was set. Options that only change the look are left out, and others that the app lacks are named.
