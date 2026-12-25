# Saldima for iPhone

<!-- SPDX-License-Identifier: AGPL-3.0-only -->

A complete set of books on your iPhone, in a file desktop GnuCash can open. No account, no
subscription, no server of ours holding your numbers. Refresh your bank, add receipts, and, if you
want, ask an assistant about your book.

**Compatible with GnuCash.** Saldima is an independent project, not affiliated with or endorsed by
the GnuCash project.

## Status

Not released. The app is moving from hosted Saldima books to a book kept on the phone, in the steps
of [`docs/PLAN.md`](docs/PLAN.md). It is released when that plan is finished, not before.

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
