// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// What a report file gets to see: a copy of the book that nothing can be written into.
struct SchemeBook: Sendable {
    struct Account: Sendable {
        let guid: Guid
        let name: String
        let type: String
        let parent: Guid?
        let code: String
        let description: String
        let notes: String
        let color: String
        let isHidden: Bool
        let isPlaceholder: Bool
        let isTaxRelated: Bool
        let commodity: CommodityRef
    }

    /// What the app already knows of an entry, and the rest, which is only looked for when a file asks: a large book has a hundred thousand.
    final class Transaction: Sendable {
        let row: XMLBookDocument.TransactionRow
        let more: More

        init(row: XMLBookDocument.TransactionRow, more: More) { (self.row, self.more) = (row, more) }
    }

    enum More: Sendable {
        /// The entry as it stands in the file.
        case bytes(Data)
        indirect case known(Rest)
    }

    struct Rest: Sendable {
        var entered = 0
        var currency: CommodityRef?
        /// GnuCash's letter for an invoice or a payment.
        var kind = ""
        var actions: [Guid: String] = [:]
        /// Which lot each split is in.
        var lots: [Guid: Guid] = [:]
    }

    struct Price: Sendable {
        let guid: Guid
        let commodity: CommodityRef
        let currency: CommodityRef
        let time: Int
        let value: Money
    }

    struct Lot: Sendable {
        let guid: Guid
        let account: Guid
        let title: String
        let notes: String
    }

    struct Budget: Sendable {
        let guid: Guid
        let name: String
        let description: String
        /// The first and the last day of each.
        let periods: [(from: String, to: String)]
        let amounts: [Guid: [Int: Money]]
        let notes: [Guid: [Int: String]]
    }

    struct Business: Sendable {
        var documents: [BusinessDocument] = []
        var partners: [Partner] = []
        var jobs: [Job] = []
        var taxes: [TaxTable] = []
        var terms: [BillTerm] = []
    }

    let root: Guid
    let accounts: [Account]
    let transactions: [Transaction]
    let securities: [ListedSecurity]
    let prices: [Price]
    let currency: String
    let business: [OwnBusinessPart: String]
    let lots: [Lot]
    let budgets: [Budget]
    var trade = Business()
    /// What the plans will enter. Only there when a file asks for it.
    var planned: [PlannedEntry] = []
    /// In seconds, as if the phone stood in Greenwich: a report counts days, and its days are those of the person.
    let now: Int
}

extension SchemeBook.More {
    /// "2026-02-05 10:59:00 +0000" in the first <ts:date> after a tag. Without taking the whole entry apart.
    var entered: Int {
        switch self {
        case .known(let rest): return rest.entered
        case .bytes(let data):
            return data.withUnsafeBytes { bytes in
                Self.text(in: bytes, after: "date-entered>", tag: "date>").flatMap(SchemeDates.time) ?? 0
            }
        }
    }

    var currency: CommodityRef? {
        switch self {
        case .known(let rest): return rest.currency
        case .bytes(let data):
            return data.withUnsafeBytes { bytes in
                guard let space = Self.text(in: bytes, after: "currency>", tag: "space>"), let id = Self.text(in: bytes, after: "currency>", tag: "id>") else { return nil }
                return CommodityRef(space: space, id: decodeXmlEntities(id))
            }
        }
    }

    /// Of all splits, and the kind of the entry.
    var rest: SchemeBook.Rest {
        switch self {
        case .known(let rest): return rest
        case .bytes(let data): return XMLBookDocument.rest(of: data)
        }
    }

    /// The bytes between ">" and "<" of the first `tag` after `mark`. A closing tag comes later, so what is found is an opening one.
    private static func text(in bytes: UnsafeRawBufferPointer, after mark: String, tag: String) -> String? {
        guard let start = end(of: mark, in: bytes, from: 0), let first = end(of: tag, in: bytes, from: start) else { return nil }
        var last = first
        while last < bytes.count, bytes[last] != 60 { last += 1 }
        return String(decoding: bytes[first..<last], as: UTF8.self)
    }

    /// Only where it is the name of a tag, with or without a prefix.
    private static func end(of tag: String, in bytes: UnsafeRawBufferPointer, from: Int) -> Int? {
        let wanted = Array(tag.utf8)
        guard var place = bytes.baseAddress.map({ _ in from }) else { return nil }
        while place < bytes.count, let found = memchr(bytes.baseAddress! + place, 60, bytes.count - place) {
            var name = found - UnsafeMutableRawPointer(mutating: bytes.baseAddress!) + 1, look = name
            while look < bytes.count, look < name + 12, bytes[look] != 58, bytes[look] != 62, bytes[look] != 32 { look += 1 }
            if look < bytes.count, bytes[look] == 58 { name = look + 1 }
            if name + wanted.count <= bytes.count, wanted.indices.allSatisfy({ bytes[name + $0] == wanted[$0] }) { return name + wanted.count }
            place = name
        }
        return nil
    }
}

extension BookStore {
    /// With `showsPlans` also what is planned for the next twenty years, and what should have been entered already.
    func schemeBook(now: Int, showsPlans: Bool = false) throws -> SchemeBook {
        guard let document else { throw BookStoreError.cannotOpen }
        guard var book = document.schemeBook(now: now) else { throw BookStoreError.cannotOpen }
        book.trade = try .init(
            documents: documents(), partners: BusinessKind.allCases.flatMap { try partners($0) }, jobs: jobs(), taxes: document.taxTables(), terms: document.billTerms())
        if showsPlans { book.planned = try plannedEntries(from: "0001-01-01", to: "\(SchemeDates.parts(now).year + 20)-12-31") }
        return book
    }
}
