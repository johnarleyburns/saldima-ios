// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// One line of "how current is this?".
public struct DateFact: Equatable, Identifiable, Sendable {
    public let label: String
    public let value: String
    /// A line of its own, so that the date never has to share.
    public let detail: String?

    init(label: String, value: String, detail: String? = nil) {
        self.label = label
        self.value = value
        self.detail = detail
    }

    public var id: String { label }
}

/// The same for one account.
public struct AccountDates: Equatable, Identifiable, Sendable {
    public let id: Guid
    public let name: String
    public let line: String
}

/// Says how old the numbers on the screen are, and where they come from.
public struct BookDates: Sendable {
    private let when: WhenText
    private let now: Date

    public init(when: WhenText, now: Date) {
        self.when = when
        self.now = now
    }

    /// For the whole book. `downloadedAt` is when this phone last got it.
    public func facts(_ fresh: Overview.Freshness, downloadedAt: Date) -> [DateFact] {
        var facts = [
            DateFact(label: say("As of"), value: moment(downloadedAt)),
            DateFact(label: say("Last change"), value: fresh.changedAt.map { moment($0.date) } ?? say("Never")),
            bank(fresh),
            DateFact(label: say("Newest transaction"), value: day(fresh.latestTransactionOn)),
            DateFact(label: say("Last reconciled"), value: day(fresh.reconciledOn)),
        ]
        // These only mean something once there is one.
        if let since = fresh.waitingSince {
            facts.append(DateFact(label: say("Bank items waiting since"), value: day(since)))
        }
        if let closed = fresh.closedThrough {
            facts.append(DateFact(label: say("Books closed through"), value: day(closed)))
        }
        return facts
    }

    /// Under one account, or nil for one that is not kept against a bank.
    public func line(for account: Overview.Account) -> String? {
        guard account.bankUpdatedAt != nil || account.reconciledOn != nil || account.bankLinked else { return nil }
        let bank = account.bankUpdatedAt.map { when.shortDay($0.date, now: now) } ?? say("never")
        let newest = account.latestTransactionOn.map { when.shortDay($0, now: now) } ?? say("none")
        let reconciled = account.reconciledOn.map { when.shortDay($0, now: now) } ?? say("never")
        var parts = [say("Bank \(bank)"), say("Newest \(newest)"), say("Reconciled \(reconciled)")]
        if let since = account.waitingSince {
            parts.append(say("Waiting since \(when.shortDay(since, now: now))"))
        }
        return parts.joined(separator: " \u{B7} ")
    }

    private func bank(_ fresh: Overview.Freshness) -> DateFact {
        let label = say("Last bank update")
        guard let at = fresh.bankUpdatedAt else { return DateFact(label: label, value: say("Never")) }
        let source: String? = switch fresh.bankUpdatedBy {
        case .simplefin: say("From your bank service")
        case .statement: say("From an imported statement")
        case .unknown, nil: nil
        }
        return DateFact(label: label, value: moment(at.date), detail: source)
    }

    private func moment(_ date: Date) -> String {
        let text = when.moment(date, now: now)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private func day(_ day: Day?) -> String {
        day.map { when.shortDay($0, now: now) } ?? say("Never")
    }
}
