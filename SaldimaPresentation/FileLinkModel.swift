// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaCore

/// Keeps a book in step with a file outside the app, so that desktop GnuCash and
/// this phone can take turns. Neither side is ever written over: when both have
/// something new, the person decides, and the other one stays as a book of its own.
@MainActor
@Observable
public final class FileLinkModel {
    public enum Question: Equatable, Sendable {
        /// Both changed since they were last the same.
        case bothChanged
        /// Someone saved the file without what this phone had put in it, as desktop
        /// GnuCash does when it had the book open all the time.
        case phoneWasOverwritten
    }

    struct Link: Codable, Equatable {
        /// What one entry or account was, and what the phone made of it. Short
        /// digests, which tell nothing about the book.
        struct Change: Codable, Equatable {
            var before: String?
            var after: String?
        }

        var mark: Data
        var name: String
        /// Digests of both files when they last held the same book.
        var outside: Data
        var own: Data
        /// What this phone put into the file, until the file comes back with it.
        var given: [String: Change] = [:]
        var at: Date
    }

    private var links: [String: Link]
    public private(set) var question: Question?
    public private(set) var problem: String?
    public var isRunning: Bool { running != nil }
    private var running: Task<Void, Never>?
    /// A file that was just opened, while it is asked whether to keep in step with it.
    public private(set) var offer: (name: String, url: URL)?

    private let books: PhoneBooks
    private let files: any OutsideFile
    private let cryptography: any Cryptography
    private let clock: any Clock
    private let ids: any IDGenerator
    private let when: WhenText
    /// Puts another file in the place of the open book, and shows it.
    @ObservationIgnored var takeIn: (@MainActor (Data) async throws -> Void)?

    init(parts: AppParts) {
        books = parts.books
        files = parts.outsideFile
        cryptography = parts.cryptography
        clock = parts.clock
        ids = parts.ids
        when = parts.when
        let here = Set(books.all.map(\.id))
        links = (books.linkPlan.flatMap { try? JSONDecoder().decode([String: Link].self, from: $0) } ?? [:])
            .filter { here.contains($0.key) }
    }

    private var link: Link? {
        get { books.open.flatMap { links[$0.id] } }
        set {
            guard let id = books.open?.id else { return }
            links[id] = newValue
            keep()
        }
    }

    /// The file's name, or nil without one.
    public var fileName: String? { link?.name }

    public var last: String {
        guard let link else { return say("Never") }
        let text = when.moment(link.at, now: clock.now())
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: Linking

    func offer(_ url: URL, holding file: Data) {
        guard (try? BookFile.detect(prefix: file.prefix(4096))) == .xml else { return }
        offer = (url.lastPathComponent, url)
    }

    public func acceptOffer() async {
        guard let url = offer?.url else { return }
        offer = nil
        await start(with: url)
    }

    public func declineOffer() { offer = nil }

    /// Links the open book with a file. If they are not the same book already, it is asked which one counts.
    public func start(with url: URL) async {
        while let running { await running.value }
        guard let book = books.open else { return }
        (problem, question) = (nil, nil)
        do {
            let (mark, name) = try await files.remember(url)
            let (file, fresh) = try await files.read(mark)
            guard (try? BookFile.detect(prefix: file.prefix(4096))) == .xml else {
                return problem = say("Only a GnuCash file saved as XML can be kept in step. In GnuCash, use Save As and pick XML.")
            }
            let own = try Data(contentsOf: books.file(of: book.id))
            let same = try await books.digests(of: file) == books.digests(of: own)
            links[book.id] = Link(
                mark: fresh, name: name, outside: digest(file), own: digest(own), at: clock.now())
            if !same {
                // Neither is what the other one had before.
                links[book.id]?.outside = Data()
                links[book.id]?.own = Data()
                question = .bothChanged
            }
            keep()
        } catch PhoneBooks.Failure.notABook {
            problem = say("That is not a GnuCash book.")
        } catch {
            problem = say("That file cannot be used. Please pick another one.")
        }
    }

    /// Both stay as they are.
    public func stop() {
        link = nil
        (question, problem) = (nil, nil)
    }

    // MARK: Taking turns

    /// Brings over whatever is new on one side. When the app is opened, when it is
    /// left, and when asked.
    public func run() async {
        while let running { await running.value }
        guard link != nil else { return (question, problem) = (nil, nil) }
        let task = Task {
            await exchange()
            running = nil
        }
        running = task
        await task.value
    }

    private func exchange() async {
        guard let book = books.open, let link = links[book.id] else { return }
        // What is asked stays on the screen until the answer is known again.
        var asks: Question?, trouble: String?
        defer { (question, problem) = (asks, trouble) }
        do {
            let (file, mark) = try await files.read(link.mark)
            links[book.id]?.mark = mark
            let own = try Data(contentsOf: books.file(of: book.id))
            let isOutsideNew = digest(file) != link.outside, isOwnNew = digest(own) != link.own
            guard isOutsideNew || isOwnNew else { return keep() }
            let theirs = try await books.digests(of: file), ours = try await books.digests(of: own)
            if theirs == ours {
                // Saved again without a change, or the same change on both sides.
                settle(book.id, file, own, given: [:])
            } else if isOutsideNew, isOwnNew {
                asks = .bothChanged
            } else if isOutsideNew {
                let isUndone = link.given.contains { theirs[$0.key] == $0.value.before && $0.value.before != $0.value.after }
                if isUndone { return asks = .phoneWasOverwritten }
                try await take(file, for: book.id)
            } else {
                trouble = try await give(own, replacing: file, for: book.id, changes: Self.changes(from: theirs, to: ours))
            }
        } catch PhoneBooks.Failure.notABook {
            trouble = say("\u{201C}\(link.name)\u{201D} is damaged or no longer a GnuCash book. Nothing was changed.")
        } catch {
            trouble = say("\u{201C}\(link.name)\u{201D} could not be reached. Was it moved or deleted?")
        }
    }

    /// This phone's book counts. The file's becomes a book of its own here first.
    public func keepThisBook() async {
        await decide { book, file, own in
            try await self.setAside(file, say("\(book.name) (from the file)"), receiptsOf: nil)
            let (theirs, ours) = (try await self.books.digests(of: file), try await self.books.digests(of: own))
            self.problem = try await self.give(own, replacing: file, for: book.id, changes: Self.changes(from: theirs, to: ours))
        }
    }

    /// The file counts. This phone's book is kept beside it, with its receipts.
    public func keepTheFile() async {
        await decide { book, file, own in
            try await self.setAside(own, say("\(book.name) (from this iPhone)"), receiptsOf: book.id)
            try await self.take(file, for: book.id)
        }
    }

    private func decide(_ work: @escaping @MainActor (PhoneBook, Data, Data) async throws -> Void) async {
        while let running { await running.value }
        guard question != nil, let book = books.open, let link = links[book.id] else { return }
        let task = Task {
            do {
                let (file, mark) = try await files.read(link.mark)
                links[book.id]?.mark = mark
                try await work(book, file, Data(contentsOf: books.file(of: book.id)))
                question = nil
            } catch {
                problem = say("That did not work, and nothing was replaced. Please try again.")
            }
            running = nil
        }
        running = task
        await task.value
    }

    private func setAside(_ file: Data, _ name: String, receiptsOf id: String?) async throws {
        let open = books.open?.id
        _ = try await books.addCopy(file, named: name, attachmentsOf: id, clock: clock, ids: ids)
        if let open { try books.setOpen(open) }
    }

    private func take(_ file: Data, for id: String) async throws {
        if let takeIn { try await takeIn(file) } else { try books.replace(id, with: file) }
        settle(id, file, file, given: [:])
    }

    /// Returns why it was not written, or nil when it was.
    private func give(
        _ own: Data, replacing file: Data, for id: String, changes: [String: Link.Change]
    ) async throws -> String? {
        guard let link = links[id] else { return nil }
        // Compressed or not, as the person's file was.
        let new = try file.starts(with: [0x1F, 0x8B]) ? own : books.plain(own)
        let (cryptography, expected) = (cryptography, digest(file))
        guard try await files.replace(link.mark, with: new, if: { cryptography.sha256($0) == expected }) else {
            // Someone was quicker. Next time both have something new.
            return say("\u{201C}\(link.name)\u{201D} was being changed just now. Please try again.")
        }
        var given = link.given
        for (key, change) in changes { given[key] = .init(before: given[key].map(\.before) ?? change.before, after: change.after) }
        settle(id, new, own, given: given)
        return nil
    }

    private func settle(_ id: String, _ file: Data, _ own: Data, given: [String: Link.Change]) {
        links[id]?.outside = digest(file)
        links[id]?.own = digest(own)
        links[id]?.given = given
        links[id]?.at = clock.now()
        keep()
    }

    private func digest(_ data: Data) -> Data { cryptography.sha256(data) }

    private func keep() { try? books.saveLinkPlan(JSONEncoder().encode(links)) }

    private static func changes(from old: [String: String], to new: [String: String]) -> [String: Link.Change] {
        var changes: [String: Link.Change] = [:]
        for key in Set(old.keys).union(new.keys) where old[key] != new[key] {
            changes[key] = .init(before: old[key], after: new[key])
        }
        return changes
    }
}
