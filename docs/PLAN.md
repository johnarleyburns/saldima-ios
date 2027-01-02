<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Plan: the whole book on the iPhone

Decided by the owner on 2026-12-24:

- The app is a complete GnuCash-compatible book. No sign-in, no subscription, no hosted books.
- **No App Store release before full parity** with desktop GnuCash, apart from the two exceptions
  below. TestFlight builds go on as before. Said again on 2026-12-30: nothing is submitted until all of it is there,
  a person's own reports in Scheme and every language of the store included. See section 8.
- **Support purchases only.** They never unlock anything.
- The hosted service is closed; its stored data stays until the owner says otherwise.

The parity list is `docs/plans/gnucash-parity.md` in the web repo. It leaves out reports written in Scheme and bank protocols other than SimpleFIN;
the owner has since put the first (5.2) and FinTS for German banks (6b.1) into the first release.

- **The Gronewald books are the gold standard** (2026-12-24). A large book must be handled quickly and
  be right to the cent, proven by tests written first. See "The gold standard" in `CLAUDE.md`.
- **Whatever goes in can come out.** "Save a copy to Files" holds the GnuCash file, every receipt and
  every statement. A feature that keeps a new kind of file adds it to that copy in the same PR.

## 1. Books on the phone

- [x] 1.1 Bring back the engine (`SaldimaBook`) from before #130, with its tests.
- [x] 1.2 Crash-safe saving, and the book kept as it was before each of the last 20 sittings.
- [x] 1.3 The owner downloaded his books on 2026-12-24 and closed the hosted service, so nothing is
  copied from it. The app opens the downloaded file instead. Its receipt photos and statement files
  are not in that file; they are still in the closed service's storage.
  He has those files elsewhere and does not need them from there (2026-12-24).
- [x] 1.4 `LocalBook`: answers the calls today's screens make, from the book on the phone.
- [x] 1.5 Bank refresh from the phone to SimpleFIN, with the waiting list and matching from the web.
- [x] 1.6 First launch without sign-in: open a file.
- [x] 1.8 Gold standard: every number right in the Gronewald books, and the full one opens in seconds.
- [x] 1.9 Desktop GnuCash opens what the app writes, without complaint and with the same balances. CI
  asks the real engine (`scripts/desktop-check.py`).
- [x] 1.6b Start from a template, or look at a demo book.
- [x] 1.7 Remove sign-in, subscription and server code.

The website and the MCP connector were closed on 2026-12-24, at the owner's word. Nothing stored there
was deleted. Deleting it needs his word again, after the receipts are dealt with.

## 2. Backups and desktop exchange

- [x] 2.1 Backups by themselves into a folder of the person's choice, locked with a password if they
  like (the public `age` format, so any computer can open them), and opened again with receipts,
  statements and bank list. The front page offers it, and warns when the last one is a week old.
- [x] 2.1b Enter an expense, an income or a transfer without a receipt, and change or delete what is
  there, under the "+" of the front page and of each account (asked for by the owner, 2026-12-25). A
  side that was reconciled loses its mark when its account or amount changes, as in GnuCash.
- [x] 2.1d The front page's balance sheet and income statement open in full, for any day or period, and
  every account in them opens (asked for by the owner, 2026-12-25). Printing and exporting come in 5.
- [x] 2.1c The rest of GnuCash's register: splits with any number of lines, memos, notes and number, copy
  an entry, void and unvoid. Entries in another currency: see 6.4.
- [x] 2.2 Keep a book in step with a GnuCash file in Files or iCloud Drive. Never over someone else's
  change: when both sides have something new, or desktop GnuCash saved without what the phone wrote, the
  person chooses, and the other version stays as a book of its own. Merging both by itself may come later.

- [x] 2.3 "Link your bank account" when a book is first opened or added, with "Not now" (asked for by
  the owner, 2026-12-25). SimpleFIN is an open protocol, and other services hand out the same setup
  token, so one connection serves them all: SimpleFIN Bridge in the USA and Canada, Synci in Europe, the
  UK and New Zealand, Redbark in Australia, BankSync in most of these, Lunch Flow in Brazil and parts of
  Asia. Free ways that need code of their own, if they are ever wanted: Akahu personal apps (New
  Zealand), Meu Pluggy (Brazil), Enable Banking (Europe, the hardest to sign up for).

## 3. Statements, assistants and support purchases

The owner's most laborsaving use (2026-12-24): give a large model a year of bank and card statements,
and get them imported, categorized and reconciled month by month. The app must do this with the
optional connection to Apple's cloud model or to the user's own provider. The on-device model is too
weak and is not offered for it.

The model does only what needs a model: it reads the pages and suggests categories. The app does the
rest, the same way for every provider, so no total depends on a model's arithmetic.

- [x] 3.1 Statements without an assistant: import CSV, OFX and QIF, several files at once, keep the files
  in `statements/`, review their lines like those from the bank service, and reconcile an account with a
  statement. What the bank has confirmed is marked cleared, and is ticked already when reconciling.
- [x] 3.2 One port for all assistants, asked for permission before the first use, with the user's own
  Claude, OpenAI or OpenCode key. Its first use: categories in Review for names that the book has never
  seen. Only names are sent, long numbers are taken out, and doubtful answers are marked.
- [ ] 3.3 Apple's cloud model behind the same port. The code is there and switched off (`SaldimaAppleCloud`)
  until Apple grants the owner the entitlement; then it is tried on his statements, and stays only if it
  is good enough. The on-device model is not used: the owner tried it, and it is too limited.
  Its context is 32K tokens and it has a daily limit,
  so it gets one statement at a time, and long ones in parts.
- [x] 3.4 A year of statements (done on December 25, 2026, but for the owner's own year on his phone, and for
  going on by itself after a lock: the same files are picked again, and those that were read are not sent again):
  - Pick many files at once, one account after the other. PDF text is taken on the phone, and scans are
    read there too, so no picture of a statement leaves it.
    Account numbers are hidden before text is sent, and file contents are never taken as orders.
  - The model returns the period, opening balance, closing balance and rows. The app checks that they
    add up to the cent. If not, it asks once more, then shows the difference.
  - Each month must open where the last one closed. A missing or doubled statement is named.
  - What is in the book already, also from SimpleFIN, is matched and not added again. A card payment is
    one transfer, not an entry on each statement.
  - Categories come from the book's own history first. Only the unknown names go to the model, with the
    list of accounts. Doubtful ones are marked.
  - Review by account and month. One tap saves a month, another saves every month that balances. A
    month that does not balance to 0.00 is never marked reconciled.
  - It goes on where it stopped after a lock, a lost connection or a used-up daily limit. The whole
    run can be undone.
  - Done when: a year made from the Gronewald bank account, split into 12 statements and with those
    entries taken out of the book, comes back with every amount, date and reconciled balance right, and
    never a wrong total when the pretend model leaves out, doubles or misreads rows. Then the owner's
    own year, on his phone, gives the result he got before.
- [x] 3.5 Questions about the book, and entries proposed by an assistant. A question is typed in Find. The assistant says what it wants to see (statements, entries),
  the app looks it up and adds it up, six times at most, and nothing can be written. An amount in the answer that was not looked up is asked about once, and
  then marked. A proposed entry opens the usual form, and only a person saves it. Done when the owner has tried it with his own key.
- [ ] 3.6 Siri, when Apple opens it to App Store apps.
- [x] 3.7 Support purchases: More, Support Saldima. One gift that can be given again, and unlocks nothing. The product itself is made by the owner in App Store
  Connect (`docs/testflight.md`).

## 4. Business

- [x] 4.1 Customers, vendors, invoices, bills, payments, and import from a CSV file. GnuCash itself opens what
  the app wrote and is asked for every total, open amount, due day and payment (`scripts/desktop-check.py`).
  The CSV columns are GnuCash's own, or any order with headings (`docs/invoice-csv.md`).
- [x] 4.2 Cash or accrual, a setting that the book itself keeps. On the cash basis an unpaid invoice is in no
  account, and the payment posts it on its own day. A part that is paid is posted as an invoice of its own
  ("1001-1") and shown as one with the rest. A bank deposit or withdrawal in Review can pay an open invoice or
  bill, and one that is in the book as income already can become the payment, so nothing counts twice.
- [x] 4.2b What is due, by how late it is (GnuCash's steps) and by who owes it, and one deposit or withdrawal for
  several invoices or bills, the last of them in part. An unpaid one keeps its due day in the slot `saldima/due`;
  without one the app takes 30 days, as it does when it posts.
- [x] 4.3a Sales tax and discounts on lines, typed or from a CSV file. GnuCash itself posted 420 made-up invoices
  (`scripts/tax-answers.py`), and the app puts the same cents into the same accounts. A posted invoice keeps the
  rate it had, in a hidden copy as GnuCash makes it. On the cash basis, a part paid is a part of the tax.
- [x] 4.3b Credit notes: given back in money, or used for an invoice, with GnuCash's own kind of transaction between
  the two. Payment terms, also for a customer. A posted invoice keeps the terms it had.
- [x] 4.3c Payments of more than is open. The rest stays with the customer, and pays a later invoice. On the cash
  basis it is income once an invoice uses it.
- [x] 4.4a Invoices, bills and credit notes as a PDF, to print or to send. A page says what GnuCash's own "Printable
  Invoice" says for the same book (`scripts/print-answers.py` runs the program and writes it down): no notes unless
  asked for, and never the name of a bank account. Whose business it is lies in the book where GnuCash keeps it. The
  pages are HTML that is laid out on paper, as the reports of 5.1 and 5.2 will be. Money that a customer paid ahead stays
  a credit in Accounts Receivable, and is income once an invoice uses it, on the cash basis too, just as GnuCash has it
  (owner, 2026-12-27: "just follow exactly what gnucash does").
- [x] 4.4b Jobs for customers and by vendors, with GnuCash's own number and reference. An invoice for a job can be
  posted, paid and taken back like any other, and GnuCash reads both (`scripts/desktop-check.py`).
- [x] 4.4c Employees and their expense vouchers, posted as GnuCash 5.5 posts them (tried 2026-12-27, and compared in
  `scripts/desktop-check.py`): what the employee paid is owed, and each line paid with the card of the business is a
  charge on that card. GnuCash takes the sales tax of a card line for paid by the employee. The app posts such a line
  the same way, but offers no sales tax for it. A printed voucher says what the card paid, which GnuCash's page does not.
- [x] 4.4d Lines of a bill or voucher that a customer, or one of the customer's jobs, pays for. They are offered on the
  next invoice, with a price of their own there, and stay on the bill, as one line in the book like GnuCash has it.
  While an invoice has one, the bill cannot be changed. An employee's rate and hours per day, which GnuCash only offers
  as a first price for a line, stay as they are.

## 5. Reports and budgets: the remaining reports, charts, PDF and CSV

- [x] 5.1a The numbers of the first five: Balance Sheet, Income Statement, Profit & Loss, Account Summary, Trial Balance.
  162 pages with many sets of options have the lines that GnuCash draws (`scripts/report-answers.py`).
- [x] 5.1b Their screens: one list of reports, options behind one button, PDF and CSV. And Equity Statement and Cash
  Flow, compared in the same way.
- [x] 5.1c The Transaction Report, the General Ledger and the Reconciliation Report: 317 pages the same as GnuCash's.
- [x] 5.1d The General Journal, the Register (from an account's page) and the Income and GST Statement with the forms of
  Australia and the UK: 110 pages the same as GnuCash's.
- [x] 5.1 All of GnuCash's standard reports, written anew, none of its files copied (owner, 2026-12-26). The 62 are
  listed in `docs/REPORTS.md`, with how each is compared with the program. No release before all are ticked.
- [x] 5.1e Scheduled transactions, which the plan had forgotten. The engine reads and writes them as GnuCash does, with several rules in one
  plan, weekends and a limited number (`scripts/forecast-answers.py`, 206 answers the same), and desktop GnuCash carries out what the app wrote.
  They are written in the form for an entry, wait under Review, and the balance forecast looks ahead.
- [x] 5.1f Formulas in them: worked out as GnuCash does, with the payments of a loan (`scripts/formula-answers.py`, 946 formulas and 19 plans), and
  letters are asked for where the plan waits. The ones that were postponed on the desktop come by themselves.
- [x] 5.1k Formulas typed in the form for a scheduled entry, and a loan from three numbers: what is owed, the interest, and how many payments are left.
- [x] Schedules in other currencies (6.2e).
- [x] 5.1g Budgets: the six reports in the engine as GnuCash draws them, and a page with one period at a time, what was planned, what happened and
  what is left. Amounts and notes for one period or several, and a budget that begins with last year.
- [x] 5.1h The budget reports under Reports: the budget report with each period in the spreadsheet, the planned income statement and balance sheet, one
  period by account, and a budget over time.
- [x] 5.1i Changing the days of a budget, a copy for the next year, and the signs of budgets from before GnuCash 3.8, turned around by the rule
  that GnuCash follows (`scripts/budget-signs.py`, 1,750 random budgets the same, 250 of them kept).
- [x] 5.1j Statements side by side: the balance sheet and the income statement with a column for each week, month, quarter, half year or year, in
  one table whose names stay in place, on paper and as a spreadsheet.
- [x] 5.1l Invoices in three styles, the Transaction Breakdown Report, and the American tax return: each account on its line, the report, and the
  file for tax programs (TXF)
- [x] 5.1m Schedule C (owner's word of December 31, 2026). A book says what it is for: a sole proprietorship, a business of a married couple
  (qualified joint venture), private money, or both together (`TaxSettings`, kept beside the book in `tax.json`). A button suggests a line for each
  account by its name (`SaldimaBook/TaxGuess.swift`), as a list to check first. The report follows the form with its sums, for a couple with a column
  for each spouse (`SaldimaBook/ScheduleC.swift`), and the TXF file then holds a form for each. Depreciation, energy efficient buildings and the home
  office have no number in TXF: the GnuCash file has them as "only in the report", and which line it is stands in `tax.json`.
  Open: contributions that are transfers (IRA, HSA), and stock at the beginning and end of the year (lines 35 and 41).
- [x] 5.1n Depreciation and rentals (owner's word of December 31, 2026). Buildings, furniture and machines
  are on a list of their own, kept beside the book. What goes off in a year follows the tables in Appendix A of
  IRS Publication 946 (5, 7, 15, 27.5 and 39 years, with the mid-quarter tables), after section 179 and the special
  allowance; the same each month for other countries. One tap makes the entry of the year. A book can be for rental
  property, and then goes on Schedule E. The page for couples says when an LLC counts: only in the nine states with
  community property (Rev. Proc. 2002-69). Not in it: the limits for cars and for section 179, the recapture on a
  sale, passive losses, several houses in columns of their own.
- [x] 5.1o What is left of the American taxes (owner's word of December 31, 2026: "lets not forget about the remaining
  irs tasks"). Next after the languages of 8.3b, each by the IRS's own forms and instructions, for 2025 and for 2026:
  - [x] the forms of 2026 where they differ: interest on a loan for a vehicle has its own line (Schedule C 16b, with the
    other interest on 16c; Schedule E 13a, with the other interest on 13b). A report goes by the form of its year;
  - [x] each rental house by itself: Schedule E with a column for each property (A, B, C), its address, its kind, the
    days rented and the days of personal use;
  - [x] the yearly limits: section 179 (the most, and where it begins to shrink) and passenger cars (section 280F).
    2026 (Rev. Proc. 2025-32 and 2026-15): section 179 $2,560,000, shrinking above $4,090,000, $32,000 for a heavy SUV; a car
    of up to 6,000 pounds $12,300 in the first year ($8,000 more with the special allowance), then $19,800, $11,900 and
    $7,160 a year. 2025: $2,500,000, $4,000,000, $31,300; $12,200, $19,600, $11,800, $7,060. Both times the share of business
    use; with half or less of it only the straight line over five years;
  - [x] a thing sold or given up: its gain or loss, and the recapture of depreciation (Form 4797, sections 1245 and 1250);
  - [x] rental losses: the passive loss limit and its special allowance (Form 8582);
    Each house: its loss carried from the year before, and whether the owner works in it with stays of 7 days or less (then it is
    no rental for this limit). For the year: modified income and how the return is filed. Overall per house = line 21 less what was
    carried; the allowance is half of 150,000 less the income, at most 25,000 (half of all that for a separate return, living apart;
    nothing when living together); what is not allowed is divided by the overall losses, makes line 22 and goes to the next year;
  - [x] Schedule C part III, lines 35 to 42: what was in stock at the beginning and the end of the year;
  - [x] payments to an IRA or an HSA that are transfers, not expenses, for a person's return.
- [x] 5.2a The language itself, in `SaldimaBook/Scheme`: what Guile 3 answers to 303 lines (`scripts/scheme-answers.py`), with exact fractions, macros,
  exceptions and continuations. A file has no way to files, the network or the book; one that never ends or calls itself too often is stopped.
- [x] 5.2b What report files call, in `SaldimaBook/Scheme`: the book to read, questions about it, options, days, amounts, rates and pages of tables, text
  and charts. 316 lines and two pages with every kind of part are worth what GnuCash 5.16 says (`scripts/report-file-answers.py`).
- [x] 5.2c The page in the app: a file is added under Reports, its options and its text can be seen, and the page is drawn without any program, picture or
  link that leads outside. It is read only, and one file, `FileReportView.swift`, with two places in `ReportsView.swift` to leave out if Apple objects.
- [x] 5.2d Customers, vendors, jobs, invoices with their lines and taxes, lots and budgets: 120 more lines the same as GnuCash.
- [x] 5.2e Reports that other people published for GnuCash: 34 in 17 collections on GitHub were tried on 2027-01-01, with four books. 24 draw, one draws when
  its style sheet is added with it, and nine call functions that GnuCash 5.16 no longer has either. They were only read by our own interpreter on a
  test machine, and nothing of them is in this repository. What they lacked is there now: `match`, `cond-expand`, srfi-19, records, accounts as a tree
  (`SchemeMore.swift`), about 60 more lines the same as GnuCash, and reports in several files, which are chosen at once.
- [x] 5.2 Reports in Scheme (`.scm`) that a person loads: their own, or those of their own GnuCash (owner,
  2026-12-26). And saved report settings. This needs an interpreter of
  our own for the part of Guile and of the report functions that such files use, behaviour only, no code from
  GnuCash. It reads the book and draws a page; it gets no network, no files and no writing. The person picks the
  file and can see its text: Apple's guideline 2.5.2 forbids code that is downloaded to change the app, and has
  been applied to script runners too, so this can be refused at review and must be easy to leave out.

## 6. Investments and currencies: currencies without cents or with three decimals, securities, lots, gains, splits, trading accounts, quotes
- [x] 6.1 The balance sheet, the income statement and the account summary count accounts in other currencies and shares, by any of GnuCash's five
  sources of prices, with what is in them in their own unit (`scripts/rate-answers.py`, 2,268 rates; `scripts/currency-answers.py`, 126 pages).
- [x] 6.2 The same for the front page with its two statements, the trial balance, the equity statement and the cash flow (88 more pages).
- [x] 6.2b The same for statements side by side, and for the charts of net worth, income, expenses, assets and debts
  (`scripts/currency-column-answers.py`, 160 pages). Each column and each point counts at its own last day.
- [x] 6.2c The same for lists of transactions, with the amount in the account's own unit beside it, and for the charts of cash flow, average
  balance and weekdays (`scripts/currency-ledger-answers.py`, `scripts/currency-flow-answers.py`). A list of accounts that are all in one
  other currency is in that currency.
- [x] 6.2d The same for budgets, which are planned in the account's own currency, the breakdown and the general journal, which have each
  account in its own unit (`scripts/currency-rest-answers.py`), the tax return and the sales by customer.
- [x] 6.2e The same for the sales tax report and the forecast (`scripts/currency-plan-answers.py`), and scheduled transactions in any currency.
  One between two currencies is entered at the nearest price of the book, where GnuCash asks for a rate each time.
- [x] 6.3 The prices themselves, under Settings of a book that has a use for them: a list, entering, changing and deleting one.
- [x] 6.4a Entries between accounts in two currencies, by hand: the amount is in the currency of the account that pays, and the other one
  gets its own, filled in at the nearest price of the book. As in GnuCash the book keeps what was paid as a price of that day.
- [x] 6.4b Accounts by hand, in any currency with cents or with none: add one with an opening balance, change its name, kind, place,
  currency, number, description and notes, hide it, and delete it. Kinds and places follow GnuCash's own rules. What is in a deleted one goes
  to another account, and those below it move up. Budget numbers of a deleted account are not moved.
- [x] 6.4c Reconciling, importing statements into and linking a bank to accounts in other currencies. What goes to an account in another
  currency than the bank's is turned at the nearest price of the book, and refused when there is none.
- [x] 6.4f Invoices and bills in the currency of their customer or vendor, posted and paid as GnuCash does it, entry for entry
  (`scripts/make-currency-business-fixture.py`). An account in another currency gets its part at the nearest price of the book, and a
  payment from one can say what left it. A customer keeps the currency once there is an invoice.
- [x] 6.4d Shares: an account for a share or a fund, bought, sold, a dividend and a split, written as GnuCash's manual describes. The profit
  of a sale is worked out from the oldest shares (first in, first out) and can be typed over. Selling what one does not have and buying it back,
  return of capital and distributions, as its stock assistant writes them.
- [x] 6.4i Prices from the internet (owner, December 30, 2026): off until the person connects a free key of their own from Alpha Vantage, the
  service that GnuCash names in its own settings, and then only on a tap. A share is asked for when GnuCash's switch "Get Online Quotes" is on,
  which stays in the file; other currencies of the book always are, as there. Prices are kept as GnuCash keeps its own (`Finance::Quote`, type
  "last", the trading day), and one that was typed for the same day stays. A card on the front page offers it, only while the book holds shares
  with no price or one older than a week, one suggestion at a time, until Not now. Shares outside the US are looked up by a symbol with its market,
  pence become pounds, and nothing is kept in a currency that the service did not name. GnuCash asks many services through Finance::Quote; here it is one.
- [x] 6.4e Amounts of currencies without cents (yen, won) are shown and suggested without them, and a book can be kept in one.
- [x] 6.4g Taxes, discounts, loans and prices rounded to the smallest coin of their currency, whole yen say (`scripts/tax-answers.py JPY` and `KWD`).
- [x] 6.4h Amounts of currencies with three places (dinars) shown and typed with all three.
- [x] 6.4i The same in statements that are read from a file or a PDF.

## 6b. Banks outside the US

Desktop GnuCash does this with AqBanking, mostly for FinTS. SimpleFIN stays the way in the US.

- [x] 6b.1a The conversation with the bank (`SaldimaClient/FinTS`): signing in, ways of confirming (in the bank's app, a TAN, a picture), accounts,
  balances and entries as MT940 or CAMT, tested against a made-up bank. Never yet against a real one. The registration comes from the secret
  `FINTS_PRODUCT_ID` into the TestFlight build (`scripts/hide-registration.py`).
- [x] 6b.1b Linking and refreshing in the app (`GermanBank.swift`, `BankTalk.swift`): the bank's number and address typed by hand, one visit for all
  accounts of a bank, the PIN kept only when asked to, and forgotten as soon as the bank refuses it.
- [x] 6b.1c The bank's address from its number (`GermanBankList.swift`), out of the list that came with the registration. It stays out of this repo and
  reaches the TestFlight build as the secret `FINTS_BANKS` (`scripts/german-banks.py`). Without it the address is typed.
- [ ] 6b.1d Somebody with a German account tries it. Then take out `bankSite` in the store texts.
- [ ] 6b.1 FinTS 3.0 with PIN and TAN for German banks, from the phone straight to the bank, nothing in between.
  The app must be registered with the Deutsche Kreditwirtschaft, which is free and takes weeks: owner's step.
  Sent on December 27, 2026. The number came on December 30, 2026, with the list of banks. Both stay out of this repo. Its rules:
  - It goes in full into the field for the product name of the segment HKVVB, and nowhere else.
  - It must not be readable in the public source. Our own builds may carry it, not in plain sight. Whoever builds Saldima from the
    source needs a registration of their own. So it comes from a secret of the TestFlight build (owner's step), and a build without it says so.
  - Banks take it over one by one, in days to several weeks. A bank that refuses it until then is not a fault of the app: say so there.
  Accounts, balances, transactions, and since January 2, 2027 a transfer (7.18). PIN in the Keychain, or asked each time.
- [ ] 6b.2 Enable Banking for about 30 European countries, not the UK or Switzerland. Its terms were read on
  December 27, 2026: free for private individuals, for accounts that they linked themselves, with an application and a
  key of their own, so the app needs no contract and no server. No business accounts, and nothing commercial. The number of
  accounts may be limited, and automatic use may not be excessive: only when the person refreshes. Since November
  2026 private users get help only from its AI assistant. Looked at again the same day, for how it would be built:
  - The person, once: an account there, a "Production" application with our return address, the key that the browser
    saves as `<application>.pem`, and "Activate by linking accounts" for each account.
  - In the app: open the `.pem` (its name is the application's number), choose country and bank, sign in to the bank in
    the browser, and come back. Two sign-ins at the bank in all: one there, one for the app.
  - The key signs a token of at most a day (RS256), which the phone can do itself. It stays in the Keychain, on this device only.
  - The way back has to be an `https://` address. A page on the project's site hands the answer on to the app. It must not
    count visitors or keep anything, and it changes nothing about "no server": it is a plain file.
  - The answer: `/auth`, `/sessions`, `/accounts/{id}/balances` and `/transactions` in pages. Accounts are known by
    `identification_hash`. A booked line is known by `entry_reference`, which can change when the bank corrects it: compare day,
    amount and words too, and read the last days again each time.
  - Many banks allow about four fetches a day without the person, then nothing for six hours. All of the past is often there only in
    the first hour after signing in, later 90 days: fetch everything at once then. Consent ends after 180 days at most,
    often 90, and can end earlier.
  - Others do it this way: Actual Budget, Firefly III, and Budgie, a phone app without a server like ours. Budgie did
    not ask first, and names the risk: the terms forbid commercial use, and do not say whether an app that guides its users is one.
  - Rules, whatever the answer: no application or key of ours, never behind a payment, private accounts only, never named as a
    partner or used in the store texts.
  - **Before it is built:** ask them whether a free app without a server may guide people to their own application, or the
    owner decides to go without asking.
- [ ] 6b.3 Akahu for New Zealand, with a person's own free app and token.
- [x] 6b.4 The file formats of banks elsewhere: CAMT.053 and MT940 (see 7). This is the way for Switzerland,
  whose bLink is only for companies with a contract, and for all countries without a service of their own.
- [ ] 6b.5 Meu Pluggy for Brazil: free for a person's own data, up to five connections.
- [ ] 6b.6 Banks that hand their own customers a key, one small reader each, for the countries with nothing else. All free:
  - Starling (UK): read-only key that does not expire, also for business accounts. Its FAQ forbids asking customers for
    their keys, so ask Starling first.
  - monobank (Ukraine): key from the bank's site, 31 days for each question, one question a minute.
  - Up (Australia): key for personal use, not to be handed on. It would stay on the phone. Ask first as well.
  - Investec (South Africa): a key for each account, read only if wanted.
  - Not bunq: its key can also pay, and its site says that only the dearer plans have one.
- What stays with files and SimpleFIN-like services for now:
  - Canada: SimpleFIN Bridge. The law for open banking was passed in March 2026, most of it is not in force yet, and it is
    for accredited companies.
  - UK and Australia beyond those banks: the law gives access only to authorised companies. Synci, Redbark and BankSync are
    the paid ways.
  - India: the account aggregators hand data only to regulated companies.
  - Japan: a bank's interface needs a contract with it, and that is for companies.
  - France, Italy, Spain and the other EU countries: Enable Banking (6b.2).
- Looked at on December 27, 2026 and left out: GoCardless Bank Account Data (once Nordigen, takes nobody new
  since 2025), Teller in the USA (free up to 100 connections, but for the maker's app as a whole, not for each
  person), and Woob in France, which signs in with the person's password on the bank's site.
  Which countries use GnuCash most was not found in numbers.

## 7. The remaining tools: year-end close, repair, formulas, forecast, loans, checks, MT940, SQLite

- [x] 7.1 Closing a year, as "Close Book" does it (`YearClosing.swift`, compared with what 5.16 wrote in its own window:
  `scripts/close-answers.py`). One entry for income and one for expenses in each currency, and accounts named after the currency below
  the chosen one when there are several. Taking it back deletes them, which GnuCash leaves to the person.
- [x] 7.2 Formulas, the forecast and loans.
- [x] 7.3 Check and repair (`BookRepair.swift`, compared with 5.16: `scripts/repair-answers.py`). It says what is wrong first. Where a
  side has no account, GnuCash loses it and the ones after it, and the app keeps them. What GnuCash does to the lots of invoices then is left out.
- [x] 7.4 Printing checks (`CheckLayout.swift`): the seven layouts of GnuCash, whose places were measured on what 5.16 printed
  (`Fixtures/answers/checks.json`), layouts of one's own, and GnuCash's `.chk` files in and out by their description in its guide. Pictures on
  checks are left out.
- [x] 7.5 MT940 (and MT942) and CAMT.052 to .054, also many in one ZIP (`ImportSwift.swift`). `Fixtures/statements` was read with
  AqBanking, too, which GnuCash uses: the same but for entries that are only announced, which it takes for real, and names of the newest form, which it loses.
- [x] 7.6 GnuCash's books in SQLite, with everything in them (`SQLiteBook.swift`), compared with the same books that GnuCash saved in
  XML (`scripts/make-sqlite-fixtures.py`). They are kept as XML from then on. Writing SQLite is left out: every GnuCash opens XML.

Found on December 30, 2026, when every screen was held against the menus of GnuCash and the parity list. None of these is on the phone yet:

- [x] 7.7 Finding entries by words, amount, dates, account and state, across the whole book, and finding an account by name (`Finding.swift`, the tab Find).
- [x] 7.8a Auto-clear, as "Find what adds up" in a reconciliation (`AutoClear.swift`). It ticks only when there is one answer.
- [x] 7.8b Renumbering subaccounts, and handing an account's colour or switches on to the ones inside. An account can have a colour, which
  the account list shows. Checked against what GnuCash 5.16 did with the same book.
- [x] 7.9 Shares and funds: a list of all of them, with name, symbol, market, ISIN and the smallest part. A change goes through the whole
  book, as with GnuCash 5.16. One that no account is kept in can be taken out.
- [x] 7.10 Lists as CSV: the account tree and the entries go out with GnuCash's columns (days as 2027-01-31, amounts as 1234.50), and accounts,
  prices, customers and vendors come in, with GnuCash's columns or with headings in any order. What each row would do is shown first. Other than
  in GnuCash, a kind of account that does not exist is refused, and a customer without a number changes the one with the same name.
- [x] 7.11a Limits for an account's balance, shown in the list of accounts; entries that are locked after so many days; the number in the side of
  the bank account ("Use Split Action Field for Number"). The last two are under Book options. All as GnuCash 5.16 keeps and shows them.
- [x] 7.11b A customer's credit limit, reminders of due bills, linked documents, and a plan of a loan's payments.
- [x] 7.12a Accounts only as a GnuCash file, which GnuCash's own "Export Accounts" also opens as; the display symbol of a share; a page on the web linked
  to an invoice or bill, also a posted one; an invoice copied as a draft of today; a loan calculator that works out any one of its numbers.
- [x] 7.12c A register: "Reverse…" enters an entry the other way round on another day and notes it on the old one as `reversed-by`, as GnuCash 5.16 does (it
  keeps the number, the notes and the memos, and nothing of it is reconciled); from an entry to the invoice it posts or pays; and an account's
  balances today, with all that is entered, cleared, reconciled, and the lowest that is to come.
- [x] 7.12d Reconciling: with the accounts inside (kept as GnuCash's `reconcile-info/include-children`), shares by their number, an entry for what is
  missing (instead of GnuCash's interest dialog and its "Balancing entry from reconciliation", which goes to Orphan), and from a line to its entry.
- [x] 7.12e "Add starting accounts…" for a book that has some ("New Account Hierarchy"), lines of an invoice moved up and down (within a day, because
  GnuCash sorts by the day first), and a page with everything that is linked to a file or web page.
- [x] 7.12f Budgets: filled in from the past (one account or all, the same for each period, rounded), many periods changed by an amount or a percentage,
  and what is left to plan ("Remaining to Budget"). Periods of another length than those offered stay as desktop GnuCash made them.
- [x] 7.12b GnuCash 5.16's menus gone through line by line: accounts, a register, invoices, budgets, reconciling, reports, files. An empty cell in a list of
  accounts now takes nothing away. Left out on purpose: replaying a `.log` file (the app keeps versions of the book instead), and what belongs to
  windows, tabs and toolbars.
- [x] 7.12g How reports look on paper, instead of GnuCash's style sheets: letters, color, shaded lines, the business and its logo at the top, prepared by
  and for, a text and the day below. It is kept beside the book with the look of invoices. And looking for a word within a report.

Found on December 31, 2026, when the 79 lines of the parity list were held against the code. These are the last ones:

- [x] 7.13a Receivable Aging and Payable Aging as reports: as of any day, by the due day or the own day, sorted by name, total or age, with what was
  paid ahead, and the addresses. Until now only today's sums stand beside the invoices.
- [x] 7.13b The lots of an account ("View Lots"): what is in each, its title and notes, entries put into a lot or taken out, empty ones made and deleted.
- [x] 7.13c Charts are drawn in the PDF of a report, on a page of their own before the numbers.
- [x] 7.13d The book's own default sales tax for customers and vendors (one customer's own is there); the rate of a job; rate and hours of an employee.
- [x] 7.13e The next number of invoices, bills, vouchers, customers and so on, and how it is written ("Counters").
- [x] 7.13f "Import Map Editor": not needed. Saldima learns from the entries of the book itself and keeps no list beside them, so a changed entry
  is a changed habit. The lists that desktop GnuCash keeps in a book stay in it as they are.
- [x] 7.13g Old prices removed all at once, up to a day ("Remove Old").
- [x] 7.13h How the date is written on invoices and checks ("Fancy Date Format").
- [x] 7.14 An audit of the whole book in "Check and repair" (`Audit.swift`): what is without a category, there twice, missing in a month, in another
  category than its like, far above the usual, below zero, or not on a statement. It works without an assistant. What somebody says is fine stays so
  (`fine.json` beside the book, also in its copies). An assistant can look at the same findings, at names with their sums, open invoices and
  reconciliations, and propose other categories. Only a person's tap moves anything (`move_sides`, all or none, never a reconciled side).

- [x] 7.15 What a second look at parity found (January 1, 2027):
  - files that know more than a bank (`LedgerFile.swift`): QIF with several accounts, categories, divided entries and shares, OFX of a broker, and GnuCash's
    table of entries with every side. Each name in the file goes to an account of the book or to a new one, as a trial first, and all with one save;
  - the columns of a table that nobody knows can be named;
  - the German tax report as the form USt 1 A (`GermanVat.swift`), with its fields from the official form for 2026 and 2027, and the XML for Winston. Checked
    against the report of 5.16 (`scripts/german-answers.py`). Different on purpose: GnuCash leaves out input tax on asset accounts, writes a field once for each
    account, and what was bought below zero;
  - Find looks through customers, vendors, employees, invoices and bills; an account can be searched, filtered, sorted and shown with those inside;
  - scheduled purchases of shares, with as many as the money buys at the nearest price, and the last weekday beside another day of the month;
  - private expenses in the books of a business, in the audit (`PrivateShops.swift`, and what was once booked as the owner's own).
  - receivable aging without customers who are no longer active, as in GnuCash 5.18.
- [x] 7.16 What the settings of GnuCash 5.16 showed when they were gone through one by one (January 2, 2027):
  - starting accounts from a file (`AccountsFile.swift`): the lists that come with GnuCash for 40 countries (all 454 files of 5.16 were read), what it writes with
    "Export Accounts", or the accounts of a whole book, with their numbers and their places on the German return. The lists themselves, such as SKR03 and SKR04, are not
    in the app: DATEV does not allow reprints, not even of parts;
  - after a credit card was reconciled, its payment is offered, as GnuCash does;
  - a bank transaction can be tied to any entry of the same amount in its account, on any day ("Find it in the book");
  - an entry says on which day each side was reconciled;
  - posting asks for the account when there are several, a memo, and whether each line stays by itself.
  Left out on purpose: which accounts show a turned sign, red for negative amounts, debit and credit as column names, points set by themselves while typing, colors and lines of
  the register, tips of the day, the folder of linked files, how long backups are kept, and an allowance for the fee of a cash machine when entries are matched.
- [x] 7.17 The rest of it, after the owner said "fix everything identified dont leave out anything" (January 1, 2027):
  - GnuCash 5.18 of December 20, 2026 answered all scripts again. New there and now here: sides of nothing in Imbalance go with "Check and repair", dates with the
    year first and then the day, numbers in natural order, debits first in exported entries. All other answers are the same;
  - the whole book as a SQLite file (`SQLiteExport.swift`). In eight books, every row is the one that GnuCash writes;
  - the lines of the forms 1065, 1120, 1120-S and 8825, with the balance sheet of a company (`TaxLinesBusiness.swift`, `scripts/business-schedule-answers.py`);
  - the number of shares in an entry can be changed, and something can repeat by several rules at once.
- [ ] 7.18 Sending payments through a German bank, as desktop GnuCash does through AqBanking (owner, January 2, 2027).
  - [x] A SEPA transfer (`FinTSTransfer.swift`, `GermanTransfer.swift`, `TransferView.swift`), from "Messages - Geschäftsvorfälle" and its supplement "Verification of
    Payee" 1.02 of October 19, 2026. One at a time, seen in full first, always confirmed at the bank. The bank compares the name; anything but a match asks the person once more,
    with the bank's own words. An order is never repeated by itself: when nobody saw the end, the app says that it is not certain and keeps it on its list. What was sent
    before can be filled in again, which stands for GnuCash's templates. An own account as payee stands for its internal transfer.
  - [ ] SEPA direct debit, which GnuCash has too. It needs a creditor identifier and a mandate from the payer.
  - [ ] Somebody with a German account sends a small transfer (with 6b.1d).

**How all of it is reached** (owner, December 30, 2026): the tab More lists every feature by name (`Feature.swift`), and the tab Find looks through features,
accounts, reports and entries. A new page is not done before it is in `Feature`. What stood under Settings and on the front page still does.

## 7b. Help

The owner (2026-12-30) wants abundant help in the spirit of GnuCash's and independent of it, with tutorials for common
business tasks, all of it searchable. It is written from scratch: no sentence of GnuCash's Guide or Help is used, or read for it.
Part of the release, in every language of the app.

- [x] 7b.1 66 pages in English in `Saldima/Resources/Help/Help-en.txt`: first steps, daily work, bank and cards, 23 tutorials for a
  business, reports, shares and currencies, files, and what to do when something is wrong. They are under More, and Find looks
  through them with everything else. Each page opens the part of the app it is about. The words of buttons are looked up
  in the app's own texts, and a test fails when a button is renamed or a step is missing in a translation.
- [x] 7b.2 The help in the 12 other languages that the app has. A new language brings its `Help-<language>.txt` with it; English is shown until then.
- [x] 7b.3 A new feature brings its page with it. `HelpTests` lists the features without one.

## 8. Release

**Nothing is submitted to the App Store before every one of these is done** (owner, December 29 and 30, 2026). None is moved to later, and no part release comes first:

1. Full parity with desktop GnuCash: every open line of sections 3 to 7 and of the parity list (8.1).
2. A person's own reports in Scheme (5.2).
3. Every language of the store, translated in full in the app and its help, not only in the store texts (8.3b).
4. German banks over FinTS (6b.1). The registration came on December 30, 2026.
5. The help, in every language of the app (7b).

The other banks outside the US (6b.2, 6b.3, 6b.5 and 6b.6) come after the release. Files from banks (6b.4) are parity and stay in.

- [x] 8.1 Every in-scope parity line ticked. The 79 lines were held against the code on December 31, 2026, and the last ones found (7.13a to 7.13h) are
  built. German banks are built, too, and wait for a person with an account there (6b.1d).
- [x] 8.2 Demo book, screenshots, website and store texts, each word in one place for all languages
  (`marketing/README.md`). The texts name only what the app does today, so read them again before the release. Two exceptions (owner, December 30, 2026):
  English for the US and Canada names SimpleFIN, and German names FinTS, which is still to be built. The website says that it comes with the first version.
- [ ] 8.3 The app itself in the languages of its store texts.
  - [x] 8.3a Every text can be translated, amounts and typed numbers follow the region, and days are the book's
    own (Gregorian) on a phone with another calendar. `scripts/words.py check` fails for a text without a
    translation in any language that the app has.
  - [x] 8.3b The languages, all 47 beside English: Arabic, Chinese (simplified and traditional), Dutch, French, German, Italian,
    Japanese, Korean, Portuguese (Brazil and Portugal), Russian, Spanish, Swedish, Danish, Norwegian,
    Finnish, Polish, Czech, Catalan, Ukrainian, Greek, Turkish, Hungarian, Romanian, Slovak, Croatian, Hebrew, Hindi, Indonesian, Vietnamese, Bulgarian, Serbian, Lithuanian, Latvian, Estonian, Macedonian, Azerbaijani, Basque, Persian, Gujarati, Kannada, Marathi, Nepali, Tamil, Telugu, Urdu.
    Words that GnuCash users know (owner, December 31, 2026): a bookkeeping term is the one that GnuCash shows in that
    language, unless that one is wrong or misleading there. Single terms only: its sentences are not copied.
  - [x] 8.3c Store pictures in each language: the `screenshots` workflow takes a list of languages. All 48 were taken and looked at on iPhone. English is in the
    repository, the others are artifacts of their runs, which GitHub deletes after a while: take them again right before the release.
- [ ] 8.4 Somebody who speaks them reads the translations. 8.5 Submit.

## Open questions

- None.
