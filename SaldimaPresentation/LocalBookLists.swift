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
        case .prices: .prices
        case .customers: .customers
        case .vendors: .vendors
        }
        let choices = ListChoices(dayFirst: call.dayFirst, unit: call.unit.map { .init(space: $0.space, id: $0.code) }, replacesPrices: call.replacesPrices)
        var wrong: ImportFormatError?
        let outcome: ListOutcome? = try await saving {
            do { return try await store.take(list, call.file, choices, isTrial: call.isTrial, ids: ids) } catch let error as ImportFormatError {
                wrong = error
                return nil
            }
        }
        guard let outcome else { throw Self.invalid(wrong?.message ?? say("This file could not be read.")) }
        let units = outcome.asksForUnit ? try await priceable(store) : []
        return .init(rows: outcome.rows.map { row in
            let fate: TakeList.Reply.Row.Fate = switch row.fate {
            case .new: .new
            case .changed: .changed
            case .same: .same
            case .unusable: .unusable
            }
            return .init(title: row.title, note: row.note, fate: fate)
        }, asksForDates: outcome.asksForDates, units: units)
    }

    func takeLedger(_ call: TakeLedger) async throws -> TakeLedger.Reply {
        let store = try opened().store, ids = ids, own = try await currency(of: store)
        let file: LedgerFile
        do {
            guard let found = try LedgerFile(call.file, named: call.fileName, dayFirst: call.dayFirst, coins: Money.parts(of: own)) else { throw ImportFormatError(say("This file could not be read.")) }
            file = found
        } catch let error as ImportFormatError { throw Self.invalid(error.message) }
        var chosen: [Int: LedgerTarget] = [:]
        for (index, place) in file.places.enumerated() {
            if let target = call.targets[place.path] { chosen[index] = target.accountId.map(LedgerTarget.existing) ?? .new }
        }
        let days = file.entries.map(\.date).sorted()
        if !call.isTrial, let first = days.first { try await checkIsOpen(first, in: store) }
        var wrong: ImportFormatError?
        let outcome: LedgerOutcome? = try await saving {
            do { return try await store.take(file, chosen: chosen, isTrial: call.isTrial, isUnplaced: { Self.isUnplaced($0) }, ids: ids) } catch let error as ImportFormatError {
                wrong = error
                return nil
            }
        }
        guard let outcome else { throw Self.invalid(wrong?.message ?? say("This file could not be read.")) }
        return .init(
            places: zip(file.places, outcome.targets).map { place, target in
                let kind: TakeLedger.Place.Kind = place.path.isEmpty ? .unplaced : place.type?.isShares == true ? .shares : place.isCategory || place.type == .equity ? .category : .account
                let found: TakeLedger.Target? = switch target {
                case .existing(let id): .init(accountId: id)
                case .new: .init(accountId: nil)
                case .unknown: nil
                }
                return .init(id: place.path, kind: kind, target: found)
            }, new: outcome.new, known: outcome.known, warnings: file.warnings + outcome.warnings, asksForDates: file.hasUnclearDates, from: days.first.flatMap(Day.init), to: days.last.flatMap(Day.init))
    }

    /// Everything but the book's own money.
    private func priceable(_ store: BookStore) async throws -> [UnitCard] {
        let used = try await store.unitsInUse().dropFirst().filter { $0.ref.space == "CURRENCY" }.map { UnitCard(space: $0.ref.space, code: $0.ref.id) }
        return try await store.securities().map { UnitCard(space: $0.security.ref.space, code: $0.security.ref.id, name: $0.security.name) } + used
    }
}
