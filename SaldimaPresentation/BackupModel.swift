// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaCore

/// Copies every book on this phone to a folder that the person picked, by itself:
/// when the app is opened and when it is left, if there is something new.
@MainActor
@Observable
public final class BackupModel {
    /// What the front page says about it.
    public enum Advice: Equatable, Sendable {
        /// There is no backup, and nobody has said "not now" this week.
        case offer
        case overdue(String)
    }

    struct Plan: Codable, Equatable {
        struct Made: Codable, Equatable {
            var at: Date
            /// When the book had last been written then.
            var bookFrom: Date?
            /// Oldest first.
            var files: [String]
        }

        struct Place: Codable, Equatable {
            var mark: Data
            var name: String
            var isLocked: Bool
        }

        var place: Place?
        var notNowAt: Date?
        var made: [String: Made] = [:]
    }

    /// One a day is kept, for this many days with changes.
    public static let limit = 14
    public static let shortestPassword = 8
    private static let week: TimeInterval = 7 * 86_400

    private var plan: Plan
    public var isRunning: Bool { running != nil }
    private var running: Task<Void, Never>?
    public private(set) var problem: String?

    private let books: PhoneBooks
    private let folder: any BackupFolder
    private let password: any BackupPassword
    private let cryptography: any Cryptography
    private let clock: any Clock
    private let when: WhenText
    /// How hard a password is to guess. Tests take less.
    private let work: Int

    init(parts: AppParts) {
        books = parts.books
        folder = parts.backupFolder
        password = parts.backupPassword
        cryptography = parts.cryptography
        clock = parts.clock
        when = parts.when
        work = parts.passwordWork
        plan = books.backupPlan.flatMap { try? JSONDecoder().decode(Plan.self, from: $0) } ?? Plan()
    }

    public var folderName: String? { plan.place?.name }
    public var isLocked: Bool { plan.place?.isLocked ?? false }

    /// Of the open book. "Never" also after the folder was changed.
    public var last: String {
        guard let made = books.open.flatMap({ plan.made[$0.id] }) else { return say("Never") }
        let text = when.moment(made.at, now: clock.now())
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    public var advice: Advice? {
        let now = clock.now()
        guard let book = books.open else { return nil }
        guard plan.place != nil else {
            if let asked = plan.notNowAt, now.timeIntervalSince(asked) < Self.week { return nil }
            return .offer
        }
        guard let made = plan.made[book.id] else {
            return problem.map(Advice.overdue)
        }
        guard made.bookFrom != books.changedAt(book.id), now.timeIntervalSince(made.at) >= Self.week else { return nil }
        return .overdue(problem ?? say("The last backup is from \(when.shortDay(made.at, now: now))."))
    }

    public func notNow() {
        plan.notNowAt = clock.now()
        keep()
    }

    /// Why these cannot be used, or nil when they can.
    public static func problem(with password: String, again: String) -> String? {
        if password.count < shortestPassword { return say("Use at least \(count: shortestPassword) characters.") }
        return password == again ? nil : say("The two passwords are not the same.")
    }

    /// Starts with the first backup, so that a folder that does not work is noticed now.
    public func turnOn(in url: URL, password: String?) async {
        guard !isRunning else { return }
        problem = nil
        do {
            if let password { try await self.password.keep(password) } else { try? await self.password.forget() }
        } catch {
            return problem = say("This iPhone could not keep the password safely. Does it have a passcode?")
        }
        do {
            let (mark, name) = try await folder.remember(url)
            plan.place = .init(mark: mark, name: name, isLocked: password != nil)
            plan.made = [:]
            keep()
        } catch {
            return problem = say("That folder cannot be used. Please pick another one.")
        }
        await run()
    }

    /// The files stay where they are.
    public func turnOff() async {
        plan = Plan(notNowAt: clock.now())
        problem = nil
        keep()
        try? await password.forget()
    }

    /// Copies what changed since the last time, or everything when asked to.
    public func run(everything: Bool = false) async {
        while let running { await running.value }
        let task = Task {
            await copyBooks(everything)
            running = nil
        }
        running = task
        await task.value
    }

    private func copyBooks(_ everything: Bool) async {
        guard let place = plan.place else { return }
        problem = nil
        var secret: String?
        if place.isLocked {
            secret = try? await password.password()
            guard secret != nil else {
                return problem = say("This iPhone no longer has the password for your backups. Turn backups off and on again.")
            }
        }
        let all = books.all
        for (index, book) in all.enumerated() {
            let changed = books.changedAt(book.id)
            if !everything, let made = plan.made[book.id], made.bookFrom == changed { continue }
            // Two books of one name must not write over each other.
            let twins = all[..<index].count { $0.name == book.name }
            let name = Self.fileName(book.name + (twins > 0 ? " \(twins + 1)" : ""), on: today, isLocked: secret != nil)
            do {
                let file = try await copy(book.id, secret)
                // The folder may have been changed in the meantime.
                guard let mark = plan.place?.mark else { return }
                plan.place?.mark = try await folder.write(file, named: name, in: mark)
            } catch {
                return problem = say("The backup could not be saved in \(place.name). Is the folder still there?")
            }
            var files = plan.made[book.id]?.files ?? []
            files.removeAll { $0 == name }
            files.append(name)
            // Only ever a file that was written here.
            for old in files.dropLast(Self.limit) { try? await folder.remove(old, in: plan.place?.mark ?? place.mark) }
            plan.made[book.id] = .init(at: clock.now(), bookFrom: changed, files: files.suffix(Self.limit))
            keep()
        }
    }

    private var today: String { when.dayOf(clock.now()).rawValue }

    private func copy(_ id: String, _ secret: String?) async throws -> Data {
        let (books, clock, cryptography, work) = (books, clock, cryptography, work)
        return try await Task.detached(priority: .utility) {
            let file = try books.archive(id, clock: clock)
            guard let secret else { return file }
            return try Age(cryptography).lock(file, password: secret, work: work)
        }.value
    }

    private func keep() {
        try? books.saveBackupPlan(JSONEncoder().encode(plan))
    }

    /// "Alder Lane 2026-12-25.zip". What a file name cannot hold is left out.
    static func fileName(_ book: String, on day: String, isLocked: Bool) -> String {
        let plain = String(book.map { "/:\\".contains($0) || $0.isNewline ? " " : $0 })
        let name = plain.trimmingCharacters(in: .whitespaces).drop { $0 == "." }
        return "\(name.isEmpty ? say("Book") : String(name)) \(day).zip\(isLocked ? ".age" : "")"
    }
}
