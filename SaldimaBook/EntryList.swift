// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// GnuCash's list of transactions as a table, which Saldima writes too: one line for each side, or one for each entry.
extension EntryFile {
    private static func heads(_ table: CsvTable) -> [String: Int] {
        var found: [String: Int] = [:]
        for (place, head) in table.header.enumerated() {
            let name = head.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            if found[name] == nil { found[name] = place }
        }
        return found
    }

    static func isTransactionList(_ table: CsvTable) -> Bool {
        let heads = heads(table)
        return heads["date"] != nil && heads["amountnum"] != nil && (heads["fullaccountname"] != nil || heads["fullcategorypath"] != nil)
    }

    mutating func readList(_ table: CsvTable, _ dayFirst: Bool) throws {
        let heads = Self.heads(table), isLong = heads["fullaccountname"] != nil
        isList = true
        func cell(_ row: [String], _ names: String...) -> String {
            guard let place = names.lazy.compactMap({ heads[$0] }).first, row.indices.contains(place) else { return "" }
            return Csv.plain(row[place].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let days = table.rows.map { cell($0, "date") }.filter { StatementFile.numbers($0) != nil }, found = try StatementFile.dayFirst(days)
        hasUnclearDates = found == nil && !days.isEmpty
        /// Written as "3 + 205/801" where it does not come out even.
        func number(_ text: String) -> Money? { InvoiceFile.number(text) }

        for row in table.rows {
            let dayText = cell(row, "date"), id = cell(row, "transactionid")
            let isMore = isLong && !entries.isEmpty && (id.isEmpty ? dayText.isEmpty : entries.last?.id == id)
            if !isMore {
                let day = StatementFile.date(dayText, dayFirst: found ?? dayFirst), currency = cell(row, "commoditycurrency").split(separator: ":").last.map(String.init)
                var new = Entry(
                    id: id.isEmpty ? nil : id, day: day ?? "", text: cell(row, "description"), number: cell(row, "number"), notes: cell(row, "notes"), currency: currency, sides: [])
                new.isVoided = !cell(row, "voidreason").isEmpty
                new.problem = day == nil ? say("\"\(dayText)\" is not a date.") : nil
                entries.append(new)
            }
            let last = entries.count - 1, name = isLong ? cell(row, "fullaccountname") : cell(row, "accountname")
            guard let amount = number(cell(row, "amountnum")), !name.isEmpty else {
                entries[last].problem = entries[last].problem ?? say("That is not an amount.")
                continue
            }
            see(name)
            let value = number(cell(row, "valuenum")) ?? amount, state = cell(row, "reconcile").lowercased()
            let side = Side(place: name, value: value, count: amount, memo: cell(row, "memo"), state: ["c", "y", "f"].contains(state) ? state : "n")
            entries[last].sides.append(side)
            if !isLong {
                let other = cell(row, "fullcategorypath"), isWhole = !other.isEmpty && !other.hasPrefix("--")
                see(isWhole ? other : "")
                entries[last].sides.append(Side(place: isWhole ? other : "", value: value.negated()))
            }
        }
    }
}
