// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// The real GnuCash register styles (verified against GnuCash's own 5.x
/// user guide, "Transactions" chapter): **Basic Ledger** shows one line
/// per transaction, **Auto-Split Ledger** additionally expands whichever
/// transaction currently has the cursor into its full split list, and
/// **Transaction Journal** always shows every transaction's full splits.
public enum RegisterStyle: String, CaseIterable, Sendable, Identifiable, Hashable {
    case basicLedger
    case autoSplit
    case transactionJournal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .basicLedger: "Basic Ledger"
        case .autoSplit: "Auto-Split"
        case .transactionJournal: "Transaction Journal"
        }
    }
}

/// GnuCash's own literal placeholder (verbatim) for a register row whose
/// transaction has more than one split on the "other" side, so there is
/// no single account to show on the Transfer line.
public let splitTransactionPlaceholder = "-- Split Transaction --"

/// What a register row's Transfer line (the subtitle under Description,
/// GnuCash's Double Line convention) should read for `transaction`, from
/// `accountGuid`'s own point of view: the other account's name for a
/// plain two-split transaction, or the literal split-transaction
/// placeholder when there's more than one split on the other side (or,
/// degenerately, no identifiable other side at all).
public func registerTransferLine(
    transaction: StoredTransaction,
    accountGuid: Guid,
    accountNames: [Guid: String]
) -> String {
    let others = transaction.splits.filter { $0.accountGuid != accountGuid }
    guard others.count == 1, let only = others.first else {
        return splitTransactionPlaceholder
    }
    return accountNames[only.accountGuid] ?? ""
}

/// Whether `transactionGuid`'s splits should be expanded into their own
/// sub-rows under the main register row, for the given `style`: never for
/// Basic Ledger, only the current cursor row for Auto-Split, and always
/// for Transaction Journal.
public func registerShouldShowSplitDetail(
    style: RegisterStyle,
    transactionGuid: Guid,
    cursorGuid: Guid?
) -> Bool {
    switch style {
    case .basicLedger: false
    case .autoSplit: transactionGuid == cursorGuid
    case .transactionJournal: true
    }
}

/// The splits to show in a transaction's expanded sub-rows: every split
/// other than `accountGuid`'s own (which the main row's Deposit/
/// Withdrawal/Balance cells already cover).
public func registerSplitDetailRows(
    transaction: StoredTransaction,
    accountGuid: Guid
) -> [StoredSplit] {
    transaction.splits.filter { $0.accountGuid != accountGuid }
}

/// One line of an account's register: one of its transaction's splits,
/// its own signed value, and the account's running balance through this
/// row (in date order).
public struct RegisterRow: Sendable, Equatable, Identifiable {
    public let transactionGuid: Guid
    public let splitGuid: Guid?
    public let date: String
    /// GnuCash's "Num" column (a check or reference number). Always empty
    /// today -- this app's stored transaction model has no `num` field
    /// yet (GnuCash XML's `trn:num`, never written or read here) -- kept
    /// as a real column anyway so the register's shape matches GnuCash's
    /// own, ready to populate once that's modeled.
    public let num: String
    public let description: String
    public let transaction: StoredTransaction
    public let value: Money
    public let reconcileState: String
    public let runningBalance: Money
    public let voided: Bool
    public let voidReason: String?

    public var id: Guid { splitGuid ?? transactionGuid }

    public init(
        transactionGuid: Guid,
        splitGuid: Guid?,
        date: String,
        num: String = "",
        description: String,
        transaction: StoredTransaction,
        value: Money,
        reconcileState: String,
        runningBalance: Money,
        voided: Bool,
        voidReason: String?
    ) {
        self.transactionGuid = transactionGuid
        self.splitGuid = splitGuid
        self.date = date
        self.num = num
        self.description = description
        self.transaction = transaction
        self.value = value
        self.reconcileState = reconcileState
        self.runningBalance = runningBalance
        self.voided = voided
        self.voidReason = voidReason
    }
}

/// Builds `accountGuid`'s register rows from the book's transactions,
/// sorted by date, with a running balance accumulated in that order --
/// one row per split touching the account (ordinarily exactly one per
/// transaction).
public func registerRows(
    transactions: [StoredTransaction],
    accountGuid: Guid
) throws -> [RegisterRow] {
    struct Entry {
        let transaction: StoredTransaction
        let split: StoredSplit
    }
    var entries: [Entry] = []
    for transaction in transactions {
        for split in transaction.splits where split.accountGuid == accountGuid {
            entries.append(Entry(transaction: transaction, split: split))
        }
    }
    entries.sort { $0.transaction.date < $1.transaction.date }

    var running = Money.zero
    var rows: [RegisterRow] = []
    for entry in entries {
        running = try Money.add(running, entry.split.value)
        rows.append(
            RegisterRow(
                transactionGuid: entry.transaction.guid,
                splitGuid: entry.split.guid,
                date: entry.transaction.date,
                description: entry.transaction.description,
                transaction: entry.transaction,
                value: entry.split.value,
                reconcileState: entry.split.reconcileState,
                runningBalance: running,
                voided: entry.transaction.voided,
                voidReason: entry.transaction.voidReason
            )
        )
    }
    return rows
}

/// The register's floating summary bar: GnuCash's own four figures.
/// **Present** is the running balance through `asOf` (today, ordinarily);
/// **Cleared**/**Reconciled** total every split marked that way
/// regardless of date, since they track reconcile status, not timing;
/// **Projected Minimum** is the lowest the balance will dip to between
/// `asOf` and the furthest future-dated split already in the register
/// (never higher than Present).
public struct RegisterSummary: Sendable, Equatable {
    public let present: Money
    public let cleared: Money
    public let reconciled: Money
    public let projectedMinimum: Money

    public init(present: Money, cleared: Money, reconciled: Money, projectedMinimum: Money) {
        self.present = present
        self.cleared = cleared
        self.reconciled = reconciled
        self.projectedMinimum = projectedMinimum
    }
}

public func registerSummary(
    transactions: [StoredTransaction],
    accountGuid: Guid,
    asOf: String
) throws -> RegisterSummary {
    struct Item {
        let date: String
        let value: Money
        let state: String
    }
    var items: [Item] = []
    for transaction in transactions {
        for split in transaction.splits where split.accountGuid == accountGuid {
            items.append(Item(date: transaction.date, value: split.value, state: split.reconcileState))
        }
    }
    items.sort { $0.date < $1.date }

    var present = Money.zero
    var cleared = Money.zero
    var reconciled = Money.zero
    for item in items {
        if item.state == "c" || item.state == "y" {
            cleared = try Money.add(cleared, item.value)
        }
        if item.state == "y" {
            reconciled = try Money.add(reconciled, item.value)
        }
        if item.date <= asOf {
            present = try Money.add(present, item.value)
        }
    }

    var running = present
    var minimum = present
    for item in items where item.date > asOf {
        running = try Money.add(running, item.value)
        if try Money.subtract(running, minimum).num < 0 {
            minimum = running
        }
    }
    return RegisterSummary(present: present, cleared: cleared, reconciled: reconciled, projectedMinimum: minimum)
}
