<!-- SPDX-License-Identifier: AGPL-3.0-only -->
> **Superseded on 2026-12-24** by [`docs/PLAN.md`](../PLAN.md): the book moves onto the phone. Kept
> because today's screens were built from it.

# Plan: iPhone app (`saldima-ios`), phases I0 to I6

The web side is built and in production. The owner started this plan on 2026-12-24, before the
switches in gate G-WEB were on, so **HOLD** items still wait for their owner step.

## Working on Linux

You cannot build or run the app target here. You can build and test every package:

```sh
docker run --rm -v "$PWD":/w -w /w swift:6.2-noble swift test -Xswiftc -warnings-as-errors
```

Without Docker, the `linux` job in CI does the same on the pull request.
The `apple` CI job is the only compiler for the app target. Expect a few round trips;
read its log with `gh run view --log-failed`. Never claim a screen works because it
compiled.

## Rules for every PR

1. One item, one branch, one PR. Failing test first, in a package. Put decisions in
   packages and leave the app target with views and adapters.
2. Before pushing: the command above, then `bash scripts/check-swift6.sh`,
   `check-observable.sh`, `check-spdx.sh`, `check-seams.sh`, `check-licenses.sh`.
3. `gh pr merge --auto --squash --delete-branch`, except PRs marked **HOLD**.
4. **HOLD** means an owner step must be done first, or the TestFlight upload breaks. Open
   the PR, write what is needed, and wait.
5. Every merge uploads a TestFlight build. Each PR with visible change ends with
   "On your phone, check:" and at most five steps.
6. Never invent server behaviour. If the contract lacks something, write it under
   "Open questions" and stop. The fix is a web PR first.
7. No third-party packages. No analytics.

---

## I0. Reset the repo

- [x] **I0.1 Re-point.** The standalone app ends at commit `9af30ba`; no tag or branch, the
  history keeps it. Replace `CLAUDE.md` with the companion rules. Rewrite `README.md`: no longer deprecated, now the
  companion. Mark the old plans superseded. Make `testflight.yml` ignore changes that touch
  only `docs/**` and `*.md`.
- [x] **I0.2 New shape.** Remove the standalone engine and its screens, `CSQLite`, `CZlib`,
  the Supporter purchase, and the on-device SimpleFIN client and its Keychain use. Keep
  `Money`, `Guid`, `DesignTokens`, the ports, `Saldima/DesignSystem`, `AccentChoice`, the
  icon, and their tests. Rename `SaldimaSync` to `SaldimaClient`. Add
  `SaldimaPresentation`. Extend `check-seams.sh` to all packages. The app shows only a
  placeholder.
  *Test:* an `@Observable @MainActor` view model builds and passes on Linux. If it does not,
  stop and report before going further.
  *Note:* users of earlier TestFlight builds lose the on-device book. See O7.
- [x] **I0.3 Contract fixtures.** `scripts/pull-contract.sh` fetches
  `fixtures/companion/` at a pinned web commit into `Fixtures/companion/`. Codable types for all
  17 tools.
  *Test:* every recorded reply decodes; an unknown extra field is ignored; a missing
  required field fails; a future `contractVersion` is refused with a clear error.

## I1. Your accounts, every day

- [x] **I1.1 MCP client.** `MCPClient` over an `HTTPTransport` port: `tools/call` (no
  `initialize`: the server keeps no session, and it would delay the first balances), `structuredContent`, typed `ToolFailure`.
  *Test:* success, tool error, JSON-RPC error, HTTP 5xx, malformed body, timeout, cancel.
- [x] **I1.2 OAuth.** PKCE, authorize URL, callback parsing with `state` check, code
  exchange, and a `TokenProvider` actor that does one refresh at a time. Revoke on sign-out.
  *Test:* ten parallel 401s cause one refresh; a lost reply is retried with the old token; a
  timeout keeps the session; `invalid_grant` ends it; a wrong `state` is refused.
- [x] **I1.3 Lock.** `LockController` state machine over `SecretVault`, `Clock` and
  scene events. Spec 10.2.
  *Test:* every timeout setting at its edge; the clock going backwards locks; cancelled Face
  ID stays locked and does not prompt in a loop; lock drops the secret.
- [x] **I1.4a App model and vault.** What joins sign-in, lock, tokens and screens, and how the
  sign-in is kept in the Keychain: the cache key sits behind Face ID or the passcode, and the
  refresh token beside it, encrypted with that key. Renewing the token then never prompts.
- [x] **I1.4 Apple adapters.** (O8 done 2026-12-24.) Delete any SimpleFIN address the old app left in the
  Keychain. Keychain with `.userPresence`,
  `ASWebAuthenticationSession` with the `https` callback, associated domain entitlement
  `webcredentials:saldima.com`, `NSFaceIDUsageDescription`, `URLSession` transport.
  *Check on phone:* sign in with a passkey; relaunch asks for Face ID, then passcode after
  failures; airplane mode at the wrong moment does not sign you out.
- [x] **I1.5 Overview model and cache.** Encrypted cache, cached-then-fresh loading, display
  rules, account tree flattening.
  *Test:* offline shows cached numbers and their age; first launch offline says so and shows
  no zeros; a credit card shows as owed; a corrupt cache is discarded quietly; numbers stay
  exact as strings.
- [x] **I1.6 Accounts screen.** Mockups `accounts`, `accounts-dark`, `offline`, `lock`,
  `welcome`.
- [x] **I1.6b Switch books.** Asked for by J on 2026-12-24: one sign-in, any book. A menu on
  Accounts, shown with two or more books. The web repo added `list_books` and `switch_book`
  to the contract for it. *Test:* there and back, a late answer about the old book, offline.
- [x] **I1.6c How current it is, and adding a book.** Asked for by J on 2026-12-24. The dates
  come from the overview's `freshness`; "As of" is when this phone last got the book. Settings
  moved to the right of the header and books to the left. *Test:* every date and its absence, a
  lost answer when adding a book.
- [x] **I1.7 Account and transaction screens.** Mockups `account`, `transaction`.
  *Test:* paging, de-duplicated entries, split transactions, receipt loading and failure.
- [x] **I1.8 A calmer first screen.** J's feedback, 2026-12-24. One "As of" row with the other
  dates on a sheet, a Summary of the main groups, and all accounts as a tree on their own screen.
  Replaces the account list in mockup `accounts`.
- [x] **I1.9 A balance sheet and an income statement, and Match all.** J's feedback, 2026-12-24.
  The first screen is those two and nothing more; Equity and Imbalance are under all accounts, and
  Imbalance shows on the first screen only when there is one. "Match all" in Review ties the whole
  queue to what is in the book, because a first refresh brings 90 days.

**Milestone:** J uses this daily from TestFlight. Pause for his feedback before I2.

## I2. Bank refresh and review

- [x] **I2.1 Refresh.** The bank card: running, new count, partial failure, recently synced.
  *Test:* one failed bank still shows the other's result; no second sync while one runs.
- [x] **I2.2 Review model.** Queue, per-row choice, one-tap confirm, confirm all that have a
  suggestion, match, skip with undo, a Skipped list with restore.
  *Test:* confirm all never includes a row with a possible match; a failed commit restores
  every row; the badge follows the server's count.
- [x] **I2.3 Review and category screens.** Mockups `review`, `category`.

## I3. Receipts

- [x] **I3.1 Receipt text parser.** Recognised lines to total, date and shop.
  *Test:* a table of at least 25 invented receipts: subtotal, tax and total; tip; two dates;
  refunds; no total. When unsure, leave it blank rather than guess.
- [x] **I3.2 Receipt model.** Dry run, possible match, attach or post, idempotency key kept
  across retries, draft kept if the app closes.
  *Test:* retry after a timeout posts once; choosing Attach never posts.
- [x] **I3.3 Camera and screens.** Document camera, photo library, Vision text recognition,
  scaling. `NSCameraUsageDescription`. Mockups `receipts`, `receipt`, `receipt-match`. The Receipts tab
  lists transactions that have one, using `search_transactions` with `has_doc_link` and keeping
  only links that start with `receipts/`.

## I4. Assistants and settings

- [x] **I4.1 Handoff links.** Spec 10.5.
  *Test:* encoding; the text holds only an id, never a name or amount.
- [ ] (built; the phone check and the signed-in email are open) **I4.2 Ask sheet and Settings.** Mockups `ask`, `settings`: lock timing, appearance,
  signed-in email, linked banks, sign out, source code link (required by the licence).
  *Check on phone:* the link opens each assistant's app with the text filled in, with the app
  installed and without. Record the result in the PR; use the copy fallback if it fails.

## I5. New customers

- [ ] (button built; the route to Subscribe comes with I5.3) **I5.1 Create account.** Open the hosted flow with `screen_hint=signup`; route to
  Subscribe when access is false.
- [x] (not wired in yet: that comes with I5.3) **I5.2 Purchase model.** Over a `Store` port: load, buy with `appAccountToken`,
  pending, cancelled, restore, redeem with retry, finish the transaction **only after** the
  server confirms. Watch for transactions at launch.
  *Test:* app closed between paying and redeeming recovers at next launch; a cancelled
  purchase is not an error; `purchase_belongs_elsewhere` explains itself.
- [ ] **I5.3 StoreKit and Subscribe screen. HOLD on O5.** Mockups `subscribe`, `lapsed`.
- [x] **I5.4 Connect a bank.** Mockup `connect-bank`. The token is never stored or logged,
  and the clipboard is read only when Paste is tapped.
- [x] **I5.5 Export and delete account.** Mockup `delete`. Fresh Face ID, typed DELETE, the
  Apple subscription warning, export offered first.

## I6. App Store

- [ ] (built; the check on a phone is open) **I6.1 Accessibility pass.** Largest text, VoiceOver, contrast, Reduce Transparency.
- [x] **I6.2 Privacy.** Privacy manifest, and the App Privacy answers written in
  `docs/app-store.md` to match what the server really stores.
- [ ] (text done; screenshots wait for I5.3 and the iPad decision) **I6.3 Submission pack.** `docs/app-store.md`: description, keywords, review notes
  (the owner types the demo login into App Store Connect; never commit it), subscription text, support and privacy links, screenshot list.
  Never put "GnuCash" in the app name. Owner submits (O9).

## Open questions

- **I3.3:** the Receipts tab needs `search_transactions`. Done: in the contract since web 8e1225a.
