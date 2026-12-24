// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// A receipt on its way into the book.
///
/// It is kept, encrypted, until it is saved or thrown away, so a lock or a call
/// in the middle loses nothing. Saving it twice posts it once.
@MainActor
@Observable
public final class NewReceiptModel: Identifiable {
    public enum Step: Equatable, Sendable {
        case editing
        case saving
        /// The book may already have this purchase.
        case asking([Match])
        case saved
    }

    public struct Match: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let title: String
        public let detail: String
        public let amount: String
        public let hasReceipt: Bool
    }

    struct Fields: Codable, Equatable, Sendable {
        let book: String
        /// The same for every try, so the server can tell a retry.
        let key: String
        var amount = ""
        var shop = ""
        var date: Day?
        var category: Guid?
        var paidFrom: Guid?
        var sent: Sent?

        /// Set while it is not known whether the server saved it.
        struct Sent: Codable, Equatable, Sendable {
            let at: Date
            let attachTo: Guid?
        }
    }

    /// What was picked before, to start from next time.
    struct Habits: Codable, Equatable, Sendable {
        var paidFrom: Guid?
        var categories: [String: Guid] = [:]
    }

    /// The server remembers a key for a day. After that, a repeat is a new one.
    private static let retryWindow: TimeInterval = 20 * 3600

    public private(set) var step = Step.editing
    public private(set) var problem: String?
    public private(set) var photo: Data?
    /// True when something was read off the photo, and should be checked.
    public private(set) var wasRead = false

    private var fields: Fields { didSet { keep() } }
    private var habits = Habits()
    private var read: (amount: String, shop: String, date: Day?) = ("", "", nil)
    private var writing: Task<Void, Never>?

    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let cache: SecureCache
    private let clock: any Clock
    private let when: WhenText
    private let onSaved: @MainActor () async -> Void
    private let onSignedOut: @MainActor () -> Void

    init(
        fields: Fields, photo: Data?, tools: any ToolCaller, overview: OverviewModel, cache: SecureCache,
        clock: any Clock, when: WhenText, onSaved: @escaping @MainActor () async -> Void,
        onSignedOut: @escaping @MainActor () -> Void
    ) {
        self.fields = fields
        self.photo = photo
        self.tools = tools
        self.overview = overview
        self.cache = cache
        self.clock = clock
        self.when = when
        self.onSaved = onSaved
        self.onSignedOut = onSignedOut
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    // MARK: The form

    public var amount: String {
        get { fields.amount }
        set { fields.amount = newValue }
    }

    public var shop: String {
        get { fields.shop }
        set { fields.shop = newValue }
    }

    public var date: Day? {
        get { fields.date }
        set { fields.date = newValue }
    }

    public var category: Guid? {
        get { fields.category }
        set { fields.category = newValue }
    }

    public var paidFrom: Guid? {
        get { fields.paidFrom }
        set { fields.paidFrom = newValue }
    }

    public var categoryName: String? { name(of: category) }
    public var paidFromName: String? { name(of: paidFrom) }

    /// Changing it now could leave the book saying something else.
    public var isUnsure: Bool { fields.sent != nil }

    public var canSave: Bool { step == .editing && photo != nil && (isUnsure || call(dryRun: true) != nil) }

    /// For the date picker.
    public var pickedDate: Date {
        get { date.flatMap(when.date(of:)) ?? clock.now() }
        set { date = when.dayOf(newValue) }
    }

    public var latestDate: Date { clock.now() }

    private func name(of id: Guid?) -> String? {
        id.flatMap { overview.account($0) }?.name
    }

    /// "31.08", "$1,234.50" or "31,08" as the server wants it. Nil for nothing, or for no amount.
    static func amount(from text: String) -> Amount? {
        var digits = text.filter { !$0.isWhitespace && $0 != "$" }
        if let mark = digits.lastIndex(where: { $0 == "." || $0 == "," }) {
            let cents = digits[digits.index(after: mark)...]
            let whole = digits[..<mark].filter { $0 != "," && $0 != "." }
            // "1,234" has no cents in it.
            digits = cents.count == 3 && digits[mark] == "," ? whole + cents : whole + "." + cents
            if cents.isEmpty { digits.removeLast() }
        }
        guard digits.isEmpty, digits.wholeMatch(of: /\d+(\.\d{1,2})?/) != nil, digits.contains(where: { ("1"..."9").contains($0) })
        else { return nil }
        return Amount(digits)
    }

    // MARK: The photo

    /// A first photo, or a better one. What a person typed is never written over.
    public func take(_ photo: Data, lines: [String]) async {
        self.photo = photo
        let photoCache = cache
        let previous = writing
        writing = Task {
            await previous?.value
            await photoCache.keep(photo, as: .receiptPhoto)
        }
        habits = await cache.kept(Habits.self, as: .receiptHabits(book: fields.book))?.value ?? Habits()
        let text = ReceiptText(lines: lines.filter(\.isEmpty), today: when.dayOf(clock.now()), monthFirst: when.monthFirst)
        var next = fields
        if let total = text.total?.rawValue, next.amount == read.amount {
            next.amount = total
            read.amount = total
        }
        if let shop = text.shop, next.shop == read.shop {
            next.shop = shop
            read.shop = shop
        }
        if let date = text.date, next.date == read.date {
            next.date = date
            read.date = date
        }
        if next.paidFrom == nil, name(of: habits.paidFrom) != nil { next.paidFrom = habits.paidFrom }
        let usual = habits.categories[next.shop.lowercased()]
        if next.category == nil, name(of: usual) != nil { next.category = usual }
        wasRead = text.total != nil || text.shop != nil || text.date != nil
        fields = next
    }

    // MARK: Saving

    public func save() async {
        guard canSave, photo == nil else { return }
        problem = nil
        if let sent = fields.sent {
            if clock.now().timeIntervalSince(sent.at) < Self.retryWindow {
                return await send(attachingTo: sent.attachTo)
            }
            fields.sent = nil
        }
        guard let question = call(dryRun: true) else { return }
        step = .saving
        do {
            let matches = try await tools.call(question).possibleMatches
            if matches.isEmpty {
                await send(attachingTo: nil)
            } else {
                step = .asking(matches.map { match($0) })
            }
        } catch {
            fail(error, isUnsure: false)
        }
    }

    /// It is another purchase after all.
    public func recordSeparately() async {
        guard case .asking = step else { return }
        await send(attachingTo: nil)
    }

    /// Puts the photo on what is there. This posts nothing.
    public func attach(to id: Guid) async {
        guard case .asking = step else { return }
        await send(attachingTo: id)
    }

    /// Back from the question to the form.
    public func goBack() {
        if case .asking = step { step = .editing }
    }

    /// Throws it away.
    public func discard() async {
        await writing?.value
        await cache.forget(.receiptDraft)
        await cache.forget(.receiptPhoto)
    }

    /// Until everything typed so far is on the phone's disk.
    public func finishWriting() async { await writing?.value }

    private func send(attachingTo id: Guid?) async {
        guard let photo else { return }
        let image = ReceiptImage(photo, mimeType: .jpeg)
        step = .saving
        if fields.sent == nil { fields.sent = .init(at: clock.now(), attachTo: id) }
        // If the app goes away now, the next try still knows.
        await finishWriting()
        do {
            if let id {
                _ = try await tools.call(AttachReceipt(idempotencyKey: fields.key, transactionId: id, image: image))
            } else if let post = call(dryRun: false, image: image) {
                _ = try await tools.call(post)
            } else {
                fields.sent = nil
                step = .editing
                return
            }
        } catch {
            // The server's own refusal is certain. Silence is not.
            return fail(error, isUnsure: !(error is ToolFailure || error as? ClientError == .signedOut))
        }
        await remember(isPosted: id == nil)
        await discard()
        step = .saved
        await onSaved()
    }

    private func fail(_ error: any Error, isUnsure: Bool) {
        step = .editing
        if !isUnsure { fields.sent = nil }
        if case ClientError.signedOut = error { return onSignedOut() }
        if isUnsure {
            problem = "Saldima did not answer, so this may be saved already. Tap Save to try again. It will not be saved twice."
            return
        }
        problem = switch LoadTrouble(error) {
        case .offline: "No connection. The receipt is kept on this iPhone until you save it."
        case .refused(let message): message
        case .serverBusy: "Saldima is not answering. Try again in a minute."
        default: "That was not saved. Please try again."
        }
    }

    private func call(dryRun: Bool, image: ReceiptImage? = nil) -> CreateReceipt? {
        let shop = fields.shop.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Self.amount(from: fields.amount), !shop.isEmpty, let date, let category, let paidFrom,
              category != paidFrom
        else { return nil }
        return CreateReceipt(
            idempotencyKey: fields.key, image: image, date: date, description: String(shop.prefix(200)),
            amount: amount, expenseAccountId: category, paymentAccountId: paidFrom, dryRun: dryRun ? true : nil)
    }

    private func match(_ found: CreateReceipt.Reply.PossibleMatch) -> Match {
        Match(
            id: found.transactionId,
            title: found.description.isEmpty ? "No description" : found.description,
            detail: [when.shortDay(found.date, now: clock.now()), paidFromName]
                .compactMap(\.self).joined(separator: " \u{B7} "),
            amount: AmountText.text(found.amount, currency: overview.overview?.book.currency ?? "USD"),
            hasReceipt: found.hasReceipt)
    }

    private func remember(isPosted: Bool) async {
        guard isPosted else { return }
        habits.paidFrom = fields.paidFrom
        habits.categories[fields.shop.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = fields.category
        await cache.keep(habits, as: .receiptHabits(book: fields.book))
    }

    private func keep() {
        let (fields, cache, previous) = (fields, cache, writing)
        writing = Task {
            await previous?.value
            await cache.keep(fields, as: .receiptDraft)
        }
    }
}
