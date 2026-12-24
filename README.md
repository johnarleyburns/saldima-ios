# Saldima for iPhone

<!-- SPDX-License-Identifier: AGPL-3.0-only -->

The iPhone companion to [Saldima](https://saldima.com), a hosted, GnuCash-compatible accounting
app. Open it with Face ID and your balances are there. Refresh your bank, sort new transactions,
add receipts, and hand a question to ChatGPT or Claude.

Your book lives on the server. The phone keeps only an encrypted copy of what it last showed.

**Compatible with GnuCash.** Saldima is an independent project, not affiliated with or endorsed by
the GnuCash project.

## Status

Being rebuilt, in small steps, as a companion that talks to Saldima over MCP only. TestFlight
builds do little until phase I1 is done; see [`docs/companion/PLAN-IOS.md`](docs/companion/PLAN-IOS.md).

Before 2026-12-24 this repository held a standalone accounting app. Its last version is commit
[`9af30ba`](https://github.com/johnarleyburns/saldima-ios/tree/9af30bade02795ab5feaf02bb2e7dc43e5837425).

- What it does and why: [`docs/companion/SPEC.md`](docs/companion/SPEC.md)
- The server's side of the agreement: [`docs/companion/MCP-CONTRACT.md`](docs/companion/MCP-CONTRACT.md)
- Rules for people and agents: [`CLAUDE.md`](CLAUDE.md)
- Contributions: [`CONTRIBUTING.md`](CONTRIBUTING.md), [`CLA.md`](CLA.md)

## Development

Everything that makes a decision is a Swift package that builds and tests on Linux:

```sh
swift test -Xswiftc -warnings-as-errors
```

The app itself needs Xcode 27 with the iOS 27 SDK and XcodeGen:

```sh
xcodegen generate
```

## Licence

AGPL-3.0-only. See [`LICENSE`](LICENSE).
