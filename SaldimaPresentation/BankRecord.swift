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

    /// The statements of one account, all of them together.
    struct Files: Codable, Equatable, Sendable {
        let id: Guid
        let account: Guid
        /// What the bank said last.
        var balance: String?
        var balanceOn: String?
        /// Not there in books from before December 26, 2026.
        var statements: [Statement]?
    }

    /// One file, and which lines it stands for. Some of them came another way.
    struct Statement: Codable, Equatable, Sendable {
        let batch: String
        let name: String
        let from: String
        let through: String
        let opening: String?
        let closing: String?
        var lines: [Guid]
    }

    /// A transfer that went to a bank. It is kept before it goes, so that one whose end nobody saw is not forgotten.
    struct Payment: Codable, Equatable, Sendable {
        let id: Guid
        let account: Guid
        let at: Date
        let payee: String
        let iban: String
        let amount: String
        let text: String
        let category: Guid?
        /// The bank said that it has it.
        var isCertain: Bool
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
        /// The file it came in. Nil for what a bank service sent.
        var batch: String?

        var cursor: String { "\(date).\(id)" }
    }

    var connections: [Connection] = []
    var links: [Link] = []
    var rows: [Row] = []
    /// Not there in books from before December 25, 2026.
    var files: [Files]?
    /// The newest last. Not there in books from before January 2, 2027.
    var payments: [Payment]?

    func pending(_ link: Guid? = nil) -> Int {
        rows.count { $0.status == .pending && (link == nil || $0.link == link) }
    }

    func waitingSince(_ link: Guid) -> String? {
        rows.lazy.filter { $0.status == .pending && $0.link == link }.map(\.date).min()
    }

    /// The account in the book that a row belongs to.
    func account(of link: Guid) -> Guid? {
        links.first { $0.id == link }?.account ?? files?.first { $0.id == link }?.account
    }

    /// Adds the lines of a file, but not those that came another way: in a file
    /// before, or from the bank service. Each of those stands for one line only, so
    /// two coffees on one day stay two. Says how many are new.
    mutating func add(_ lines: [Row], of statement: Statement, to source: Files) -> Int {
        let batch = statement.batch
        if let index = files?.firstIndex(where: { $0.id == source.id }) { files?[index] = source } else { files = (files ?? []) + [source] }
        var others = rows.filter { $0.batch != batch && account(of: $0.link) == source.account }
        // The same file again.
        guard !rows.contains(where: { $0.batch == batch }),
              files?.contains(where: { $0.statements?.contains { $0.batch == batch } ?? false }) != true else { return 0 }
        var new: [Row] = [], statement = statement
        for line in lines {
            if let twin = Self.nearest(to: line, in: others) {
                statement.lines.append(others.remove(at: twin).id)
            } else {
                new.append(line)
                statement.lines.append(line.id)
            }
        }
        rows += new
        if let index = files?.firstIndex(where: { $0.id == source.id }) {
            let before = files?[index].statements ?? []
            files?[index].statements = before + [statement]
        }
        return new.count
    }

    /// The line with this new id stands for the old one from now on.
    private mutating func replace(_ old: Guid, with new: Guid) {
        files = files?.map { file in
            var file = file
            file.statements = file.statements?.map { one in
                var one = one
                one.lines = one.lines.map { $0 == old ? new : $0 }
                return one
            }
            return file
        }
    }

    /// The same amount, on the same day in two files, or up to three days apart
    /// when one of them is from the bank service.
    private static func nearest(to row: Row, in others: [Row]) -> Int? {
        guard let day = Day(row.date) else { return nil }
        return others.indices.compactMap { index -> (index: Int, days: Int)? in
            let other = others[index]
            guard other.amount == row.amount, let there = Day(other.date) else { return nil }
            let days = there.days(to: day)
            return days <= (row.batch != nil && other.batch != nil ? 0 : 3) ? (index, days) : nil
        }.min { $0.days < $1.days }?.index
    }

    /// Adds what was not seen before, and says how many of those wait. One that is
    /// here already stays as it is, so a skipped one never comes back.
    mutating func add(_ fetched: [Row]) -> Int {
        var known = Set(rows.map { "\($0.link).\($0.bankId)" })
        var new = fetched.filter { known.insert("\($0.link).\($0.bankId)").inserted }
        // What a file brought first is not reviewed a second time.
        var taken: Set<Guid> = []
        for index in new.indices {
            let owner = account(of: new[index].link)
            let fromFiles = rows.filter { $0.batch != nil && !taken.contains($0.id) && account(of: $0.link) == owner }
            guard let twin = Self.nearest(to: new[index], in: fromFiles) else { continue }
            taken.insert(fromFiles[twin].id)
            if fromFiles[twin].status == .pending {
                // The bank service knows it better: this one waits instead.
                if let place = rows.firstIndex(where: { $0.id == fromFiles[twin].id }) { rows[place].status = .matched }
                replace(fromFiles[twin].id, with: new[index].id)
            } else {
                new[index].status = fromFiles[twin].status == .skipped ? .skipped : .matched
                new[index].transaction = fromFiles[twin].transaction
            }
        }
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

    private struct Posting {
        let words: [String]
        let account: Guid
        var times = 1
    }

    /// Each name once for each account, however often it was there.
    private let postings: [Posting]
    /// Where a word is, and how often in all.
    private let byWord: [String: (places: [Int], times: Int)]

    /// `past` holds every other side of a transaction in this bank account.
    init(_ past: [(description: String, account: Guid)]) {
        struct Seen: Hashable {
            let description: String
            let account: Guid
        }
        var places: [Seen: Int] = [:]
        var postings: [Posting] = []
        for (description, account) in past {
            let seen = Seen(description: description, account: account)
            if let place = places[seen] {
                postings[place].times += 1
            } else {
                places[seen] = postings.count
                postings.append(Posting(words: Self.words(in: description), account: account))
            }
        }
        var byWord: [String: (places: [Int], times: Int)] = [:]
        for (place, posting) in postings.enumerated() {
            for word in Set(posting.words) {
                byWord[word, default: ([], 0)].places.append(place)
                byWord[word, default: ([], 0)].times += posting.times
            }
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
            let weight = 1 / Double(found.times).squareRoot()
            for place in found.places {
                let posting = postings[place]
                let shared = Double(posting.words.count { wanted.contains($0) } * posting.times)
                scores[posting.account, default: 0] += weight * shared / Double(posting.words.count)
            }
        }
        return scores.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key
    }

    private static func words(in text: String) -> [String] {
        // A name in Chinese or Japanese can be two letters long.
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
            .filter { ($0.count > 2 || !$0.allSatisfy(\.isASCII)) && !common.contains($0) }
    }
}
