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

    /// The one date for the first screen.
    public func asOf(_ downloadedAt: Date) -> String { moment(downloadedAt) }

    /// For the whole book. `downloadedAt` is when this phone last got it.
    public func facts(_ fresh: Overview.Freshness, downloadedAt: Date) -> [DateFact] {
        var facts = [
            DateFact(label: "As of", value: moment(downloadedAt)),
            DateFact(label: "Last change", value: fresh.changedAt.map { moment($0.date) } ?? "Never"),
            bank(fresh),
            DateFact(label: "Newest transaction", value: day(fresh.latestTransactionOn)),
            DateFact(label: "Last reconciled", value: day(fresh.reconciledOn)),
        ]
        // These only mean something once there is one.
        if let since = fresh.waitingSince {
            facts.append(DateFact(label: "Bank items waiting since", value: day(since)))
        }
        if let closed = fresh.closedThrough {
            facts.append(DateFact(label: "Books closed through", value: day(closed)))
        }
        return facts
    }

    /// Under one account, or nil for one that is not kept against a bank.
    public func line(for account: Overview.Account) -> String? {
        guard account.bankUpdatedAt != nil || account.reconciledOn != nil || account.bankLinked else { return nil }
        let bank = account.bankUpdatedAt.map { when.shortDay($0.date, now: now) } ?? "never"
        let newest = account.latestTransactionOn.map { when.shortDay($0, now: now) } ?? "none"
        let reconciled = account.reconciledOn.map { when.shortDay($0, now: now) } ?? "never"
        var parts = ["Bank \(bank)", "Newest \(newest)", "Reconciled \(reconciled)"]
        if let since = account.waitingSince {
            parts.append("Waiting since \(when.shortDay(since, now: now))")
        }
        return parts.joined(separator: " \u{B7} ")
    }

    private func bank(_ fresh: Overview.Freshness) -> DateFact {
        let label = "Last bank update"
        guard let at = fresh.bankUpdatedAt else { return DateFact(label: label, value: "Never") }
        let source: String? = switch fresh.bankUpdatedBy {
        case .simplefin: "From SimpleFIN"
        case .statement: "From an imported statement"
        case .unknown, nil: nil
        }
        return DateFact(label: label, value: moment(at.date), detail: source.flatMap { _ in nil })
    }

    private func moment(_ date: Date) -> String {
        let text = when.moment(date, now: now)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private func day(_ day: Day?) -> String {
        day.map { when.shortDay($0, now: now) } ?? "Never"
    }
}
