# Saldima for iPhone

<!-- SPDX-License-Identifier: AGPL-3.0-only -->

A complete set of books on your iPhone, in a file desktop GnuCash can open. No account, no
subscription, no server of ours holding your numbers. Refresh your bank, add receipts, and, if you
want, ask an assistant about your book.

**Compatible with GnuCash.** Saldima is an independent project, not affiliated with or endorsed by
the GnuCash project.

## None of GnuCash's code

Saldima contains no code, translations or report files from GnuCash. It was written from scratch to
read and write the same files, going by its files, its documentation and what the program does. Every
change is checked against the program itself: GnuCash opens the books that Saldima wrote, and must find
the same balances. What Saldima does not know in a file is kept as it was.

Where a detail of the file format was not documented, it was looked up in GnuCash's source. Nothing was
copied from it, and the reports are made without looking at how GnuCash writes its own.

## Reports

The aim is every standard report of GnuCash, written anew, and reports in Scheme that you wrote for
GnuCash yourself. [`docs/REPORTS.md`](docs/REPORTS.md) says which are done; the app is not released
before all of them are. A report counts as done when a test compares its numbers with those that
GnuCash gives for the same book.

## Banks

- **Today:** SimpleFIN, with a setup token of your own. SimpleFIN Bridge covers the USA and Canada, and some
  services in other countries hand out the same kind of token. Statements can also be read from OFX, QIF, CSV
  and PDF files, which works with any bank.
- **German banks (FinTS):** registered with the Deutsche Kreditwirtschaft since December 30, 2026. Banks take a
  new registration over within days to weeks. The connection is still to be built and belongs to the first release. The product number is not in this
  repo: whoever builds the app from source needs a registration of their own.
- **Planned after that:** free services where you link your own accounts with a key of your own: Enable Banking
  (Europe), Akahu (New Zealand) and Meu Pluggy (Brazil). See 6b in [`docs/PLAN.md`](docs/PLAN.md).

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
