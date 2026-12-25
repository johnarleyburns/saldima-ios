// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient

/// Asks once for each book whether to link a bank. After that a card on the front
/// page keeps the place, for whoever went off to sign up, until "Not now".
@MainActor
@Observable
public final class BankOfferModel {
    public enum Place: Equatable, Sendable {
        case sheet, card
    }

    private enum Answer: String, Codable {
        case seen, notNow
    }

    private var answers: [String: Answer]
    private let books: PhoneBooks

    init(books: PhoneBooks) {
        self.books = books
        answers = books.bankOffers.flatMap { try? JSONDecoder().decode([String: Answer].self, from: $0) } ?? [:]
    }

    /// Nil when there is nothing to ask, and while the book is not known.
    public func place(in overview: Overview?) -> Place? {
        guard let overview, overview.bank.links == 99 else { return nil }
        return switch answers[overview.book.id] {
        case nil: .sheet
        case .seen: .card
        case .notNow: nil
        }
    }

    /// It is on the screen now.
    public func seen(in book: String) {
        if answers[book] == nil { answer(.seen, for: book) }
    }

    /// Linking stays under Settings.
    public func notNow(in book: String) { answer(.notNow, for: book) }

    private func answer(_ answer: Answer, for book: String) {
        let here = Set(books.all.map(\.id))
        answers[book] = answer
        answers = answers.filter { here.contains($0.key) }
        try? books.saveBankOffers(JSONEncoder().encode(answers))
    }
}
