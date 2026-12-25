<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Plan: the whole book on the iPhone

Decided by the owner on 2026-12-24:

- The app is a complete GnuCash-compatible book. No sign-in, no subscription, no hosted books.
- **No App Store release before full parity** with desktop GnuCash, apart from the two exceptions
  below. TestFlight builds go on as before.
- **Support purchases only.** They never unlock anything.
- The owner's hosted book is copied to the phone and checked **before** the website is shut down.

The parity list is `docs/plans/gnucash-parity.md` in the web repo. Two things are out of scope:
reports written in Scheme, and direct bank protocols other than SimpleFIN.

## 1. Books on the phone

- [x] 1.1 Bring back the engine (`SaldimaBook`) from before #130, with its tests.
- [x] 1.2 Crash-safe saving, and the book kept as it was before each of the last 20 sittings.
- [ ] 1.3 Copy every hosted book and its receipts to the phone; compare each account with the server;
  let the copy be saved to Files.
- [ ] 1.4 `LocalBook`: answers the calls today's screens make, from the book on the phone.
- [ ] 1.5 Bank refresh from the phone to SimpleFIN, with the waiting list and matching from the web.
- [ ] 1.6 First launch without sign-in: open a file, start from a template, or a demo book.
- [ ] 1.7 Remove sign-in, subscription and server code.

The website may be shut down after 1.6, and only when the owner says that his numbers match.

## 2. Backups and desktop exchange

- [ ] 2.1 A backup choice at setup, "Last backup" on Home, password-protected archive.
- [ ] 2.2 Open a file in Files or iCloud Drive and save back, never over someone else's change.

## 3. Assistants and support purchases

- [ ] 3.1 Apple's cloud model. 3.2 The user's own Claude, OpenAI or OpenCode key.
- [ ] 3.3 Siri, when Apple opens it to App Store apps. 3.4 Support purchases.

## 4. Business: payments, credit notes, jobs, employees, sales tax, aging, printed invoices
## 5. Reports and budgets: the remaining reports, charts, PDF and CSV
## 6. Investments and currencies: securities, lots, gains, splits, trading accounts, quotes
## 7. The remaining tools: year-end close, repair, formulas, forecast, loans, checks, MT940, SQLite

## 8. Release

- [ ] 8.1 Every in-scope parity line ticked. 8.2 New store text and screenshots. 8.3 Submit.

## Open questions

- None yet.
