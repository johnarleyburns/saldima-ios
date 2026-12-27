// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaClient
import SaldimaCore

/// Which invoices one deposit is for, or which bills one withdrawal paid.
@MainActor
@Observable
public final class SeveralModel {
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let title: String
        public let detail: String
        public let amount: String
        public let isChosen: Bool
    }

    public let kind: BusinessKind
    private let paid: Money
    /// The oldest first, which is also the order in which they are paid.
    private let documents: [ListBusiness.Document]
    private var chosen: Set<Guid>
    private let currency: String
    private let when: WhenText
    private let onDone: @MainActor ([Guid], Bool) -> Void
    /// What is left over stays with the customer or vendor.
    public var keepsRest = false

    init(
        _ paid: Money, _ kind: BusinessKind, _ documents: [ListBusiness.Document], chosen: Set<Guid>, currency: String, when: WhenText,
        onDone: @escaping @MainActor ([Guid], Bool) -> Void
    ) {
        self.paid = paid
        self.kind = kind
        self.documents = documents
        self.chosen = chosen
        self.currency = currency
        self.when = when
        self.onDone = onDone
    }

    public var rows: [Row] {
        documents.map { one in
            Row(
                id: one.id, title: "\(one.number)  \(one.partnerName)", detail: when.fullDay(one.opened),
                amount: AmountText.text(one.open, currency: currency), isChosen: chosen.contains(one.id))
        }
    }

    public func toggle(_ id: Guid) { chosen.formSymmetricDifference([id]) }

    private enum Fit { case left(Money), exact, open(Money), tooMany }

    /// What the chosen ones make of the money.
    private var fit: Fit? {
        let picked = documents.filter { chosen.contains($0.id) }
        guard let sum = BusinessModel.sum(picked.map(\.open)), let over = try? Money.subtract(sum, paid) else { return nil }
        if over.num < 0 { return .left(over.negated()) }
        if over.num == 0 { return .exact }
        guard let last = picked.last, let open = try? Money.parseExact(last.open.rawValue), let rest = try? Money.subtract(open, over) else {
            return nil
        }
        return rest.num > 0 ? .open(over) : .tooMany
    }

    public var status: String {
        switch fit {
        case .left(let money): say("\(text(money)) is not placed yet.")
        case .exact: say("It adds up")
        case .open(let money): say("\(text(money)) of the last one stays open.")
        case .tooMany: say("Take one away. The others use up the money.")
        case nil: ""
        }
    }

    /// "$30.00", when it can be kept for whoever paid. That has to be one of them.
    public var rest: String? {
        guard case .left(let money) = fit, Set(documents.filter { chosen.contains($0.id) }.map(\.partnerId)).count == 1 else { return nil }
        return text(money)
    }

    public var canFinish: Bool {
        switch fit {
        case .exact, .open: true
        case .left: keepsRest && rest != nil
        default: false
        }
    }

    public func finish() {
        guard canFinish else { return }
        onDone(documents.map(\.id).filter(chosen.contains), keepsRest && rest != nil)
    }

    private func text(_ money: Money) -> String {
        (try? money.formatted(fraction: 100)).flatMap(Amount.init).map { AmountText.text($0, currency: currency) } ?? ""
    }
}
