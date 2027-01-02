<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# What we can give back to GnuCash

While the reports are compared with the ones GnuCash draws, some of its own slips turn up. They should be told to the
people who make it. Each is only listed here when it still happens in the newest version we can run, 5.16, and with the smallest
case that shows it. There are 5.17 and 5.18 by now, so look again in their notes before one is sent.

**Reports of bugs, not code, for everything in GnuCash's reports.** Whoever mends them has to read the files in which GnuCash writes
its reports, and Saldima says that nobody who writes its own has done that (`docs/REPORTS.md`). A clear report with a book that shows the
slip gives them the same. A change to a part that Saldima does not write anew could be a pull request.

How GnuCash wants it:

- Bugs go to bugs.gnucash.org. Search first whether it is known.
- Its rules on AI (code.gnucash.org/wiki/AI_Policy) allow help from one for code, when a person has read and understood all of it, signs it
  off by name, and the commit says `Assisted-by:`. They say nothing about reports of bugs: say it there as well.
- The owner said on December 29, 2026 that reports are filed as they are found. They go out under his name, from his own account
  there, a few at a time. Draw each once more before it is filed.

The books named here are made up and lie in `Fixtures/books`. They can be attached.

## Filed

- 11: https://bugs.gnucash.org/show_bug.cgi?id=799875, on December 29, 2026.
- 10: https://bugs.gnucash.org/show_bug.cgi?id=799876, on December 29, 2026. Resolved as fixed by Christopher Lam on
  December 30: it is in the nightly builds after that day, so run `scripts/` against one before the next release.
- 20: https://bugs.gnucash.org/show_bug.cgi?id=799877, on December 30, 2026.
- 8: https://bugs.gnucash.org/show_bug.cgi?id=799878, on December 30, 2026.
- 29: https://bugs.gnucash.org/show_bug.cgi?id=799879, on December 30, 2026.
- 37: https://bugs.gnucash.org/show_bug.cgi?id=799880, on December 30, 2026.
  An answer the same day names two talks about "nearest in time", 743753 and 799870. Read them before anything is added there.
- 31: https://bugs.gnucash.org/show_bug.cgi?id=799881, on December 30, 2026.
- 33: https://bugs.gnucash.org/show_bug.cgi?id=799882, on December 30, 2026.
- 2 was known already: https://bugs.gnucash.org/show_bug.cgi?id=794668. So was 17: 799754, a wish. Look at 798211 before 22, at 799532 before 3
  and at 799527 before 23 is filed. 16 needs the exact amounts of its accounts.

## The list

### 1. Trial Balance, work sheet: the net income stands under Adjustments instead of Income Statement

`reports-desktop.gnucash`, Trial Balance, variation "work sheet", January 1 to December 31, 2026, one level of subaccounts.

The Income Statement columns add up to $1,150.25 and $1,941.23. The line "Net Income" should bring the debit side to $1,941.23 with
$790.98 there, as it does in the last line. The $790.98 is drawn in the debit column of Adjustments, whose own total does not have it.

### 2. Trial Balance, work sheet: with more than one level the first amounts leave their columns

The same, with all levels of subaccounts. The heading "Trial Balance, Debit" is in the sixth column, but the amounts for it are in the fourth
(Cash $79.75, Bank $7,420.00). The other eight columns are right.

### 3. Transaction Report: "Don't change any displayed amounts" changes them

`ledger-desktop.gnucash`, accounts Sales and Rent, 2026, single amount column, Sign Reverses "None". The sales are drawn as $450.00,
$120.50, $250.00 and $300.00, the same as with "Credit Accounts", and their total as -$1,120.50. With "None" the lines should be negative too.

### 4. Transaction Report: a week starts on Saturday west of Greenwich

The Bank account, by date, subtotals by week. With `TZ=UTC` or `Europe/Berlin` the first week is 12/28/2025 – 1/3/2026, Sunday to
Saturday. With `TZ=America/Chicago` it is 12/27/2025 – 1/2/2026, and an entry can fall into another week.

### 5. Transaction Report: the order of numbers depends on the other key

Accounts Bank, first key reconciled status, second key number: 104, 105, 11, 13 (and 102 before 7), as if they were words. The same happens beside a date
or the notes.

### 6. Transaction Report: a descending register order does nothing below the reconciled status

First key reconciled status, second key register order: ascending and descending give the same page. Below a date or a description it
works.

### 7. Options that change nothing

"Depth limit behavior" of the Account Summary (with one, two and three levels), "Account Display Depth" of the Cash Flow, and "Totals" of the
General Journal: the page is the same with each choice.

### 8. Customer, vendor, employee and job reports: the ages do not keep to their headings

`party-desktop.gnucash`, Job Report of "New roof" (J1), whose invoice was due on March 31, 2026. Until April 30, 30 days later, it is drawn under
"31-60 days", until May 30, 60 days later, under "61-90 days", and until June 29, 90 days later, under "91+ days". One day earlier each is right.

### 9. The same reports: a memo stands twice when a payment has two sides

`party-desktop.gnucash`, Customer Report of "Bob & Sons" (C2): the payment of February 20, 2026, of which a part was paid ahead, is described as
"Too muchToo much".

### 10. Balance Forecast: what is scheduled for the first day counts twice

`schedule-desktop.gnucash`, account Rent, start April 1, 2026, end May 31, 2026, interval half a year. In the book are $1,200.00. Scheduled are $10.00 for
February 28 and April 28, and $1,200.00 for April 1 and May 1, which makes $3,620.00. It is drawn as $4,820.00. With March 31 as the start it is right.

### 11. Budget Balance Sheet: what is planned for equity counts the wrong way round

`budget-desktop.gnucash`, budget "Year 2026", which plans $250.00 of drawings and $80.00 of new capital. The two accounts are drawn right, as -$250.00 and
$5,080.00. "New Equity" should be the new earnings of $1,700.50 less $170.00, which is $1,530.50. It is drawn as $1,870.50, "Unallocated Assets" leave the
$170.00 out, and so the report says $8,931.00 of assets and $9,101.00 of liabilities and equity. Both should be $8,761.00. Without a plan for equity both sides agree.

### 12. Income Statement (Multicolumn): a closed year has no profit

`reports-desktop.gnucash`, start January 1, 2025, end December 31, 2026, period one year. The entries that close 2025 are counted, so its net income is $0.00.
The Income Statement and the Profit & Loss leave them out, and say what the year really brought. With half a year as the period, the second half of 2025
shows -$1,500.50 of income. There is no option for it, and nothing says so.

### 13. Scheduled transactions: while one is postponed, the ones after it are offered again

`formula-desktop.gnucash`, "Growing", on April 30, 2026: March 5 and April 5 are due. Postpone March, create April. Ask again: March is postponed, and April
5 is to be created once more, though "last" says April 5. Creating it enters it twice. It ends when March is created. Seen by calling
`gnc_sx_get_instances` and `gnc_sx_instance_model_effect_change` of 5.16, as the assistant does; not yet tried in the window itself.

### 14. Formulas of scheduled transactions: a missing bracket drops what stands before it

"2 * (3" is 3, "1 + (2" is 2, and "19.99 + ((3)" is 3, with no word that something is wrong. What is entered is a wrong amount.

### 15. The same: a long formula can end the program

`(360) * .75 / ipmt(0.06/12 : 12:360 : 1200 : 0 : 1) * +rate / 1 / 7.125 / ppmt(0.01 : 1:360 : a * 100 : 50 : 1)`, with rate 1/200 and a 5/2, ends in an
uncaught `std::overflow_error`, "Constructing GncInt128 with uint64_t 16298379523124798448 which is too big".

### 16. Future Scheduled Transactions Summary: "i" is always 0

`formula-desktop.gnucash`, "Growing" says "100 + i * 2.5", and is entered as $107.50 on March 5 and $110.00 on April 5, 2026. The report counts $100.00
each time. The interest of a loan is wrong the same way.

### 17. Tax Schedule Report: a closed year has nothing to tax

`tax-desktop.gnucash`, 2026: the entry of December 31 that Close Book makes (it has `book_closing`) is counted. "Gross receipts" falls from $1,460.00
to $5.00, and rent from $900.00 to $0.00, in the report and in the TXF file.

### 18. Tax Schedule Report: an estimated tax paid on March 1 is in no year

For January 1 to December 31, 2026 the payments of line 521 are taken from March 2, 2026 to the end of February 2027, and for 2025 those from March 2, 2025
to February 28, 2026. One of March 1, 2026 is in neither.

### 19. TXF export: sales of securities have no amounts

Line 323 ("Long Term gain/loss - security") gets a TD and a TS record without the security, the days, the cost and the sales, which the format demands.

### 20. Balance Sheet: the two sides differ when an expense in another currency was paid in the book's own

`currency-desktop.gnucash`, December 31, 2026: total assets $25,112.33, total liabilities and equity $25,111.73. The lunch of 20.00 euros was paid with
$23.00, and is worth $23.60 at the day's price. "Unrealized Gains" leaves out what such an entry gained or lost. Without it both sides agree.

### 21. Income Statement: the net income can be a cent off

`currency-desktop.gnucash`, 2026, average cost: total revenue $4,913.73, total expenses $487.95, net income $4,425.77 instead of $4,425.78. The euros of
both sides are taken from each other before they are turned into dollars.

### 22. Equity Statement: capital, its increase and the new capital do not add up

`currency-desktop.gnucash`, April 1 to August 31, 2026, price nearest to the report's date: capital $23,749.14, increase in capital $1,572.75, capital at
the end $25,306.14, which is $1,557.00 more. "Unrealized Gains for Period" is off by the same.

### 23. Multicolumn statements: a price of the last day does not count with "Last up through report date"

`currency-desktop.gnucash`, Income Statement (Multicolumn), 2026 by quarters, common currency: the euro of March 31, 2026 at $1.15 is not used for the
column that ends on that day, but the one of January 10 at $1.10. The Income Statement of the same days uses $1.15. The Transaction Report with a common
currency leaves out a price of the day itself too.

### 24. Multicolumn statements: average cost and weighted average leave out what they can turn

The same book, December 31, 2026, average cost, common currency: 100 pounds bought for $130.00 stay pounds. The Balance Sheet and the charts say $130.00.

### 25. Charts of income and expenses: with average cost, an entry of the next day changes the rate

The same book, Income Over Time, 2026 by quarters, average cost: April to June is $935.97. Without the lunch of July 1 it is $935.55.

### 26. Posting an invoice without an exchange rate leaves it half posted

An invoice in euros with a line for an income account in dollars, and no price on it. `gncInvoicePostToAccount` says "Multiple commodities with no price"
and returns nothing, but the invoice keeps a posting date and a lot, without a transaction, and is saved like that. Seen by calling the library
of 5.16. The window asks for a rate first, so it was not seen there.

### 27. Balance Forecast: a scheduled transaction between two currencies counts on one side only, and in the wrong currency

`currency-schedule-desktop.gnucash`, "Euros each month": $110.00 from Bank to Euro bank, on the 20th from May 20, 2026. In the forecast for May 30, 2026 the
Euro bank has 110 euros more, and Bank has nothing less. The Future Scheduled Transactions Summary says the same. When it is entered, GnuCash asks for the
rate and does both sides right. The reports could use the price of the book, or say that something is missing.

### 28. Investment Portfolio: the price beside a value is not the one that the value was made with

`currency-desktop.gnucash`, Investment Portfolio, December 31, 2026, most recent price: 33.333 shares of FUND stand there with a price of €13.40 and a
value of $500.00. The value comes from another price, $15.00 of May 20. €13.40 would be $527.06.

### 29. Advanced Portfolio: one fee for two kinds of shares is counted twice

`portfolio-desktop.gnucash`, December 31, 2025. On February 18, Pine Paper for $100.00 and Quince for $300.00 are bought in one transaction with a fee of
$4.00. Each of the two gets the whole $4.00, in its basis, in Money In and in Brokerage Fees, and so do the totals. Fees that belong to both could be
divided by what each had cost.

### 30. Advanced Portfolio: shares that were sold before they were bought have no basis

The same book, Nutmeg: ten sold for $498.00 after fees on April 14, six bought back for $240.00 on July 14. All $498.00 count as realized gain, and four shares that are still
owed have a basis of $240.00 and an unrealized loss of $408.00. The total gain of $90.00 is right. Of it $58.80 is realized and $31.20 is not.

### 31. Investment Lots: without a price, everything counts as lost

`lots-desktop.gnucash`, Investment Lots from January 1, 2023 to November 30, 2024. There is no price of any share by then, and the report says "No price
found". The ten shares of Alder 1, bought for $1,000.00, still get an unrealized loss of $1,000.00 and -100.0%, and the grand total counts all of
them as lost. These cells could be blank, and the total could say that a price is missing.

### 32. IFRS weighted-average report: costs of buying add to the gain when they are not capitalized

`average-desktop.gnucash`, Alder Mills, all of 2024 to 2026, "Capitalise purchase commissions" off. On February 1, 2024, 100 shares are bought for $1,000.00 with
a fee of $10.00. The report shows a gain after commission of $10.00 and a net profit so far of $10.00 for that purchase. Both should be -$10.00.

### 33. IFRS weighted-average report: a purchase whose fee is in the fees account costs nothing

The same book, Birch Rail. 100 shares are bought for $2,000.00, and the $8.00 fee goes to the chosen Fees account. The line says "Unknown", the cost stays
at $0.00, and later all $2,200.00 of the sales count as gain. The gain should be $200.00 before fees. Nutmeg shows the same for short sales. The purchase could be
recognized, or the report could say that its totals are incomplete.

### 34. IFRS weighted-average report: euros are shown as dollars

The same book, Elm Export with the euro accounts, report currency USD. The shares were bought for 1,000.00 euros. The columns say "USD", an exchange rate of 1.00
and $1,000.00, though the transaction is in EUR and the book has a rate of 1.10. With EUR as the report currency the same purchase becomes 909.09 euros.

### 35. Scrubbing an account of shares writes down gains that are in the book already

`portfolio-desktop.gnucash`, Birch Rail, "Scrub Account" in the lot viewer. The sale of September 4, 2025 has its gain of $1,500.00 in the same transaction, against Gains,
as the manual shows. Scrubbing adds another transaction for $1,500.00 against Orphaned Gains, so the income of the year is $1,500.00 too high. The same happens to Cedar
Tools and Rushes. It could take over the side that is there, or ask.

### 36. Scrubbing an account of shares takes a stock split for a purchase that cost nothing

The same book, Dogwood Bank. 30.975 shares become 92.925 on August 7, 2025. Scrubbing puts the 61.95 new ones into a lot of their own with a cost of $0.00. The sale of 40
shares then has a loss of $712.50 on the first lot, a loss of $23.16 on the second and a gain of $146.66 on the third: together $589.00 lost. Each old share cost $40.00, so
a new one cost $13.33, and the sale at $16.25 has a gain of about $117. The merger of Fir Resorts becomes a sale for nothing, with a loss of $1,200.00.

### 37. Budget Flow counts other currencies at the end of the next period

`currency-budget-desktop.gnucash`, "Year 2026" by quarters, Budget Flow for period 1 with "Nearest in time" or "Last up through report date". The 400.00 euros planned for
Paris count at $1.2025, the price of June 30, 2026. The period ends on March 31, whose price of $1.15 is in the book. Period 2 counts at the price nearest to September 30.
The total of the expenses is $591.00 and should be $570.00.

### 38. The German tax report leaves out input tax on asset accounts and writes a field more than once

`germany-desktop.gnucash`, with the program in German. Input tax booked on an asset account that has a tax code is missing from the report, though the usual German charts keep
it there. When two accounts have the same code, the field stands in the output once for each account in place of one total. Purchases come out below zero. For a quarter the
period is 1, where the form wants 41 to 44.

### 39. German tax report: the file has the top of a reduced fraction instead of cents

GnuCash 5.18 in German, an income account with the tax code K36 and one entry of 1,234.50 euros, "Tax Report / TXF Export", export "XML für Elster". The file says 2469, the top of
2469/2. With 1,234.57 euros it says 123457. The report itself explains that the decimals are written without the comma, so the first should be 123450.

### 40. German tax report: one account with an unknown code stops it

The same report with an account whose code is K12: the export ends with "render-txf-account: In procedure =: Wrong type argument in position 1: #f". An expense account with K81 or
an income account with K66 stops it, too.
