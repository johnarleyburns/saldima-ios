// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The linked banks of one book, and every transaction they sent until someone
/// decides about it. Kept beside the book, without any key to the bank.
struct BankRecord: Codable, Equatable, Sendable {
    struct Connection: Codable, Equatable, Sendable {
        let id: Guid
        /// The bank's own names for its accounts, by its own ids.
        var accounts: [String: String]
    }

    struct Link: Codable, Equatable, Sendable {
        let id: Guid
        let connection: Guid
        let bankAccount: String
        let name: String
        /// The account in the book.
        let account: Guid
        /// The last time the bank answered, whether or not it had anything new.
        var checkedAt: Date?
        /// The last time it had something. The next look starts a day before this.
        var foundAt: Date?
        /// How far back the bank was asked.
        var since: Date?
    }

    enum Status: String, Codable, Sendable {
        case pending, imported, matched, skipped
    }

    struct Row: Codable, Equatable, Sendable {
        let id: Guid
        let link: Guid
        let bankId: String
        let date: String
        let amount: String
        let payee: String
        var status: Status
        var transaction: Guid?

        var cursor: String { "\(date).\(id)" }
    }

    var connections: [Connection] = []
    var links: [Link] = []
    var rows: [Row] = []

    func pending(_ link: Guid? = nil) -> Int {
        rows.count { $0.status == .pending && (link == nil || $0.link == link) }
    }

    func waitingSince(_ link: Guid) -> String? {
        rows.lazy.filter { $0.status == .pending && $0.link == link }.map(\.date).min()
    }

    /// Adds what was not seen before, and says how many of those wait. One that is
    /// here already stays as it is, so a skipped one never comes back.
    mutating func add(_ fetched: [Row]) -> Int {
        var known = Set(rows.map { "\($0.link).\($0.bankId)" })
        let new = fetched.filter { known.insert("\($0.link).\($0.bankId)").inserted }
        rows += new
        return new.count { $0.status == .pending }
    }

    /// Settles what is in the book after all: the app can be closed between saving
    /// the book and saving this.
    mutating func settle(with recorded: [Guid: [String: Guid]]) {
        let accounts = Dictionary(uniqueKeysWithValues: links.map { ($0.id, $0.account) })
        for index in rows.indices where rows[index].status == .pending {
            guard let account = accounts[rows[index].link],
                  let transaction = recorded[account]?[rows[index].bankId] else { continue }
            rows[index].status = .matched
            rows[index].transaction = transaction
        }
    }

    /// Drops connections that nothing is linked to, and returns them.
    mutating func dropUnused(except kept: Guid? = nil) -> [Guid] {
        let used = Set(links.map(\.connection)).union([kept].compactMap(\.self))
        let unused = connections.map(\.id).filter { !used.contains($0) }
        connections.removeAll { unused.contains($0.id) }
        return unused
    }

    static func load(from books: PhoneBooks, _ id: String) throws -> BankRecord {
        guard let data = try books.bank(of: id) else { return BankRecord() }
        return try JSONDecoder().decode(BankRecord.self, from: data)
    }

    func save(to books: PhoneBooks, _ id: String) throws {
        try books.saveBank(JSONEncoder().encode(self), of: id)
    }
}

/// Guesses the category from what was chosen for similar names before.
struct PayeeHistory {
    private static let common: Set<String> = ["the", "and", "for", "with", "from", "autopay"]

    private let postings: [(words: [String], account: Guid)]
    private let byWord: [String: [Int]]

    /// `past` holds every other side of a transaction in this bank account.
    init(_ past: [(description: String, account: Guid)]) {
        var postings: [(words: [String], account: Guid)] = []
        var byWord: [String: [Int]] = [:]
        for (description, account) in past {
            let words = Self.words(in: description)
            guard !words.isEmpty else { continue }
            for word in Set(words) { byWord[word, default: []].append(postings.count) }
            postings.append((words, account))
        }
        self.postings = postings
        self.byWord = byWord
    }

    /// Nil without evidence. A default would only be a wrong guess.
    func account(for payee: String) -> Guid? {
        let wanted = Set(Self.words(in: payee))
        var scores: [Guid: Double] = [:]
        for word in wanted.sorted() {
            guard let found = byWord[word] else { continue }
            // Rare words say more than common ones.
            let weight = 1 / Double(found.count).squareRoot()
            for index in found {
                let (words, account) = postings[index]
                let shared = Double(words.count { wanted.contains($0) })
                scores[account, default: 0] += weight * shared / Double(words.count)
            }
        }
        return scores.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key
    }

    private static func words(in text: String) -> [String] {
        text.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
            .filter { $0.count > 2 && !common.contains($0) }
    }
}
