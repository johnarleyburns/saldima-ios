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

/// What a list already knows about a transaction, to show before the rest.
public struct TransactionHeader: Equatable, Identifiable, Sendable {
    public let id: Guid
    public let title: String
    public let amount: String
    public let date: Day
    /// The account's, for a transaction that names none.
    public let currency: String
    public let isVoided: Bool
    public let hasReceipt: Bool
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
    public private(set) var isAttaching = false
    /// Why a new photo is not on it yet. It can be sent again.
    public private(set) var attachProblem: String?

    private let header: TransactionHeader
    private var hasReceipt: Bool
    /// A photo on its way, with the key that makes a second try harmless.
    private var unsent: (photo: Data, key: String)?
    private let ids: any IDGenerator
    private let tools: any ToolCaller
    private let clock: any Clock
    private let when: WhenText
    private let onSignedOut: @MainActor () -> Void
    private var isLoading = false

    public init(
        _ header: TransactionHeader,
        tools: any ToolCaller,
        clock: any Clock,
        ids: any IDGenerator,
        when: WhenText = WhenText(),
        onSignedOut: @escaping @MainActor () -> Void
    ) {
        self.header = header
        hasReceipt = header.hasReceipt
        self.ids = ids
        self.tools = tools
        self.clock = clock
        self.when = when
        self.onSignedOut = onSignedOut
        receipt = header.hasReceipt ? .loading : .none
    }

    public var id: Guid { header.id }
    public var title: String { header.title }

    /// Known from the list, so it is there before the rest.
    public var summary: String {
        let day = when.day(header.date, now: clock.now())
        let parts: [String?] = [header.amount, day, header.isVoided ? "Voided" : nil]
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
                amount: AmountText.text(split.amount, currency: transaction.currency ?? header.currency))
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
        guard hasReceipt else { return }
        if case .shown = receipt { return }
        receipt = .loading
        do {
            let answer = try await tools.callWithImages(GetReceipt(transactionId: header.id))
            receipt = answer.images.first.map { .shown($0.data) }
                ?? .failed("This receipt is not a picture. Open it on saldima.com.")
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            receipt = .failed(Self.explanation(of: error))
        }
    }

    /// Puts a photo on it, instead of the one there may be.
    public func attach(_ photo: Data) async {
        guard !isAttaching else { return }
        unsent = (photo, ids.guid().rawValue)
        await sendAgain()
    }

    public func sendAgain() async {
        guard let unsent, !isAttaching else { return }
        isAttaching = true
        attachProblem = nil
        defer { isAttaching = false }
        do {
            _ = try await tools.call(AttachReceipt(
                idempotencyKey: unsent.key, transactionId: header.id,
                image: ReceiptImage(unsent.photo, mimeType: .jpeg), replace: hasReceipt ? true : nil))
            self.unsent = nil
            hasReceipt = true
            receipt = .shown(unsent.photo)
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            attachProblem = switch LoadTrouble(error) {
            case .offline: "No connection. The photo is not saved yet."
            case .refused(let message): message
            default: "The photo was not saved. Please try again."
            }
        }
    }

    private func loadDetails() async {
        guard transaction == nil else { return }
        do {
            transaction = try await tools.call(
                GetTransaction(transactionId: header.id)).transaction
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
