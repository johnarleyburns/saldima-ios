<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Plan: the whole book on the iPhone

Decided by the owner on 2026-12-24:

- The app is a complete GnuCash-compatible book. No sign-in, no subscription, no hosted books.
- **No App Store release before full parity** with desktop GnuCash, apart from the two exceptions
  below. TestFlight builds go on as before.
- **Support purchases only.** They never unlock anything.
- The hosted service is closed; its stored data stays until the owner says otherwise.

The parity list is `docs/plans/gnucash-parity.md` in the web repo. Two things are out of scope:
reports written in Scheme, and direct bank protocols other than SimpleFIN.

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
- [ ] 1.6b Start from a template, or look at a demo book.
- [ ] 1.7 Remove sign-in, subscription and server code.

The website and the MCP connector were closed on 2026-12-24, at the owner's word. Nothing stored there
was deleted. Deleting it needs his word again, after the receipts are dealt with.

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

- None now.
