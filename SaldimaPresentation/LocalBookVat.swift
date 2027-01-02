// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The German return for value added tax.
extension LocalBook {
    func vatPlaces() async throws -> GetVatPlaces.Reply {
        let store = try opened().store, marks = try await store.vatMarks()
        return .init(accounts: Self.flat(try await store.accounts()).compactMap { account, path in
            guard let side = Self.side(account.accountType), !account.placeholder || marks[account.guid] != nil else { return nil }
            return .init(id: account.guid, name: account.name, path: path, side: side, number: marks[account.guid])
        })
    }

    func saveVatPlace(_ call: SaveVatPlace) async throws -> SaveVatPlace.Reply {
        let store = try opened().store
        guard Self.flat(try await store.accounts()).contains(where: { $0.0.guid == call.account }) else { throw Self.invalid(say("This account is no longer in your book")) }
        guard call.number.map({ VatLine.of($0) != nil }) ?? true else { throw Self.invalid(say("This line does not fit the account.")) }
        try await saving { try await store.setVatMark(call.number, of: call.account) }
        return .init()
    }

    func runGermanVat(_ call: RunGermanVat) async throws -> RunGermanVat.Reply {
        let store = try opened().store, book = try await store.reportBook(), names = book.names()
        let settling = Set(Self.flat(try await store.accounts()).filter { ["LIABILITY", "EQUITY"].contains($0.0.accountType) }.map(\.0.guid))
        let found = try book.vatReturn(try await store.vatMarks(), settling: settling, from: call.from.rawValue, to: call.to.rawValue, showsUnused: call.showsUnused)
        let rows = try found.rows.map { row in
            RunGermanVat.Row(
                row: row.row, number: row.line?.id, base: try row.base.map(Self.cents), tax: try row.tax.map(Self.cents),
                accounts: try row.parts.map { .init(id: $0.account, name: names[$0.account] ?? "", amount: try Self.cents($0.amount)) })
        }
        return .init(
            currency: try await currency(of: store), rows: found.rows.contains { !$0.parts.isEmpty } || call.showsUnused ? rows : [], cleared: found.cleared, incomplete: found.incomplete, file: found.xml(),
            complete: try !book.lacksPrices(on: call.to.rawValue, .nearest))
    }
}
