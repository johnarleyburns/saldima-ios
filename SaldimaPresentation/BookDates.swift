// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient

/// One line of "how current is this?".
public struct DateFact: Equatable, Identifiable, Sendable {
    public let label: String
    public let value: String

    public var id: String { label }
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
            DateFact(label: "As of", value: moment(downloadedAt)),
            DateFact(label: "Last change", value: fresh.changedAt.map { moment($0.date) } ?? "Never"),
            DateFact(label: "Last bank update", value: bank(fresh)),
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

    private func bank(_ fresh: Overview.Freshness) -> String {
        guard let at = fresh.bankUpdatedAt else { return "Never" }
        let source = switch fresh.bankUpdatedBy {
        case .simplefin: " (SimpleFIN)"
        case .statement: " (statement)"
        case .unknown, nil: ""
        }
        return moment(at.date) + source
    }

    private func moment(_ date: Date) -> String {
        let text = when.moment(date, now: now)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private func day(_ day: Day?) -> String {
        day.map { when.shortDay($0, now: now) } ?? "Never"
    }
}
