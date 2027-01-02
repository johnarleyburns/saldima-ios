// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

public struct SplitRow: Equatable, Identifiable, Sendable {
    public let id: Guid
    public let account: String
    public let note: String?
    public let amount: String

    public var spoken: String {
        let said = AmountText.spoken(amount)
        return [account, said, note].compactMap(\.self).joined(separator: ", ")
    }
}

/// What a list already knows about a transaction, to show before the rest.
public struct TransactionHeader: Hashable, Identifiable, Sendable {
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

    public private(set) var isChanging = false
    /// Why it was not deleted or voided.
    public private(set) var changeProblem: String?

    private var header: TransactionHeader
    private let onChange: @MainActor () async -> Void
    private var hasReceipt: Bool
    /// A photo on its way, with the key that makes a second try harmless.
    private var unsent: (photo: Data, key: String)?
    private let ids: any IDGenerator
    private let tools: any ToolCaller
    private let clock: any Clock
    private let when: WhenText
    private var isLoading = false

    public init(
        _ header: TransactionHeader,
        tools: any ToolCaller,
        clock: any Clock,
        ids: any IDGenerator,
        when: WhenText = WhenText(),
        onChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.header = header
        self.onChange = onChange
        hasReceipt = header.hasReceipt
        self.ids = ids
        self.tools = tools
        self.clock = clock
        self.when = when
        receipt = header.hasReceipt ? .loading : .none
    }

    public var id: Guid { header.id }
    public var title: String { header.title }

    /// Known from the list, so it is there before the rest.
    public var summary: String {
        let day = when.day(header.date, now: clock.now())
        let parts: [String?] = [header.amount, day, header.isVoided ? say("Voided") : nil]
        return parts.compactMap(\.self).joined(separator: " \u{B7} ")
    }

    public var splits: [SplitRow] {
        guard let transaction else { return [] }
        return transaction.splits.map { split in
            let state: String? = switch split.reconcileState {
            case .cleared: say("Cleared")
            case .reconciled: split.reconciledOn.map { say("Reconciled on \(when.day($0, now: clock.now()))") } ?? say("Reconciled")
            default: nil
            }
            let parts: [String?] = [split.memo.isEmpty ? nil : split.memo, state]
            let notes = parts.compactMap(\.self)
            return SplitRow(
                id: split.splitId,
                account: split.accountPath.split(separator: ":").last.map(String.init) ?? split.accountPath,
                note: notes.isEmpty ? nil : notes.joined(separator: " \u{B7} "),
                amount: Self.amount(of: split, in: transaction.currency ?? header.currency))
        }
    }

    /// What the account itself got.
    private static func amount(of split: BookTransaction.Split, in currency: String) -> String {
        // A profit is in the account of the shares, but no share moves.
        if let quantity = split.quantity, AmountText.direction(quantity) == .zero, AmountText.direction(split.amount) != .zero { return AmountText.text(split.amount, currency: currency) }
        return AmountText.text(split.quantity ?? split.amount, currency: split.unit ?? currency)
    }

    /// Check number and notes, when there are any.
    public var extras: [DateFact] {
        guard let transaction else { return [] }
        return [(say("Number"), transaction.num), (say("Notes"), transaction.notes)]
            .filter { !$0.1.isEmpty }.map { DateFact(label: $0.0, value: $0.1) }
    }

    /// The page that the entry is linked to.
    public var page: URL? { transaction?.docLink.flatMap(BookTransaction.page) }
    /// A file that desktop GnuCash knows, by its name. The phone cannot open it.
    public var linkedFile: String? {
        transaction?.docLink.flatMap(BookTransaction.linkedFile)
    }
    public var canLink: Bool { canChange && !hasReceipt }

    public func link(to address: String) async {
        guard canLink else { return }
        if await change(SetLink(transactionId: header.id, link: address), or: say("That was not saved. Please try again.")) { await reload() }
    }

    /// Not before it is known, and not when GnuCash has locked it.
    public var canChange: Bool { transaction.map { !$0.voided && $0.isLocked != true } ?? false }

    public var isVoided: Bool { transaction?.voided ?? header.isVoided }

    /// "This was reconciled" matters most to someone about to delete it.
    public var deleteWarning: String {
        transaction?.splits.contains { $0.reconcileState == .reconciled } == true
            ? say("It was reconciled with a statement, which will no longer add up. This cannot be undone.")
            : say("This cannot be undone.")
    }

    /// After it was edited: shows what the book says now.
    public func reload() async {
        guard let new = try? await tools.call(GetTransaction(transactionId: header.id)).transaction else { return }
        transaction = new
        let bought = new.splits.filter { AmountText.direction($0.amount) == .positive }
        header = TransactionHeader(
            id: new.guid, title: new.description.isEmpty ? say("No description") : new.description,
            amount: new.splits.count == 2 && bought.count == 1
                ? Self.amount(of: bought[0], in: new.currency ?? header.currency) : header.amount,
            date: new.date, currency: header.currency, isVoided: new.voided, hasReceipt: header.hasReceipt)
    }

    /// It stays in the book, with the reason, and counts for nothing.
    public func void(because reason: String) async {
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canChange, !reason.isEmpty else { return }
        if await change(VoidEntry(transactionId: header.id, reason: reason), or: say("It was not voided. Please try again.")) {
            await reload()
        }
    }

    /// One that is too old to be changed can still be reversed.
    public var canReverse: Bool { transaction.map { !$0.voided && $0.reversal == nil && $0.paper == nil } ?? false }

    public func reverse(on day: Date) async {
        guard canReverse else { return }
        if await change(ReverseEntry(transactionId: header.id, date: when.dayOf(day)), or: say("That was not saved. Please try again.")) { await reload() }
    }

    /// The entry that takes this one back.
    public var reversal: TransactionHeader? {
        guard let transaction, let other = transaction.reversal else { return nil }
        let bought = transaction.splits.first { AmountText.direction($0.amount) == .positive }
        return TransactionHeader(
            id: other.id, title: title, amount: bought.map { Self.amount(of: $0, in: transaction.currency ?? header.currency) } ?? "", date: other.date,
            currency: header.currency, isVoided: false, hasReceipt: false)
    }
    public var reversalText: String? { transaction?.reversal.map { when.fullDay($0.date) } }

    /// "Invoice 1001", when this posts or pays one.
    public var paper: (id: Guid, title: String)? {
        guard let paper = transaction?.paper else { return nil }
        return (paper.id, paper.isCreditNote ? say("Credit note \(paper.number)")
            : paper.kind.pick(say("Invoice \(paper.number)"), say("Bill \(paper.number)"), say("Expense voucher \(paper.number)")))
    }

    public func unvoid() async {
        guard isVoided else { return }
        if await change(UnvoidEntry(transactionId: header.id), or: say("It is still voided. Please try again.")) { await reload() }
    }

    /// True once it is out of the book.
    public func delete() async -> Bool {
        guard canChange else { return false }
        return await change(DeleteEntry(transactionId: header.id), or: say("It was not deleted. Please try again."))
    }

    private func change(_ call: some ToolCall, or excuse: String) async -> Bool {
        guard !isChanging else { return false }
        (isChanging, changeProblem) = (true, nil)
        defer { isChanging = false }
        do {
            _ = try await tools.call(call)
        } catch {
            changeProblem = if case .refused(let message) = LoadTrouble(error) { message } else { excuse }
            return false
        }
        await onChange()
        return true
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
                ?? .failed(say("This receipt is not a picture."))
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
        } catch {
            attachProblem = switch LoadTrouble(error) {
            case .offline: say("No connection. The photo is not saved yet.")
            case .refused(let message): message
            default: say("The photo was not saved. Please try again.")
            }
        }
    }

    private func loadDetails() async {
        guard transaction == nil else { return }
        do {
            transaction = try await tools.call(
                GetTransaction(transactionId: header.id)).transaction
            trouble = nil
        } catch {
            trouble = LoadTrouble(error)
        }
    }

    private static func explanation(of error: any Error) -> String {
        switch LoadTrouble(error) {
        case .offline: say("The receipt needs a connection.")
        case .refused(let message): message
        default: say("The receipt could not be loaded.")
        }
    }
}

extension BookTransaction {
    /// Only pages on the web are opened. Anything else in a book can be from anywhere.
    static func page(_ link: String) -> URL? {
        guard let url = URL(string: link), ["https", "http"].contains(url.scheme?.lowercased()), url.host()?.contains(".") == true else { return nil }
        return url
    }

    /// The name of a file that only desktop GnuCash can open.
    static func linkedFile(_ link: String) -> String? {
        guard !link.isEmpty, page(link) == nil, !PhoneBooks.isReceiptPath(link) else { return nil }
        let name = link.split(separator: "/").last.map(String.init) ?? link
        return name.removingPercentEncoding ?? name
    }
}
