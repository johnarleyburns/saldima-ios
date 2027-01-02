// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The German advance return for value added tax.
extension LocalBook {
    func germanVat(_ call: RunGermanVat) async throws -> RunGermanVat.Reply {
        let store = try opened().store, found = try await store.germanVat(from: call.from.rawValue, to: call.to.rawValue), names = try await store.reportBook().names()
        let isMarked = try await store.taxMarks().values.contains { VatField.of($0.code) != nil }
        return .init(
            currency: try await currency(of: store),
            rows: try found.rows.map { row in
                let isTax = row.field.kind == .tax || row.field.kind == .input || row.field.number == "37"
                return .init(
                    number: row.field.number + (row.field.taxNumber.map { "/" + $0 } ?? ""), section: row.field.section, name: row.field.name, base: isTax ? nil : try Self.cents(row.amount),
                    tax: try (isTax ? row.amount : row.tax).map(Self.cents), isWorkedOut: row.isWorkedOut, accounts: try row.accounts.map { .init(id: $0.account, name: names[$0.account] ?? "", amount: try Self.cents($0.amount)) })
            }, tax: try Self.cents(found.tax), input: try Self.cents(found.input), due: try Self.cents(found.due), xml: try found.xml(), hasPlaces: isMarked)
    }

    func vatPlaces() async throws -> GetVatPlaces.Reply {
        let store = try opened().store, marks = try await store.taxMarks()
        return .init(accounts: Self.flat(try await store.accounts()).compactMap { account, path in
            guard ["INCOME", "EXPENSE", "ASSET", "LIABILITY"].contains(account.accountType), !account.placeholder else { return nil }
            return .init(
                id: account.guid, name: account.name, path: path, type: account.accountType, number: marks[account.guid].flatMap { VatField.of($0.code)?.number },
                guess: VatField.guess(account.name, account.accountType)?.number)
        })
    }

    func saveVatPlaces(_ call: SaveVatPlaces) async throws -> SaveVatPlaces.Reply {
        let store = try opened().store, old = try await store.taxMarks()
        let types = Dictionary(Self.flat(try await store.accounts()).map { ($0.0.guid, $0.0.accountType) }) { one, _ in one }
        var marks: [Guid: TaxMark?] = [:]
        for (id, number) in call.numbers {
            guard let type = types[id] else { throw Self.invalid(say("This account is no longer in your book")) }
            if number.isEmpty {
                // What is on another country's return stays there.
                if let mark = old[id], VatField.of(mark.code) != nil { marks[id] = .some(nil) }
            } else {
                guard let field = VatField.of("K" + number), field.takes(type) else { throw Self.invalid(say("This line does not fit the account.")) }
                marks[id] = TaxMark(code: field.code)
            }
        }
        try await saving { [marks] in try await store.setTaxMarks(marks) }
        return .init()
    }
}
