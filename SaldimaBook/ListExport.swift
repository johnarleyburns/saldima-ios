// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Tables with the columns that desktop GnuCash 5.16 writes, so that it and other programs can read them.
/// Days are always 2027-01-31 and amounts 1234.50: a file goes to other places than the phone.
enum Csv {
    /// A spreadsheet takes what begins like a formula for one, so that gets a mark in front, as in the reports.
    static func field(_ text: String) -> String {
        let isFormula = text.first.map { "=+-@\t\r".contains($0) } ?? false, safe = isFormula ? "'" + text : text
        return isFormula || safe.contains { ",;\"\n\r".contains($0) } ? "\"" + safe.replacing("\"", with: "\"\"") + "\"" : safe
    }

    /// Without the mark.
    static func plain(_ field: String) -> String {
        let text = field.drop { $0.isWhitespace }
        return text.first == "'" && text.dropFirst().first.map { "=+-@\t\r".contains($0) } == true ? String(text.dropFirst()) : field
    }

    /// With as many decimals as it needs, but no less than its money has.
    static func number(_ money: Money, coins: Int64 = 1) -> String {
        var places: Int64 = 1
        while places < 1_000_000_000, places < coins || places % money.normalized().denom != 0 { places *= 10 }
        return (try? money.formatted(fraction: places)) ?? "0"
    }
}

public enum ExportedList: String, Codable, CaseIterable, Sendable {
    case accounts, entries
    /// One line for each entry.
    case shortEntries
}

extension BookStore {
    /// A GnuCash file with the accounts, shares and currencies, and nothing else.
    public func accountsOnly(ids: any IDGenerator) throws -> Data {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.accountsOnly(id: ids.guid())
    }

    /// Nil for `accounts` is all of them. An entry comes once, with the first account that it touches.
    public func csv(_ list: ExportedList, accounts chosen: Set<Guid>? = nil, from: String? = nil, to: String? = nil) throws -> (text: String, count: Int) {
        guard let document else { throw BookStoreError.cannotOpen }
        let own = document.currency()?.code ?? "USD", foreign = document.foreignAccounts()
        var paths: [Guid: String] = [:], order: [Account] = []
        func walk(_ accounts: [Account], _ above: String) {
            for account in Account.sorted(accounts) {
                let path = above.isEmpty ? account.name : above + ":" + account.name
                paths[account.guid] = path
                order.append(account)
                walk(account.children, path)
            }
        }
        walk(try accounts(), "")
        guard list != .accounts else {
            let units = document.units(), colors = document.accountColors(), taxed = document.taxedAccounts()
            func yes(_ isTrue: Bool) -> String { isTrue ? "T" : "F" }
            let lines = order.map { account in
                let unit = units[account.guid]?.today ?? CommodityRef(space: "CURRENCY", id: own)
                return [account.accountType, paths[account.guid] ?? "", account.name, account.code, account.description, colors[account.guid]?.text ?? "",
                    document.notes(ofAccount: account.guid), unit.id, unit.space, yes(account.hidden), yes(taxed.contains(account.guid)), yes(account.placeholder)]
                    .map(Csv.field)
            }
            let head = ["Type", "Full Account Name", "Account Name", "Account Code", "Description", "Account Color", "Notes", "Symbol", "Namespace", "Hidden", "Tax Info", "Placeholder"]
            return (([head] + lines).map { $0.joined(separator: ",") + "\n" }.joined(), lines.count)
        }

        let places = Dictionary(uniqueKeysWithValues: order.map(\.guid).sorted { (paths[$0] ?? "").lowercased() < (paths[$1] ?? "").lowercased() }.enumerated().map { ($0.element, $0.offset) })
        let wanted = try transactions().filter { entry in
            let day = entry.date.prefix(10)
            return from.map { day >= $0 } ?? true && to.map { day <= $0 } ?? true
        }
        let entries = wanted.compactMap { entry -> (place: Int, entry: StoredTransaction)? in
            entry.splits.compactMap { side in chosen?.contains(side.accountGuid) ?? true ? places[side.accountGuid] : nil }.min().map { ($0, entry) }
        }.enumerated().sorted { ($0.element.place, $0.element.entry.date.prefix(10), $0.offset) < ($1.element.place, $1.element.entry.date.prefix(10), $1.offset) }.map(\.element)

        var text = (list == .entries
            ? "Date,Transaction ID,Number,Description,Notes,Commodity/Currency,Void Reason,Action,Memo,Full Account Name,Account Name,Amount With Sym,Amount Num.,Value With Sym,Value Num.,Reconcile,Reconcile Date,Rate/Price"
            : "Date,Account Name,Number,Description,Full Category Path,Reconcile,Amount With Sym,Amount Num.,Value With Sym,Value Num.,Rate/Price") + "\n"
        for (place, entry) in entries {
            let more = document.extras(of: entry.guid), currency = more.currency ?? own, day = String(entry.date.prefix(10))
            // The account's own side first, as GnuCash does it, and of the others the debits before the credits, as it does since 5.17.
            let mine = entry.splits.filter { places[$0.accountGuid] == place }, rest = entry.splits.filter { places[$0.accountGuid] != place }
            let others = rest.filter { $0.value.num >= 0 } + rest.filter { $0.value.num < 0 }
            for side in list == .entries ? mine + others : mine {
                let unit = foreign[side.accountGuid], code = unit?.code ?? own, amount = side.quantity ?? side.value
                let shown = Csv.number(amount, coins: unit?.isCurrency == false ? 1 : Money.coins(of: code)), value = Csv.number(side.value, coins: Money.coins(of: currency))
                let name = paths[side.accountGuid] ?? ""
                let money = [shown + " " + code, shown, value + " " + currency, value].map { $0.contains(",") ? Csv.field($0) : $0 }
                var line: [String]
                if list == .entries {
                    let action: String = side.guid.flatMap { more.actions[$0] } ?? "", short = name.split(separator: ":").last.map(String.init) ?? ""
                    line = [day, entry.guid.rawValue, more.number, entry.description, more.notes, "CURRENCY::" + currency, entry.voidReason ?? "", action, side.memo, name, short]
                } else {
                    line = [day, name, more.number, entry.description, Self.other(entry, side, paths), side.reconcileState]
                }
                line = line.map { $0 == Self.several ? $0 : Csv.field($0) } + money
                if list == .entries { line += [side.reconcileState, side.reconcileState == "y" ? String(side.reconcileDate?.prefix(10) ?? "") : ""] }
                line.append(Self.rate(side.value, amount))
                text += line.joined(separator: ",") + "\n"
            }
        }
        return (text, entries.count)
    }

    private static let several = "-- Split Transaction --"

    private static func other(_ entry: StoredTransaction, _ side: StoredSplit, _ paths: [Guid: String]) -> String {
        guard entry.splits.count == 2, let other = entry.splits.first(where: { $0.guid != side.guid }) else { return entry.splits.count < 2 ? "" : several }
        return paths[other.accountGuid] ?? ""
    }

    /// What one cost, to a millionth. GnuCash writes "3 + 205/801" where it does not come out even.
    private static func rate(_ value: Money, _ amount: Money) -> String {
        guard amount.num != 0, value.num != 0 else { return "1.00" }
        let top = Int128(value.num) * Int128(amount.denom) * 1_000_000, bottom = Int128(value.denom) * Int128(amount.num)
        let size = top.magnitude, by = bottom.magnitude, whole = size / by + (size % by * 2 >= by ? 1 : 0)
        guard let num = Int64(exactly: whole), let rate = try? Money(num: num, denom: 1_000_000) else { return "" }
        return Csv.number(rate, coins: 100)
    }
}
