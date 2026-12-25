// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// Ported from the web track's `packages/importers/src/duplicates.ts`. The
/// same purchase entered twice usually has different GUIDs but the same
/// account, amount and a date within three days. Day-math reuses
/// `Recurrence.swift`'s own `daysBetween` (the scheduled-transactions
/// port's day-counting code) rather than a second copy.

/// An existing posted split on the target account, for duplicate matching.
public struct ExistingEntry: Sendable, Hashable {
    public let date: String
    public let amount: Money

    public init(date: String, amount: Money) {
        self.date = date
        self.amount = amount
    }
}

public func isLikelyDuplicate(
    date: String,
    amount: Money,
    existing: [ExistingEntry],
    windowDays: Int = 3
) -> Bool {
    existing.contains { entry in
        guard amount.normalized() == entry.amount.normalized() else { return false }
        guard let distance = try? daysBetween(date, entry.date) else { return false }
        return distance <= windowDays
    }
}

public func isLikelyDuplicate(
    _ candidate: ImportRow,
    existing: [ExistingEntry],
    windowDays: Int = 3
) -> Bool {
    isLikelyDuplicate(date: candidate.date, amount: candidate.amount, existing: existing, windowDays: windowDays)
}

/// Id-based dedup for a SimpleFIN "Sync now" row, layered in front of the
/// fuzzy amount+date heuristic above rather than replacing it: `candidate`
/// carries the SimpleFIN transaction's own id in `reference`
/// (`mapSimplefinTransactions`), and an exact match against
/// `existingSimplefinIds` -- every `saldima/simplefin-id` slot already
/// posted into this book (`XMLBookDocument.setTransactionSimplefinId`,
/// mirroring the web engine's own field-for-field) -- is a definite
/// duplicate, real even when the amount or date drifted outside
/// `isLikelyDuplicate`'s own window (a pending-to-posted amount
/// correction, or a bank backdating a transaction a few days later than
/// first reported). Falls back to the fuzzy heuristic only when
/// `candidate` has no id, or no existing transaction was tagged with it --
/// true for a transaction posted before this slot shipped, or one that
/// came from a different source (manual entry, QIF/OFX/CSV) and so never
/// carries a SimpleFIN id to match against at all.
public func isLikelyDuplicateSimplefinRow(
    _ candidate: ImportRow,
    existingSimplefinIds: Set<String>,
    existing: [ExistingEntry],
    windowDays: Int = 3
) -> Bool {
    if !candidate.reference.isEmpty, existingSimplefinIds.contains(candidate.reference) {
        return true
    }
    return isLikelyDuplicate(candidate, existing: existing, windowDays: windowDays)
}
