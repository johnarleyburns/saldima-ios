// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Lists that go out and come in as tables.
extension LocalBook {
    func exportList(_ call: ExportList) async throws -> ExportList.Reply {
        let list: ExportedList = switch call.list {
        case .accounts: .accounts
        case .entries: .entries
        case .shortEntries: .shortEntries
        }
        let made = try await opened().store.csv(list, from: call.from?.rawValue, to: call.to?.rawValue)
        return .init(csv: made.text, count: made.count)
    }

    func exportDatabase() async throws -> ExportDatabase.Reply { .init(file: try await opened().store.sqlite(ids: ids)) }

    func exportAccounts() async throws -> ExportAccounts.Reply { .init(file: try await opened().store.accountsOnly(ids: ids)) }

    func takeList(_ call: TakeList) async throws -> TakeList.Reply {
        let store = try opened().store, ids = ids
        let list: ImportedList = switch call.list {
        case .accounts: .accounts
        case .entries: .entries
        case .prices: .prices
        case .customers: .customers
        case .vendors: .vendors
        }
        var choices = ListChoices(dayFirst: call.dayFirst, unit: call.unit.map { .init(space: $0.space, id: $0.code) }, replacesPrices: call.replacesPrices)
        (choices.fileName, choices.accounts) = (call.fileName, call.accounts)
        let chosen = choices
        var wrong: ImportFormatError?
        let outcome: ListOutcome? = try await saving {
            do { return try await store.take(list, call.file, chosen, isTrial: call.isTrial, ids: ids) } catch let error as ImportFormatError {
                wrong = error
                return nil
            }
        }
        guard let outcome else { throw Self.invalid(wrong?.message ?? say("This file could not be read.")) }
        let units = outcome.asksForUnit ? try await priceable(store) : []
        var reply = TakeList.Reply(rows: outcome.rows.map { row in
            let fate: TakeList.Reply.Row.Fate = switch row.fate {
            case .new: .new
            case .changed: .changed
            case .same: .same
            case .unusable: .unusable
            }
            return .init(title: row.title, note: row.note, fate: fate)
        }, asksForDates: outcome.asksForDates, units: units)
        reply.places = outcome.places.map { .init(name: $0.name, account: $0.account, newPath: $0.newPath) }
        return reply
    }

    /// Everything but the book's own money.
    private func priceable(_ store: BookStore) async throws -> [UnitCard] {
        let used = try await store.unitsInUse().dropFirst().filter { $0.ref.space == "CURRENCY" }.map { UnitCard(space: $0.ref.space, code: $0.ref.id) }
        return try await store.securities().map { UnitCard(space: $0.security.ref.space, code: $0.security.ref.id, name: $0.security.name) } + used
    }
}
