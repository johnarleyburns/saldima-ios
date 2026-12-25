// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// A new transaction's split editor state: starts with exactly the two
/// rows a simple transaction needs (never a fixed, always-rendered count
/// like the old `splitRowCount = 6`), grows one row at a time with
/// "+ Add split", and never shrinks below two -- the fewest splits a
/// balanced transaction can have.
///
/// Each row's own identity is a `Guid` minted through an injected
/// `IDGenerator` -- never system randomness called directly here
/// (`scripts/check-seams.sh` enforces that every `SaldimaCore` seam goes
/// through `IDGenerator`/`Clock` rather than touching the system clock or
/// randomness directly), even though these particular ids are purely
/// ephemeral UI row identity and never themselves written to the book.
public struct SplitRowDraft: Sendable, Equatable, Identifiable {
    public let id: Guid
    public var account: Guid?
    public var amountText: String

    public init(id: Guid, account: Guid? = nil, amountText: String = "") {
        self.id = id
        self.account = account
        self.amountText = amountText
    }
}

public struct SplitRowsEditor: Sendable, Equatable {
    /// The fewest splits a balanced transaction can have.
    public static let minimumRows = 2

    public var rows: [SplitRowDraft]

    public init(ids: any IDGenerator) {
        rows = (0..<Self.minimumRows).map { _ in SplitRowDraft(id: ids.guid()) }
    }

    public mutating func addRow(ids: any IDGenerator) {
        rows.append(SplitRowDraft(id: ids.guid()))
    }

    /// Removes the row with `id`, unless doing so would drop below the
    /// two-row minimum -- in which case this is a no-op, same as the
    /// "+ Add split" affordance simply not being offered below it.
    public mutating func removeRow(id: Guid) {
        guard rows.count > Self.minimumRows else { return }
        rows.removeAll { $0.id == id }
    }
}

public enum SplitRowsValidationError: Error, Equatable, Sendable {
    /// A row has an account chosen but no usable amount, or vice versa --
    /// ambiguous whether the owner meant to fill it in.
    case incompleteRow(index: Int)
    /// Fewer than two rows ended up with both an account and a non-zero
    /// amount -- too few to balance a transaction.
    case tooFewSplits
}

/// The same validation the old fixed-row-count editor had, over however
/// many rows actually exist: a completely blank row (no account, no
/// amount typed) is simply skipped, a half-filled row is rejected, and at
/// least two usable splits are required overall.
public func validatedSplits(
    rows: [SplitRowDraft],
    fraction: Int64
) throws -> [(account: Guid, amount: Money)] {
    var splits: [(account: Guid, amount: Money)] = []
    for (index, row) in rows.enumerated() {
        let text = row.amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if row.account == nil && text.isEmpty { continue }
        guard let account = row.account, let value = try? Money.parseHalfUp(text, fraction: fraction), value != .zero else {
            throw SplitRowsValidationError.incompleteRow(index: index)
        }
        splits.append((account: account, amount: value))
    }
    guard splits.count >= SplitRowsEditor.minimumRows else {
        throw SplitRowsValidationError.tooFewSplits
    }
    return splits
}
