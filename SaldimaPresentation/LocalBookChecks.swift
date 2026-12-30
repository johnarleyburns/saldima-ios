// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Payments, as they stand on checks.
extension LocalBook {
    func checks(_ call: GetChecks) async throws -> GetChecks.Reply {
        let store = try opened().store
        let paths = Dictionary(uniqueKeysWithValues: Self.flat(try await store.accounts()).map { ($0.account.guid, $0.path) }), own = try await currency(of: store)
        let banks = Set(Self.flat(try await store.accounts()).filter { $0.account.accountType == "BANK" }.map(\.account.guid))
        let from = call.account.map { [$0] } ?? banks
        var addresses: [String: [String]] = [:]
        for kind in BusinessKind.allCases {
            for partner in try await business(kind).partners where !partner.card.address.isEmpty { addresses[partner.card.name] = addresses[partner.card.name] ?? partner.card.address }
        }
        var found: [CheckCard] = []
        for one in try await store.transactions() where !one.voided && call.transaction.map({ $0 == one.guid }) != false {
            guard let side = one.splits.first(where: { $0.value.num < 0 && from.contains($0.accountGuid) }), let id = side.guid, let day = Day(String(one.date.prefix(10))) else { continue }
            let (number, notes) = try await store.numberAndNotes(of: one.guid)
            found.append(
                .init(
                    id: one.guid, day: day, payee: one.description, number: number, notes: notes, memo: side.memo, action: try await store.action(of: id, in: one.guid),
                    amount: try Self.cents(side.value.negated()), currency: try await store.currency(of: one.guid) ?? own, address: addresses[one.description] ?? [],
                    sides: try one.splits.filter { $0.guid != id }.map { .init(account: paths[$0.accountGuid] ?? "", memo: $0.memo, amount: try Self.cents($0.value)) }))
            // Nobody prints more than that at once.
            if found.count >= 300 { break }
        }
        return .init(checks: found, choices: try checkChoices())
    }

    func saveChecks(_ call: SaveCheckChoices) async throws -> SaveCheckChoices.Reply {
        guard call.choices.own.count <= 100 else { throw Self.invalid(say("There are too many layouts.")) }
        let id = try opened().id, data = try JSONEncoder().encode(call.choices)
        try await saving { try books.saveChecks(data, of: id) }
        return .init(choices: call.choices)
    }

    /// What a later version wrote may not be readable here. Then it is as at the start.
    private func checkChoices() throws -> CheckChoices {
        try books.checks(of: opened().id).flatMap { try? JSONDecoder().decode(CheckChoices.self, from: $0) } ?? CheckChoices()
    }
}
