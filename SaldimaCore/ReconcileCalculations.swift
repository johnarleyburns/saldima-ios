// SPDX-License-Identifier: AGPL-3.0-only

/// The pure arithmetic behind GnuCash's real Reconcile window: Starting
/// Balance (computed, never a stored field), the Funds In / Funds Out
/// split, and the Difference figure that must land on exactly 0.00
/// before "Finish" is allowed -- pulled out of `ReconcileView` so none of
/// it needs a device or a `BookStore` to exercise.

/// The account guids a reconcile session should consider: just the one
/// account, or that account plus every descendant, depending on
/// "Include sub-accounts."
public func reconcileAccountGuids(_ account: Account, includeSubaccounts: Bool) -> Set<Guid> {
    guard includeSubaccounts else { return [account.guid] }
    var found: Set<Guid> = [account.guid]
    func walk(_ nodes: [Account]) {
        for node in nodes {
            found.insert(node.guid)
            walk(node.children)
        }
    }
    walk(account.children)
    return found
}

/// GnuCash's own "Starting Balance": the sum of every already-reconciled
/// ("y") split across the accounts being reconciled -- never a separately
/// stored opening-balance field, and never influenced by "c"/"n" splits
/// still in progress.
public func reconcileStartingBalance(
    transactions: [StoredTransaction],
    accountGuids: Set<Guid>
) throws -> Money {
    var total = Money.zero
    for transaction in transactions {
        for split in transaction.splits where accountGuids.contains(split.accountGuid) && split.reconcileState == "y" {
            total = try Money.add(total, split.value)
        }
    }
    return total
}

/// One split eligible to be checked off in the Reconcile window.
/// `reconcileState` is always `"n"` or `"c"` here (candidates already
/// exclude `"y"`/`"v"`) -- GnuCash's own convention that a `"c"` (cleared)
/// split arrives pre-checked in the list, since the owner already marked
/// it cleared some other way (a bank-feed import, a prior partial
/// attempt) and just hasn't finished reconciling yet.
public struct ReconcileRow: Sendable, Equatable, Identifiable {
    public let transactionGuid: Guid
    public let splitGuid: Guid
    public let date: String
    public let description: String
    public let value: Money
    public let reconcileState: String

    public var id: Guid { splitGuid }

    public var isPrechecked: Bool { reconcileState == "c" }

    public init(transactionGuid: Guid, splitGuid: Guid, date: String, description: String, value: Money, reconcileState: String = "n") {
        self.transactionGuid = transactionGuid
        self.splitGuid = splitGuid
        self.date = date
        self.description = description
        self.value = value
        self.reconcileState = reconcileState
    }
}

/// Every split still eligible to be reconciled: touches one of
/// `accountGuids`, isn't already reconciled ("y") or voided ("v"), and is
/// dated on or before the statement date -- matching the owner-approved
/// mockup's own filter (a split dated after the statement hasn't happened
/// from the bank's point of view yet, so it has nothing to reconcile
/// against). Sorted by date, oldest first.
public func reconcileCandidateRows(
    transactions: [StoredTransaction],
    accountGuids: Set<Guid>,
    statementDate: String
) -> [ReconcileRow] {
    transactions
        .flatMap { transaction -> [ReconcileRow] in
            guard transaction.date <= statementDate else { return [] }
            return transaction.splits.compactMap { split -> ReconcileRow? in
                guard accountGuids.contains(split.accountGuid),
                      split.reconcileState != "y",
                      split.reconcileState != "v",
                      let splitGuid = split.guid
                else {
                    return nil
                }
                return ReconcileRow(
                    transactionGuid: transaction.guid,
                    splitGuid: splitGuid,
                    date: transaction.date,
                    description: transaction.description,
                    value: split.value,
                    reconcileState: split.reconcileState
                )
            }
        }
        .sorted { $0.date < $1.date }
}

/// GnuCash's real Reconcile window pane titles (not "Deposits"/
/// "Withdrawals"): **Funds In** holds every non-negative candidate split,
/// **Funds Out** every negative one.
public struct ReconcilePanes: Sendable, Equatable {
    public let fundsIn: [ReconcileRow]
    public let fundsOut: [ReconcileRow]

    public init(fundsIn: [ReconcileRow], fundsOut: [ReconcileRow]) {
        self.fundsIn = fundsIn
        self.fundsOut = fundsOut
    }
}

public func reconcilePanes(_ rows: [ReconcileRow]) -> ReconcilePanes {
    ReconcilePanes(
        fundsIn: rows.filter { $0.value.num >= 0 },
        fundsOut: rows.filter { $0.value.num < 0 }
    )
}

/// The Reconciled Balance and Difference figures GnuCash's Reconcile
/// window computes live as splits are checked off. `isBalanced` is
/// exactly "Finish" button's own enablement rule: the Difference must be
/// precisely zero, never merely close.
public struct ReconcileProgress: Sendable, Equatable {
    public let reconciledBalance: Money
    public let difference: Money

    public init(reconciledBalance: Money, difference: Money) {
        self.reconciledBalance = reconciledBalance
        self.difference = difference
    }

    public var isBalanced: Bool { difference == .zero }
}

/// `reconciledBalance` = Starting Balance plus every currently-checked
/// split's value; `difference` = Ending Balance minus that reconciled
/// balance.
public func reconcileProgress(
    startingBalance: Money,
    checkedValues: [Money],
    endingBalance: Money
) throws -> ReconcileProgress {
    var reconciledBalance = startingBalance
    for value in checkedValues {
        reconciledBalance = try Money.add(reconciledBalance, value)
    }
    let difference = try Money.subtract(endingBalance, reconciledBalance)
    return ReconcileProgress(reconciledBalance: reconciledBalance, difference: difference)
}
