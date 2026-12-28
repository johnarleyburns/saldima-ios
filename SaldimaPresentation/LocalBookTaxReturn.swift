// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The American tax return.
extension LocalBook {
    func taxReturn() async throws -> GetTaxReturn.Reply {
        let store = try opened().store
        let filer = try await store.taxFiler(), marks = try await store.taxMarks(), foreign = Set(try await store.foreignAccounts().keys)
        var accounts: [GetTaxReturn.Account] = []
        for (account, path) in Self.flat(try await store.accounts()) where ["INCOME", "EXPENSE"].contains(account.accountType) && !foreign.contains(account.guid) {
            let place = marks[account.guid].map { TaxPlace(code: $0.code, copy: $0.copy, isFromParent: $0.isFromParent) }
            // What only holds other accounts has nothing to tell.
            if account.placeholder, place == nil { continue }
            accounts.append(.init(id: account.guid, name: account.name, path: path, isIncome: account.accountType == "INCOME", place: place))
        }
        return .init(filer: filer.name, kind: TaxFilerKind(rawValue: filer.kind), accounts: accounts)
    }

    func saveTaxFiler(_ call: SaveTaxFiler) async throws -> SaveTaxFiler.Reply {
        let store = try opened().store, filer = TaxFiler(name: Self.short(call.filer), kind: call.kind.rawValue)
        try await saving { try await store.setTaxFiler(filer) }
        return .init()
    }

    func saveTaxPlace(_ call: SaveTaxPlace) async throws -> SaveTaxPlace.Reply {
        let store = try opened().store
        guard let account = Self.flat(try await store.accounts()).first(where: { $0.0.guid == call.account })?.0 else {
            throw Self.invalid(say("This account is no longer in your book"))
        }
        var mark: TaxMark?
        if let place = call.place {
            let line = Int(place.code).flatMap(TaxLine.of)
            let fits = account.accountType == "INCOME" ? line?.takesIncome == true : account.accountType == "EXPENSE" && line?.takesExpenses == true
            guard fits || Int(place.code) == TaxLine.reportOnly, (1...255).contains(place.copy) else { throw Self.invalid(say("This line does not fit the account.")) }
            mark = TaxMark(code: place.code, copy: line?.hasCopies == true ? place.copy : 1, isFromParent: line?.takesPayer == true && place.isFromParent)
        }
        try await saving { [mark] in
            try await store.setTaxMark(mark, of: call.account)
            // The program shows nothing until it knows who files.
            if mark != nil, try await store.taxFiler().kind.isEmpty {
                var filer = try await store.taxFiler()
                filer.kind = TaxFiler.person
                try await store.setTaxFiler(filer)
            }
        }
        return .init()
    }

    func runTaxReturn(_ call: RunTaxReturn) async throws -> RunTaxReturn.Reply {
        let store = try opened().store, book = try await store.reportBook()
        let filer = try await store.taxFiler(), marks = try await store.taxMarks(), names = book.names()
        var options = TaxScheduleOptions()
        (options.accounts, options.movesEstimates, options.showsUnused) = (call.choices.accounts, call.choices.movesEstimates, call.choices.showsUnused)
        let found = try book.taxSchedule(
            marks, for: filer, from: call.from.rawValue, to: call.to.rawValue, options, details: try await store.transactionDetails(in: Set(marks.keys)))
        let lines = try found.lines.map { line in
            RunTaxReturn.Line(
                code: line.code, copy: line.copy,
                payers: try line.payers.map { payer in
                    .init(
                        name: payer.name,
                        accounts: try payer.sheets.map { sheet in
                            .init(id: sheet.account, name: names[sheet.account] ?? "", entries: try sheet.rows.map { try Self.entry($0, names) }, total: try Self.cents(sheet.total))
                        }, total: try Self.cents(payer.total))
                }, total: try Self.cents(line.total), isKnown: line.known != nil)
        }
        return .init(
            currency: try await currency(of: store), filer: filer.name, lines: lines, unplaced: found.troubles.compactMap { names[$0.account] },
            txf: filer.isBusiness ? nil : try found.txf(program: "Saldima", on: when.dayOf(clock.now()).rawValue), untold: found.untold.map(\.code),
            complete: !book.leavesSomeOut(until: call.to.rawValue))
    }

    private static func entry(_ row: TaxSchedule.Row, _ names: [Guid: String]) throws -> RunTaxReturn.Entry {
        guard let day = Day(row.day) else { throw ClientError.badReply }
        return .init(
            transaction: row.transaction, day: day, number: row.number, description: row.description, notes: row.notes, memo: row.memo,
            others: row.others.compactMap { names[$0] }, amount: try cents(row.amount))
    }
}
