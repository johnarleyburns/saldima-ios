// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// Ported from the web track's `packages/importers/src/types.ts`.
/// `liveSync` is mobile-only: a user-tapped SimpleFIN "Sync now" (see
/// `ImportSimplefin.swift`), never a file. There was briefly a `pdf`
/// source too, for a text-extraction line-parsing heuristic that proved
/// useless in practice (it only ever surfaced a single row on a real
/// statement) -- removed in favor of a PDF viewer plus inline manual
/// transaction entry on the Reconcile screen, which never goes through
/// this importer's mapping/preview/commit pipeline at all. `localAI` is
/// also mobile-only: a user-tapped "Process Statement with Local AI"
/// (see `ImportLocalAI.swift`), landing on this same preview/commit
/// screen for review -- never auto-committed, since on-device extraction
/// accuracy on a real statement is unproven.
public enum ImportSource: String, Sendable, Hashable, CaseIterable {
    case qif
    case csv
    case ofx
    case mt940
    case camt
    case liveSync
    case localAI
}

/// One category split within a CSV-style multi-category row.
public struct ImportSplit: Sendable, Hashable {
    public let category: String
    public let amount: Money

    public init(category: String, amount: Money) {
        self.category = category
        self.amount = amount
    }
}

/// One statement line, ready to map onto book accounts via `planImport`.
/// `amount` is the statement amount: positive increases the target
/// (statement) account, exactly as the web type's own doc comment states.
/// `splits` is only non-empty for CSV-style multi-category rows -- QIF,
/// OFX and PDF rows never populate it.
public struct ImportRow: Sendable, Hashable {
    public let date: String
    public let amount: Money
    public let payee: String
    public let memo: String
    public let reference: String
    public let category: String
    public let splits: [ImportSplit]

    public init(
        date: String,
        amount: Money,
        payee: String = "",
        memo: String = "",
        reference: String = "",
        category: String = "",
        splits: [ImportSplit] = []
    ) {
        self.date = date
        self.amount = amount
        self.payee = payee
        self.memo = memo
        self.reference = reference
        self.category = category
        self.splits = splits
    }
}

/// A finished parse: the rows found, plus any warnings about lines/records
/// that were skipped (never silently fabricated).
public struct ImportResult: Sendable {
    public let source: ImportSource
    public let rows: [ImportRow]
    public let warnings: [String]

    public init(source: ImportSource, rows: [ImportRow], warnings: [String]) {
        self.source = source
        self.rows = rows
        self.warnings = warnings
    }
}

/// A statement file (or extracted PDF text) that can't be read at all as
/// the detected or requested format.
public struct ImportFormatError: Error, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// Whether `source`'s rows were extracted from a source PDF the owner can
/// still cross-reference -- the signal `ImportStatementView`'s review
/// screen uses to decide whether to split in half and show that PDF
/// alongside the row list (real device feedback: the owner wants to check
/// off each extracted row against the actual statement, since a whole
/// sentence about fees sometimes gets misidentified as a transaction row).
/// Only `.localAI` has one today: QIF/OFX/CSV are parsed from the file's
/// own text with no PDF behind them, and a SimpleFIN `.liveSync` has no
/// file at all. Written as its own named predicate (exhaustively tested
/// over every `ImportSource` case) rather than an inline `== .localAI` at
/// the call site, so a future PDF-based import source is forced to make
/// this decision explicitly instead of silently falling through to the
/// non-split layout.
public func importSourceHasPdfToReview(_ source: ImportSource) -> Bool {
    source == .localAI
}
