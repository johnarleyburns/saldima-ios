<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# CLAUDE.md: Saldima for iPhone (`johnarleyburns/saldima-ios`)

A complete, GnuCash-compatible set of books on the iPhone: no account, no subscription, no server of
ours. The product is **Saldima**. Say "works with GnuCash files"; never use GnuCash as our name or
logo.

## Source of truth

1. `docs/PLAN.md`: the owner's decisions and the order of work. Do the first unticked item.
2. This file.
3. `docs/companion/`: how today's screens and hosted books work. It holds until the plan replaces it.

If these disagree, stop and write it under "Open questions" in the plan.

## Product rules

- The book on the phone is the book: one GnuCash XML file per company, receipts beside it.
- What we do not model in a GnuCash file is kept and written back untouched.
- Saldima contains none of GnuCash's code, texts, translations or report files (owner, 2026-12-26). Go by
  its files, its manual and what the program answers when it is run. Do not open its report code at all.
  Do not write "clean room" for the engine: some of its file format was looked up in the source.
- Every standard report, listed in `docs/REPORTS.md`, and the person's own Scheme reports.
- Everything works offline except bank refresh, price quotes and assistants.
- No sign-in, analytics, ads, crash SDK or third-party packages. Settings links to the public source.
- The only purchases are optional support consumables. They never unlock anything.
- Nothing is submitted to the App Store before all of it is done: full parity, a person's own Scheme reports, every language of the store,
  and German banks over FinTS (owner, 2026-12-30). See section 8 of the plan.
- A new page goes into `Feature`, so that More lists it and Find finds it. The help (`Saldima/Resources/Help`) explains it, in our own
  words: never copy from GnuCash's Guide or Help. It is part of the release, in every language of the app (owner, 2026-12-30).
- An assistant proposes; only a person's tap saves. Each one asks permission before its first use.

## Online prices

- Off by default and only on a tap (owner, 2026-12-30). The app asks Alpha Vantage with the person's own key, which is
  only in the Keychain. It sends a symbol or two currencies at a time, never amounts. Its error texts can repeat the key: do not show or log them.

## The hosted service

- Closed on 2026-12-24. The app talks only to the bank service that the person's own SimpleFIN setup
  token leads to, for a refresh that the person asks for. `BankService` lists the ones we name for each
  country: anyone can sign up there, and no integration or contract of ours is needed (owner, 2026-12-25).
  Do not add another server without the owner's word.
- German banks are asked directly over FinTS (owner, 2026-12-30), and can carry out a transfer (owner, 2027-01-02): one at a time, shown in full first, confirmed at the
  bank. An order is never sent again by itself. Where the end is unknown, the app says so (`FinTSTrouble.uncertain`). Never test it with a real bank. User name, PIN and access live in the Keychain only. The registration
  number and the bank list never go into the repo or a log. A wrong PIN is never sent twice by itself.
- A bank's address is a secret: only in the Keychain, on this device, never in `bank.json` or a log.
- Nothing stored there was deleted, and nothing may be without his explicit word.
- `SaldimaClient` holds the call types the web service had. They are how the screens ask `LocalBook`.

## Stack

- Swift 6 mode, complete strict concurrency, no warnings. Xcode 27, iOS 27.0 or later.
- SwiftUI and Liquid Glass, using `Saldima/DesignSystem`. `@Observable` only. The rules are in `docs/design.md`, and
  `scripts/check-design.sh` keeps screens to them.
- XcodeGen: edit `project.yml`, never the Xcode project.
- Bundle id `guru.parso.saldima`.

```
SaldimaCore/            Money, Guid, ports, design tokens
SaldimaBook/            the engine: GnuCash files, ledger, importers, reports
SaldimaClient/          what screens ask the book, and the vault
SaldimaPresentation/    view models, lock state machine, parsers
SaldimaTestKit/         fakes
Saldima/                SwiftUI views and Apple adapters only
Fixtures/               sample books, vectors, contract and recorded replies
```

Packages build on Linux and never import SwiftUI, UIKit, Security, StoreKit or Vision. A
decision that matters belongs in a package, where it is tested.

Every text that people see goes through `say("...")`, or straight into a SwiftUI view that looks it up itself.
Whole sentences, never pieces put together; a number is `\(count: n)`. A new text needs its translation in
every language of the catalog, in the same pull request: `scripts/words.py update`, then `list` and `add`.

## The gold standard

- The Gronewald books (`Fixtures/books`, 102,429 transactions in the full one) prove that the app is
  right and quick. `scripts/gold-answers.py` works out the answers without any code of the app, and
  `GoldTests` compares every number to the cent. The CI job "Gold standard" also holds limits on time
  and memory.
- Anything that shows or changes numbers gets its answer in the script first, then a failing test.
- Never loosen a limit, or run the script again, to make a test pass.

## Backups

- A backup is `PhoneBooks.archive`, and `PhoneBooks.add` takes it back. Whatever is kept beside a book has
  to survive that round trip, with a test.
- `scripts/age-answers.py` made `Fixtures/age`, and the public `age` tool opened them. Never change them to
  make a test pass: people's old backups must open for ever.

## Money and files

- Amounts are exact `Int64` fractions. Never `Double`, `Float` or `Decimal`.
- A save must survive a crash at any moment: there is always one whole book on disk.
- The web repo's results are the answer key for anything ported from it.

## Commands

| Command | Purpose |
| --- | --- |
| `swift test -Xswiftc -warnings-as-errors` | All tests. Linux needs `libsqlite3-dev` and `zlib1g-dev` |
| `bash scripts/check-swift6.sh` (and `-observable`, `-spdx`, `-seams`, `-licenses`) | Guards |
| `python3 scripts/words.py check` (`update`, `list de`, `add de FILE`) | Texts and their translations |
| `bash scripts/pull-contract.sh`, `pull-vectors.sh` | Refresh fixtures from the pinned web commit |

Without Swift at hand, the `linux` job in `ci.yml` runs the same tests on the pull request.

## Test-first, always

- Write the failing test, see it fail for the right reason, then the smallest change.
- Every async dependency is a protocol with a fake in `SaldimaTestKit`. No network, sleeping
  or wall clock in tests.
- A new screen gets a tap test in `SaldimaTapTests/`. CI runs them on a simulated iPhone, as the owner
  asked on 2026-12-25, and prints pictures of the screens into its log. Look at them.
- What cannot be tested automatically gets a short "On your phone, check:" list in the PR.

## Secrets and privacy

- Tokens, bank links and API keys live only in the Keychain, on this device only.
- Never log tokens, setup tokens, names, descriptions or amounts.
- Never commit keys, tokens or real financial data. Fixtures are invented or openly licensed.

## Git and delivery

- One task, one branch, one PR, squash merge when checks are green. Never push to `main`. No git tags
  or release branches.
- **Merging uploads a TestFlight build.**
- PR body: the test that failed first, checks run, anything not covered.

## Hard limits for agents

1. Never touch secrets, environments, signing, App Store Connect or rulesets.
2. Never add a dependency without asking. Never copy GPL code.
3. Never guess a missing decision. Stop and ask.
4. SPDX header on every authored file. Licence is AGPL-3.0-only; outside PRs need the CLA.
