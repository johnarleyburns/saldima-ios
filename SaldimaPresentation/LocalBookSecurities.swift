// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The list of shares and funds.
extension LocalBook {
    func listSecurities() async throws -> ListSecurities.Reply {
        .init(try await opened().store.securities().map {
            .init(card: .init(market: $0.security.ref.space, code: $0.security.ref.id, name: $0.security.name), isin: $0.security.isin, parts: $0.security.parts, symbol: $0.security.symbol, accounts: $0.accounts, prices: $0.prices)
        })
    }

    func saveSecurity(_ call: SaveSecurity) async throws -> SaveSecurity.Reply {
        func tidy(_ text: String) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }
        let store = try opened().store, card = call.security.card, market = tidy(card.market), code = tidy(card.code)
        let new = ListedSecurity(ref: .init(space: market.isEmpty ? "OTHER" : market, id: code), name: tidy(card.name), isin: tidy(call.security.isin), parts: call.security.parts, symbol: tidy(call.security.symbol))
        try await naming { try await store.saveSecurity(call.old.map { .init(space: $0.market, id: $0.code) }, as: new) }
        return .init()
    }

    func removeSecurity(_ call: RemoveSecurity) async throws -> RemoveSecurity.Reply {
        let store = try opened().store
        try await naming { try await store.removeSecurity(.init(space: call.card.market, id: call.card.code)) }
        return .init()
    }

    private func naming(_ work: @Sendable () async throws -> Void) async throws {
        var wrong: SecurityError?
        try await saving {
            do { try await work() } catch let error as SecurityError { wrong = error }
        }
        guard let wrong else { return }
        let words = switch wrong {
        case .unknown: say("These shares are no longer in your book.")
        case .incomplete: say("Enter a name and a symbol.")
        case .reservedMarket: say("Enter another market.")
        case .taken: say("There are other shares with this symbol and market.")
        case .inUse: say("An account is kept in these shares, so they stay.")
        }
        throw Self.invalid(words)
    }
}
