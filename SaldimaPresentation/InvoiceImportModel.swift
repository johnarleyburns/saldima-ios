// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Takes in invoices or bills from a CSV file, such as one from Advocatra or for
/// desktop GnuCash.
@MainActor
@Observable
public final class InvoiceImportModel: Identifiable {
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: String
        public let title: String
        /// "Mar 3, 2027, 2 lines. New customer."
        public let summary: String
        public let amount: String
        public let isUsable: Bool
    }

    public let kind: BusinessKind
    public private(set) var isWorking = false
    public private(set) var problem: String?
    public private(set) var outcome: String?
    public private(set) var isDayFirst: Bool
    /// For lines whose category is not in the book.
    public var fallback: Guid?
    /// Posting is what makes an invoice income. On the cash basis, that is only the payment.
    public var posts: Bool
    /// Then nothing is posted before it is paid.
    public var isCash: Bool { business.isCash == true }

    private var data: Data?
    private var file: InvoiceFile?
    private let business: BusinessModel

    public init(_ business: BusinessModel) {
        self.business = business
        kind = business.kind
        isDayFirst = !business.when.monthFirst
        posts = false
        fallback = business.documents.sorted { $0.opened > $1.opened }.lazy.flatMap(\.lines).compactMap(\.accountId).first
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    public func read(_ data: Data) {
        (self.data, outcome) = (data, nil)
        parse()
        // What the file asks for, until the person says otherwise.
        posts = !isCash && file?.items.contains { $0.posted != nil } ?? false
    }

    public func setDayFirst(_ isDayFirst: Bool) {
        self.isDayFirst = isDayFirst
        parse()
    }

    private func parse() {
        guard let data else { return }
        do {
            file = try InvoiceFile(data, dayFirst: isDayFirst, today: business.when.dayOf(business.clock.now()).rawValue)
            problem = nil
        } catch {
            (file, problem) = (nil, (error as? ImportFormatError)?.message ?? say("This file could not be read."))
        }
    }

    public var asksForDates: Bool { file?.hasUnclearDates ?? false }
    public var warnings: [String] { file?.warnings ?? [] }
    public var isRead: Bool { file != nil }

    // MARK: What each of them means for the book

    private enum Fate { case new, changes(BusinessModel.Document), same, posted, unusable(String) }

    private func partner(of item: InvoiceFile.Item) -> PartnerChoice? {
        let numbered = item.partnerNumber.isEmpty ? nil : business.partners.first { $0.number == item.partnerNumber }
        guard !item.partnerName.isEmpty else { return numbered.map { .known($0.id) } }
        // The name decides. Another program's customer 1 need not be this book's.
        let named = business.partners.filter { $0.card.name.lowercased() == item.partnerName.lowercased() }
        if let known = named.first(where: { $0.id == numbered?.id }) ?? named.first { return .known(known.id) }
        return .new(PartnerCard(name: item.partnerName, email: item.email), number: numbered == nil ? item.partnerNumber : "")
    }

    /// By the whole path, or by a name that only one account has.
    private func account(_ path: String) -> Guid? {
        guard !path.isEmpty, let book = business.overview.overview else { return nil }
        let usable = book.accounts.filter { !$0.placeholder && $0.currency == book.book.currency }
        if let whole = usable.first(where: { $0.path.lowercased() == path.lowercased() }) { return whole.id }
        let named = usable.filter { $0.name.lowercased() == path.split(separator: ":").last?.lowercased() }
        return named.count == 1 ? named[0].id : nil
    }

    private func lines(_ item: InvoiceFile.Item) -> [SaveDocument.Line] {
        item.lines.compactMap { line in
            Day(line.day).map { day in
                .init(
                    date: day, text: line.text, action: line.action, quantity: Self.text(line.quantity), price: Self.text(line.price),
                    accountId: account(line.account) ?? fallback,
                    discount: kind == .invoice ? line.discount.map(LocalBook.shown) : nil,
                    tax: tax(line.tax).map { TaxChoice(id: $0.id, isIncluded: line.isTaxIncluded) })
            }
        }
    }

    private func tax(_ name: String) -> TaxRate? { business.taxRates.first { $0.name.lowercased() == name.lowercased() } }

    /// Without the tax, the invoice would be for less.
    private func missingTax(_ item: InvoiceFile.Item) -> String? { item.lines.map(\.tax).first { !$0.isEmpty && tax($0) == nil } }

    private static func text(_ money: Money) -> String { (try? money.formatted(fraction: max(money.denom, 1))) ?? "0" }

    private func fate(_ item: InvoiceFile.Item) -> Fate {
        if let problem = item.problem { return .unusable(problem) }
        if item.lines.isEmpty { return .unusable(say("It has no lines.")) }
        if let name = missingTax(item) { return .unusable(say("Your book has no sales tax \"\(name)\". Add it first.")) }
        guard let partner = partner(of: item) else {
            return .unusable(item.partnerNumber.isEmpty ? say("It does not say for whom it is.") : say("There is no customer \(item.partnerNumber) in your book."))
        }
        guard let old = business.documents.first(where: { $0.number == item.number }) else { return .new }
        guard partner == .known(old.partnerId) else { return .unusable(say("Your book has \(old.number) for \(old.partnerName)")) }
        if old.posted != nil { return .posted }
        let new = lines(item)
        let isSame = old.opened.rawValue == item.opened && (item.due == nil || item.due == old.due?.rawValue) && old.reference == item.reference
            && old.notes == item.notes && old.lines.count == new.count && zip(old.lines, new).allSatisfy { was, now in
                was.text == now.text && was.date == now.date && was.accountId == now.accountId
                    && InvoiceNumber.money(was.quantity)?.normalized() == InvoiceNumber.money(now.quantity)?.normalized()
                    && InvoiceNumber.money(was.price)?.normalized() == InvoiceNumber.money(now.price)?.normalized()
                    && was.discount == now.discount && was.tax == now.tax
            }
        return isSame ? .same : old.canEdit ? .changes(old) : .unusable(say("The draft in your book can only be changed in desktop GnuCash."))
    }

    public var rows: [Row] {
        (file?.items ?? []).map { item in
            let fate = fate(item)
            let count = item.lines.count == 1 ? say("1 line") : say("\(count: item.lines.count) lines")
            var said: String, isUsable = true
            switch fate {
            case .new:
                said = if case .new = partner(of: item) { kind == .invoice ? say("New customer") : say("New vendor") } else { "" }
            case .changes: said = say("Changes the draft in your book")
            case .same: (said, isUsable) = (posts ? say("Is in your book, and will be posted") : say("Is in your book already"), posts)
            case .posted: (said, isUsable) = (say("Is posted already, and stays as it is"), false)
            case .unusable(let why): (said, isUsable) = (why, false)
            }
            let day = Day(item.opened).map(business.when.fullDay) ?? ""
            let worked = item.problem == nil && missingTax(item) == nil ? business.worked(lines(item))?.total : nil
            let total = worked.flatMap { try? $0.formatted(fraction: 100) }.flatMap(Amount.init)
            let name = item.partnerName.isEmpty
                ? business.partners.first { $0.number == item.partnerNumber }?.card.name ?? say("Customer \(item.partnerNumber)") : item.partnerName
            return Row(
                id: item.number, title: "\(item.number)  \(name)", summary: [day, count, said].filter { !$0.isEmpty }.joined(separator: ", "),
                amount: total.map(business.money) ?? "", isUsable: isUsable)
        }
    }

    public var usable: Int { rows.count(where: \.isUsable) }

    /// Some lines name a category that the book does not have.
    public var needsFallback: Bool { file?.items.contains { $0.lines.contains { account($0.account) == nil } } ?? false }

    public func categories(search: String) -> CategoryList {
        guard let book = business.overview.overview else { return CategoryList(nothing: ()) }
        return kind == .invoice ? .earning(book, search: search) : .spending(book, search: search)
    }

    public var fallbackName: String? { fallback.flatMap(business.overview.account)?.name }

    /// A draft can wait for its category, and a posted one cannot.
    public var canAdd: Bool { !isWorking && outcome == nil && usable > 0 && (!posts || !needsFallback || fallback != nil) }

    public func add() async {
        guard canAdd, let file else { return }
        isWorking = true
        defer { isWorking = false }
        var items: [ImportDocuments.Item] = []
        for item in file.items {
            var id = business.ids.guid()
            switch fate(item) {
            case .new: break
            case .changes(let old): id = old.id
            case .same:
                guard posts, let old = business.documents.first(where: { $0.number == item.number }) else { continue }
                id = old.id
            case .posted, .unusable: continue
            }
            guard let partner = partner(of: item), let opened = Day(item.opened) else { continue }
            let on = item.posted.flatMap(Day.init) ?? opened
            let due = item.due.flatMap(Day.init) ?? (try? addDays(on.rawValue, 30)).flatMap(Day.init) ?? on
            items.append(.init(
                document: SaveDocument(
                    kind: kind, id: id, partner: partner, number: item.number, opened: opened, due: item.due.flatMap(Day.init),
                    reference: item.reference, notes: item.notes,
                    lines: lines(item)),
                posting: posts ? .init(on: on, due: max(on, due)) : nil))
        }
        let call = ImportDocuments(kind: kind, items: items)
        guard await business.run({ _ = try await $0.call(call) }) else {
            (problem, business.problem) = (business.problem, nil)
            return
        }
        let count = items.count
        outcome = switch (kind, posts, count) {
        case (.invoice, true, 1): say("1 invoice added and posted.")
        case (.invoice, true, _): say("\(count: count) invoices added and posted.")
        case (.invoice, false, 1): say("1 invoice added as a draft.")
        case (.invoice, false, _): say("\(count: count) invoices added as drafts.")
        // No file has any.
        case (.voucher, _, _): ""
        case (.bill, true, 1): say("1 bill added and posted.")
        case (.bill, true, _): say("\(count: count) bills added and posted.")
        case (.bill, false, 1): say("1 bill added as a draft.")
        case (.bill, false, _): say("\(count: count) bills added as drafts.")
        }
    }
}
