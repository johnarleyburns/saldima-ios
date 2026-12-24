// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

public struct ReceiptRow: Equatable, Identifiable, Sendable {
    public let header: TransactionHeader
    /// "Dec 21 · Office Supplies"
    public let detail: String

    public var id: Guid { header.id }
}

public struct ReceiptMonth: Equatable, Identifiable, Sendable {
    public let title: String
    public let rows: [ReceiptRow]

    public var id: String { title }
}

/// The Receipts tab: transactions that have a photo, and the one being added.
@MainActor
@Observable
public final class ReceiptsModel {
    public private(set) var trouble: LoadTrouble?
    /// One that was started and not saved.
    public private(set) var unfinished: NewReceiptModel?

    /// The most the server gives at once.
    static let limit = 500

    private var found: (book: String, transactions: [SearchTransactions.Found], isCut: Bool)?
    private var turn = 0
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let cache: SecureCache
    private let clock: any Clock
    private let ids: any IDGenerator
    private let when: WhenText
    private let onSignedOut: @MainActor () -> Void

    public init(
        tools: any ToolCaller, overview: OverviewModel, cache: SecureCache, clock: any Clock,
        ids: any IDGenerator, when: WhenText = WhenText(), onSignedOut: @escaping @MainActor () -> Void
    ) {
        self.tools = tools
        self.overview = overview
        self.cache = cache
        self.clock = clock
        self.ids = ids
        self.when = when
        self.onSignedOut = onSignedOut
    }

    private var book: String? { overview.overview?.book.id }

    public var isKnown: Bool { found != nil && found?.book == book }
    /// There are older ones than these.
    public var isCut: Bool { isKnown && found?.isCut == true }

    public var months: [ReceiptMonth] {
        guard isKnown, let found, let currency = overview.overview?.book.currency else { return [] }
        let now = clock.now()
        var months: [(String, [ReceiptRow])] = []
        for transaction in found.transactions {
            let title = when.month(of: transaction.date)
            let row = row(transaction, currency: currency, now: now)
            if months.last?.0 == title {
                months[months.count - 1].1.append(row)
            } else {
                months.append((title, [row]))
            }
        }
        return months.map { ReceiptMonth(title: $0, rows: $1) }
    }

    /// When the tab appears, after a new receipt, and when another book was opened.
    public func load() async {
        guard let book else { return }
        if found?.book != book {
            found = nil
            trouble = nil
            unfinished = nil
        }
        turn += 1
        let turn = turn
        if unfinished == nil { await findUnfinished(book) }
        do {
            let reply = try await tools.call(SearchTransactions(hasDocLink: true, limit: Self.limit))
            guard turn == self.turn, book == self.book else { return }
            // Files linked on a computer are not photos of receipts.
            let receipts = reply.transactions.filter { $0.docLink?.hasPrefix("receipts/") == true }
            found = (book, receipts, reply.transactions.count >= Self.limit)
            trouble = nil
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            if turn == self.turn, let trouble = LoadTrouble(error) { self.trouble = trouble }
        }
    }

    /// A new one from a photo. Nil until the book is known.
    public func start(_ photo: Data, lines: [String]) async -> NewReceiptModel? {
        guard let book else { return nil }
        let receipt = receipt(.init(book: book, key: ids.guid().rawValue), photo: nil)
        await receipt.take(photo, lines: lines)
        unfinished = receipt
        return receipt
    }

    public func discardUnfinished() async {
        await unfinished?.discard()
        unfinished = nil
    }

    private func findUnfinished(_ book: String) async {
        guard let draft = await cache.kept(NewReceiptModel.Fields.self, as: .receiptDraft)?.value,
              draft.book == book, let photo = await cache.kept(Data.self, as: .receiptPhoto)?.value,
              unfinished == nil, book == self.book
        else { return }
        unfinished = receipt(draft, photo: photo)
    }

    private func receipt(_ fields: NewReceiptModel.Fields, photo: Data?) -> NewReceiptModel {
        NewReceiptModel(
            fields: fields, photo: photo, tools: tools, overview: overview, cache: cache, clock: clock, when: when,
            onSaved: { [weak self] in
                guard let self else { return }
                self.unfinished = nil
                await self.load()
                await self.overview.refreshAfterChange()
            },
            onSignedOut: onSignedOut)
    }

    private func row(_ transaction: SearchTransactions.Found, currency: String, now: Date) -> ReceiptRow {
        let currency = transaction.currency ?? currency
        let paid = transaction.splits.filter { AmountText.direction($0.amount) == .negative }
        let bought = transaction.splits.filter { AmountText.direction($0.amount) == .positive }
        // The server's own figure for the side that is one split. Never a sum of ours.
        let whole = paid.count == 1 ? paid.first : bought.count == 1 ? bought.first : nil
        let about: String? = if transaction.voided {
            "Voided"
        } else if bought.count > 1 {
            "Split"
        } else {
            bought.first?.accountPath.split(separator: ":").last.map(String.init)
        }
        return ReceiptRow(
            header: TransactionHeader(
                id: transaction.guid,
                title: transaction.description.isEmpty ? "No description" : transaction.description,
                amount: whole.map { AmountText.text($0.amount, currency: currency, sign: .none) } ?? "",
                date: transaction.date, currency: currency, isVoided: transaction.voided, hasReceipt: true),
            detail: [when.shortDay(transaction.date, now: now), about]
                .compactMap(\.self).joined(separator: " \u{B7} "))
    }
}
