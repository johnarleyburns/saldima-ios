// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

public struct SplitRow: Equatable, Identifiable, Sendable {
    public let id: Guid
    public let account: String
    public let note: String?
    public let amount: String

    public var spoken: String {
        let said = amount.hasPrefix("\u{2212}") ? "minus \(amount.dropFirst())" : amount
        return [account, said, note].compactMap(\.self).joined(separator: ", ")
    }
}

/// One transaction, and its receipt. The receipt never holds up the rest.
@MainActor
@Observable
public final class TransactionModel {
    public enum Receipt: Equatable, Sendable {
        case none
        case loading
        case shown(Data)
        case failed(String)
    }

    public private(set) var transaction: BookTransaction?
    public private(set) var trouble: LoadTrouble?
    public private(set) var receipt: Receipt

    private let row: ActivityRow
    private let currency: String
    private let tools: any ToolCaller
    private let clock: any Clock
    private let when: WhenText
    private let onSignedOut: @MainActor () -> Void
    private var isLoading = false

    /// `currency` is the account's, for a transaction that names none.
    public init(
        row: ActivityRow,
        currency: String,
        tools: any ToolCaller,
        clock: any Clock,
        when: WhenText = WhenText(),
        onSignedOut: @escaping @MainActor () -> Void
    ) {
        self.row = row
        self.currency = currency
        self.tools = tools
        self.clock = clock
        self.when = when
        self.onSignedOut = onSignedOut
        receipt = row.entry.hasReceipt ? .loading : .none
    }

    public var title: String { row.title }

    /// Known from the list, so it is there before the rest.
    public var summary: String {
        let day = when.day(row.entry.date, now: clock.now())
        let parts: [String?] = [row.amount, day, row.entry.voided ? "Voided" : nil]
        return parts.compactMap(\.self).joined(separator: " \u{B7} ")
    }

    public var splits: [SplitRow] {
        guard let transaction else { return [] }
        return transaction.splits.map { split in
            let state: String? = switch split.reconcileState {
            case .cleared: "Cleared"
            case .reconciled: "Reconciled"
            default: nil
            }
            let parts: [String?] = [split.memo.isEmpty ? nil : split.memo, state]
            let notes = parts.compactMap(\.self)
            return SplitRow(
                id: split.splitId,
                account: split.accountPath.split(separator: ":").last.map(String.init) ?? split.accountPath,
                note: notes.isEmpty ? nil : notes.joined(separator: " \u{B7} "),
                amount: AmountText.text(split.amount, currency: transaction.currency ?? currency))
        }
    }

    /// Check number and notes, when there are any.
    public var extras: [DateFact] {
        guard let transaction else { return [] }
        return [("Number", transaction.num), ("Notes", transaction.notes)]
            .filter { !$0.1.isEmpty }.map { DateFact(label: $0.0, value: $0.1) }
    }

    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        async let details: Void = loadDetails()
        async let picture: Void = loadReceipt()
        _ = await (details, picture)
    }

    public func loadReceipt() async {
        guard row.entry.hasReceipt else { return }
        if case .shown = receipt { return }
        receipt = .loading
        do {
            let answer = try await tools.callWithImages(GetReceipt(transactionId: row.entry.transactionId))
            receipt = answer.images.first.map { .shown($0.data) }
                ?? .failed("This receipt is not a picture. Open it on saldima.com.")
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            receipt = .failed(Self.explanation(of: error))
        }
    }

    private func loadDetails() async {
        guard transaction == nil else { return }
        do {
            transaction = try await tools.call(
                GetTransaction(transactionId: row.entry.transactionId)).transaction
            trouble = nil
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            trouble = LoadTrouble(error)
        }
    }

    private static func explanation(of error: any Error) -> String {
        switch LoadTrouble(error) {
        case .offline: "The receipt needs a connection."
        case .refused(let message): message
        default: "The receipt could not be loaded."
        }
    }
}
