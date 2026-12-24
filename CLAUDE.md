<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# CLAUDE.md: Saldima for iPhone (`johnarleyburns/saldima-ios`)

The iPhone companion to hosted Saldima: Face ID, balances at once, bank refresh and review,
receipts, and a handoff to ChatGPT or Claude. The product is **Saldima**. Say "compatible with
GnuCash"; never use GnuCash as our name or logo.

## Source of truth

1. `docs/companion/SPEC.md`
2. `docs/companion/MCP-CONTRACT.md` and `Fixtures/companion/`, pinned to a web commit
3. `docs/companion/PLAN-IOS.md`: do the first unticked item
4. This file

The first two files are copies; `johnarleyburns/saldima` owns them. Owner tasks (O1 to O9) are in
that repo's `docs/companion/OWNER-TASKS.md`.

The standalone GnuCash app that used to be here ends at commit `9af30ba`. Do not bring its
code back without an owner request. If these disagree, stop and write it under "Open questions".

## Product rules

- The hosted book is the only book. The app holds an encrypted cache, never a second ledger.
- The server does all accounting. The app never adds, converts or rounds money that is saved.
- MCP at `https://mcp.saldima.com/mcp` is the only interface. Never add another endpoint.
- The only purchase is the Saldima subscription, through StoreKit.
- No analytics, ads, crash SDK or third-party packages. Settings links to the public source.

## Stack

- Swift 6 mode, complete strict concurrency, no warnings. Xcode 27, iOS 27.0 or later.
- SwiftUI and Liquid Glass, using `Saldima/DesignSystem`. `@Observable` only.
- XcodeGen: edit `project.yml`, never the Xcode project.
- Bundle id `guru.parso.saldima`.

```
SaldimaCore/            Money, Guid, ports, design tokens
SaldimaClient/          MCP client, contract types, OAuth, cache format
SaldimaPresentation/    view models, lock state machine, parsers
SaldimaTestKit/         fakes
Saldima/                SwiftUI views and Apple adapters only
Fixtures/companion/     contract and recorded replies from the web repo
```

Packages build on Linux and never import SwiftUI, UIKit, Security, StoreKit or Vision. A
decision that matters belongs in a package, where it is tested.

## Commands

| Command | Purpose |
| --- | --- |
| `docker run --rm -v "$PWD":/w -w /w swift:6.2-noble swift test -Xswiftc -warnings-as-errors` | All tests, on Linux |
| `bash scripts/check-swift6.sh` (and `-observable`, `-spdx`, `-seams`, `-licenses`) | Guards |
| `bash scripts/pull-contract.sh` | Refresh the contract from the pinned web commit |
| `gh run view --log-failed` | Read iOS compile errors from CI |

Without Docker, the `linux` job in `ci.yml` runs the same tests on the pull request.

## Test-first, always

- Write the failing test, see it fail for the right reason, then the smallest change.
- Every async dependency is a protocol with a fake in `SaldimaTestKit`. No network, sleeping
  or wall clock in tests.
- What cannot be tested automatically gets a short "On your phone, check:" list in the PR.

## Secrets and privacy

- Tokens live only in the Keychain item described in spec 10.2.
- Never log tokens, setup tokens, names, descriptions or amounts.
- Never commit keys, tokens or real financial data. Fixtures are invented.

## Git and delivery

- One task, one branch, one PR, squash merge with `gh pr merge --auto --squash --delete-branch`.
  Never push to `main`. No git tags or release branches: work ships by PR and merge only. PRs marked HOLD in the plan wait for the owner.
- **Merging uploads a TestFlight build.**
- PR body: the test that failed first, checks run, anything not covered.

## Hard limits for agents

1. Never touch secrets, environments, signing, App Store Connect or rulesets.
2. Never add a dependency without asking. Never copy GPL code.
3. Never invent server behaviour. The web repo changes first.
4. Never guess a missing decision. Stop and ask.
5. SPDX header on every authored file. Licence is AGPL-3.0-only; outside PRs need the CLA.
