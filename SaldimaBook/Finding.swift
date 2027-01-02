// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// What to look for in the whole book. Everything that is set has to be true.
public struct Finding: Equatable, Sendable {
    /// Each of these is somewhere in the description, number, notes or a memo. A number can also be the amount of a side.
    public var words: String
    /// One side in any of these.
    public var accounts: Set<Guid>?
    public var from: String?
    public var to: String?
    /// Without a sign.
    public var least: Money?
    public var most: Money?
    /// GnuCash's letters: n, c, y, f and v.
    public var states: Set<String>?
    public var isLinked = false

    public init(words: String = "", accounts: Set<Guid>? = nil, from: String? = nil, to: String? = nil, least: Money? = nil, most: Money? = nil, states: Set<String>? = nil, isLinked: Bool = false) {
        (self.words, self.accounts, self.from, self.to, self.least, self.most, self.states, self.isLinked) = (words, accounts, from, to, least, most, states, isLinked)
    }

    /// "Café" is found by "cafe".
    static func plain(_ text: String) -> String {
        // Most texts have nothing to fold, and folding is slow.
        text.utf8.allSatisfy { $0 < 128 } ? text.lowercased() : text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func size(_ money: Money) -> Money { (money.num < 0 ? money.negated() : money).normalized() }

    /// The amount is that of the same side that is in the account and in that state.
    public func fits(_ split: StoredSplit) -> Bool {
        if let accounts, !accounts.contains(split.accountGuid) { return false }
        if let states, !states.contains(split.reconcileState) { return false }
        guard least != nil || most != nil else { return true }
        let size = Self.size(split.voidFormerValue ?? split.value)
        if let least, Self.isLess(size, least) { return false }
        if let most, Self.isLess(most, size) { return false }
        return true
    }

    private static func isLess(_ one: Money, _ other: Money) -> Bool {
        // Neither is ever near the end of what fits, and if it is, this is only a search.
        one.num.multipliedFullWidth(by: other.denom) < other.num.multipliedFullWidth(by: one.denom)
    }
}

public struct FoundTransaction: Equatable, Sendable {
    public let transaction: StoredTransaction
    public let number: String
    public let notes: String
    public let currency: String?
}

extension XMLBookDocument {
    /// Everything that is written about each entry, ready to be looked through. Made once until the book changes.
    func writtenText() -> [Guid: String] {
        if let known = writtenCache, known.changes == changes { return known.texts }
        var texts: [Guid: String] = [:]
        for transaction in transactions() {
            var text = transaction.description
            for more in [transaction.number, transaction.notes] where !more.isEmpty { text += "\n" + more }
            for split in transaction.splits where !split.memo.isEmpty { text += "\n" + split.memo }
            texts[transaction.guid] = Finding.plain(text)
        }
        writtenCache = (changes, texts)
        return texts
    }
}

extension BookStore {
    /// The newest first, no more than `limit`.
    public func find(_ finding: Finding, limit: Int) throws -> [FoundTransaction] {
        guard let document else { throw BookStoreError.cannotOpen }
        let words = Finding.plain(finding.words).split(whereSeparator: \.isWhitespace).map { word in
            (text: String(word), size: InvoiceFile.number(String(word)).map(Finding.size))
        }
        let texts = words.isEmpty ? [:] : document.writtenText()
        var found: [FoundTransaction] = []
        for transaction in try transactions() {
            let day = transaction.date.prefix(10)
            if let from = finding.from, day < from { continue }
            if let to = finding.to, day > to { continue }
            if finding.isLinked, transaction.docLink?.isEmpty != false { continue }
            guard transaction.splits.contains(where: finding.fits) else { continue }
            let text = texts[transaction.guid] ?? ""
            let hasAll = words.allSatisfy { word in
                text.contains(word.text)
                    || word.size.map { size in transaction.splits.contains { Finding.size($0.voidFormerValue ?? $0.value) == size } } == true
            }
            guard hasAll else { continue }
            let (number, notes) = document.numberAndNotes(of: transaction.guid)
            found.append(FoundTransaction(transaction: transaction, number: number, notes: notes, currency: document.currency(of: transaction.guid)))
            if found.count >= limit { break }
        }
        return found
    }
}
