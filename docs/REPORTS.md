<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Reports

What `gnucash-cli --report list` prints for GnuCash 5.16: 63 reports. Each is written anew for Saldima.

The answers in `Fixtures/answers` that belong to reports come from GnuCash 5.16 (`scripts/newer-gnucash.sh`). Of 648 pages, 630 are
the same as in 5.5. Since then there are subtotals by number and a sum below each column of the subtotal table.

How one is made, so that it stays our own work:

1. Run GnuCash's report on an openly licensed or made-up book, and read its manual and its options.
   Never open the files in which GnuCash writes its reports.
2. Write a test that holds the numbers GnuCash gave, for more than one book and set of options.
3. Write the report. It is ticked when all of its numbers and options agree.

Compared so far, and not ticked yet: Balance Sheet, Income Statement, Profit & Loss, Account Summary, Trial Balance,
Equity Statement and Cash Flow. `scripts/report-answers.py` lets GnuCash draw 221 pages of them with many sets of options, and the app's own
(`SaldimaBook/AccountReports.swift`) have the same lines and amounts.
The Transaction Report, the General Ledger and the Reconciliation Report too: `scripts/ledger-answers.py` lets GnuCash
draw 317 pages of them, and `SaldimaBook/LedgerReport.swift` has every cell the same.
The Income and GST Statement, the General Journal and the Register are compared the same way on 110 pages
(`scripts/gst-answers.py`, `SaldimaBook/SalesTaxReport.swift`). The numbers of twelve charts (accounts over time, shares, net worth, income and expenses) are compared on 640 pages
(`scripts/chart-answers.py`, `SaldimaBook/ChartReports.swift`). The average balance, the cash flow in bars and
the days of the week are compared on 354 pages (`scripts/flow-answers.py`, `SaldimaBook/FlowReports.swift`). On the phone all these
are eight reports, each as bars or a line; accounts over time, divided or by the day of the week. GnuCash draws income by the day of the week
as negative, the app does not. The Customer, Vendor, Employee and
Job Reports and the Customer Summary are compared on 231 pages (`scripts/party-answers.py`, `SaldimaBook/PartyReport.swift`). The first four
open from the customer, vendor, employee or job itself. Of these are missing: what each payment paid in amounts, and the links of documents. The Balance Forecast
and the Future Scheduled Transactions Summary are compared on 206 pages (`scripts/forecast-answers.py`, `SaldimaBook/ForecastReport.swift`). They look ahead from
today, and what is planned for the first day counts once. The six budget reports are compared on
321 pages (`scripts/budget-answers.py`, `SaldimaBook/BudgetReports.swift`) and have
five pages under Reports, as an income statement and a profit and loss are the same. Missing of these are the notes and the links to transactions.
The two multicolumn statements are the option "Side by side" of the balance sheet and the income statement, compared on 218 pages
(`scripts/column-answers.py`, `SaldimaBook/ColumnReports.swift`); only the link to a chart is missing. The Transaction Breakdown Report is
compared on 144 pages (`scripts/breakdown-answers.py`, `SaldimaBook/BreakdownReport.swift`). Invoices are printed in three
styles, the Printable Invoice, the Tax Invoice and the Receipt, compared on 20 pages (`scripts/style-answers.py`, `SaldimaPresentation/PrintedPage.swift`).
A logo stands at the top. Missing of these are the choice of what stands where, fonts and colours. What is missing: the drawing of a chart on paper, other currencies and price
sources, choosing accounts (possible for the last two only), two columns, and the merchandising options of the trial
balance.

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
totals and no such balance. Still missing there: the descriptions of accounts in the headings, the informal names of debit and credit, shares, prices and links.

Later versions of GnuCash can add some. The list is compared again before the release.

## Assets and liabilities

- [ ] Balance Sheet
- [ ] Balance Sheet (Multicolumn)
- [x] Balance Sheet (eguile): an option of the balance sheet, "Income and expenses behind the earnings", as its amounts are the same. Saved ones are read and
      written. Its fonts, its two columns and its notes are left out. GnuCash itself warns not to rely on its numbers yet.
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
- [x] Balance Forecast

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
- [x] Income vs. Day of Week
- [x] Expenses vs. Day of Week

## Transactions

- [ ] Transaction Report
- [x] Transaction Breakdown Report (new in 5.16)
- [ ] Reconciliation Report
- [x] Future Scheduled Transactions Summary

## Budgets

- [x] Budget Report
- [x] Budget Balance Sheet
- [x] Budget Income Statement
- [x] Budget Profit & Loss
- [x] Budget Flow
- [x] Budget Chart

## Business

- [ ] Receivable Aging
- [ ] Payable Aging
- [ ] Customer Summary
- [ ] Customer Report
- [ ] Vendor Report
- [ ] Employee Report
- [ ] Job Report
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
      out of the file until their days and costs are known here (6). Still missing: the lines of business returns (1065, 1120, 1120-S), of which only
      the numbers are shown; the line numbers of this year's forms; accounts in other currencies.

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

`Fixtures/reports/options.json` has every option of every report, as GnuCash 5.16 itself lists them (`scripts/report-options.py`). A test holds each one against what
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

- [ ] Your own `.scm` report opens and draws what GnuCash draws.
- [x] A report keeps its settings under a name of its own, with the book and in every copy of it.
- [x] Saved report settings are read from GnuCash's own file (`saved-reports-2.8`), and written for it: 46 kinds of reports, each option in both directions
      (`SaldimaPresentation/GnuCashReportFields.swift`). `scripts/make-saved-reports.py` lets GnuCash 5.16 write the file for the tests, and GnuCash opened
      `Fixtures/reports/saved-by-saldima.scm` with every option as it was set. Options that only change the look are left out, and others that the app lacks are named.
