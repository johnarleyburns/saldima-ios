// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Which account is on which field of the German advance return. Nothing counts before it is saved.
@MainActor
@Observable
public final class VatPlacesModel {
    public struct Group: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let accounts: [GetVatPlaces.Account]
    }

    public private(set) var accounts: [GetVatPlaces.Account] = []
    public private(set) var trouble: LoadTrouble?
    public private(set) var problem: String?
    public private(set) var isWorking = false
    private var chosen: [Guid: String] = [:]
    private let tools: any ToolCaller
    private let changed: @MainActor () async -> Void

    public init(tools: any ToolCaller, changed: @escaping @MainActor () async -> Void) { (self.tools, self.changed) = (tools, changed) }

    public func load() async {
        do { (accounts, trouble) = (try await tools.call(GetVatPlaces()).accounts, nil) } catch { if let found = LoadTrouble(error) { trouble = found } }
    }

    public var groups: [Group] {
        [("INCOME", say("Income")), ("EXPENSE", say("Expenses")), ("ASSET", say("Assets")), ("LIABILITY", say("Liabilities"))].compactMap { type, title in
            let some = accounts.filter { $0.type == type }
            return some.isEmpty ? nil : Group(id: type, title: title, accounts: some)
        }
    }

    public func number(of account: GetVatPlaces.Account) -> String { chosen[account.id] ?? account.number ?? "" }
    public func choose(_ number: String, for account: GetVatPlaces.Account) { chosen[account.id] = number == (account.number ?? "") ? nil : number }

    public func fields(for account: GetVatPlaces.Account) -> [VatField] { (VatField.all + VatField.taxes).filter { $0.takes(account.type) } }
    public static func title(of field: VatField) -> String { "\(field.number)  \(field.name)" }

    /// Some accounts have a name that says it.
    public var canSuggest: Bool { accounts.contains { $0.guess != nil && number(of: $0).isEmpty } }
    public func suggest() { for account in accounts where number(of: account).isEmpty { if let guess = account.guess { chosen[account.id] = guess } } }

    public var hasChanges: Bool { !chosen.isEmpty }

    public func save() async -> Bool {
        guard !isWorking, hasChanges else { return !hasChanges }
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        do {
            _ = try await tools.call(SaveVatPlaces(chosen))
            chosen = [:]
            await load()
            await changed()
            return true
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return false
        }
    }
}

extension ReportModel {
    /// The words of the form are German in every language.
    static let vatColumns = ["Bemessungsgrundlage", "Steuer"]

    var vatCaveat: String? {
        guard let owed else { return nil }
        return owed.rows.contains(where: \.isWorkedOut) ? "Die Steuer auf Bezüge ist mit 19 % gerechnet. Ist sie nicht ganz abziehbar, Kennzahl 61 oder 67 berichtigen." : nil
    }

    func vatRows(_ reply: RunGermanVat.Reply) -> [Row] {
        func text(_ amount: Amount?) -> String { amount.map { AmountText.text($0, currency: reply.currency) } ?? "" }
        var rows: [Row] = [], section = ""
        func add(_ title: String, _ amounts: [String], depth: Int = 0, account: Guid? = nil, heading: Bool = false, total: Bool = false) {
            rows.append(Row(id: rows.count, title: title, depth: depth, amounts: amounts, account: account, isHeading: heading, isTotal: total))
        }
        for row in reply.rows {
            if row.section != section {
                section = row.section
                add(section, ["", ""], heading: true)
            }
            add("\(row.number)  \(row.name)", [text(row.base), text(row.tax)], account: row.accounts.count == 1 ? row.accounts[0].id : nil)
            guard row.accounts.count > 1 else { continue }
            for account in row.accounts { add(account.name, row.base == nil ? ["", text(account.amount)] : [text(account.amount), ""], depth: 1, account: account.id) }
        }
        guard !reply.rows.isEmpty else { return [] }
        add("Umsatzsteuer", ["", text(reply.tax)], total: true)
        add("Vorsteuer und Abzüge", ["", text(reply.input)], total: true)
        add("83  Verbleibende Vorauszahlung oder Überschuss", ["", text(reply.due)], total: true)
        return rows
    }

    func vatCsv(_ reply: RunGermanVat.Reply) -> String {
        var lines = [(["Kennzahl", "Name", say("Account")] + Self.vatColumns).map(Self.field)]
        for row in reply.rows {
            lines.append([row.number, row.name, ""].map(Self.field) + [row.base?.rawValue ?? "", row.tax?.rawValue ?? ""])
            for account in row.accounts { lines.append([row.number, row.name, account.name].map(Self.field) + (row.base == nil ? ["", account.amount.rawValue] : [account.amount.rawValue, ""])) }
        }
        lines.append(["83", "Verbleibende Vorauszahlung oder Überschuss", ""].map(Self.field) + ["", reply.due.rawValue])
        return lines.map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
}
