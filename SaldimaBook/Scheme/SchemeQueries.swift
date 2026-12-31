// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// A question about splits, put together piece by piece.
final class SchemeQuery: SchemeThing {
    var fits: ((SchemeSplit) -> Bool)?
    /// By what, the first counts most, and whether the small ones come first.
    var order: [[String]] = []
    var rises = [true, true, true]
    var most = -1
    override var name: String { "Query" }

    func add(_ other: @escaping (SchemeSplit) -> Bool, isOr: Bool) {
        guard let now = fits else { return fits = other }
        fits = isOr ? { now($0) || other($0) } : { now($0) && other($0) }
    }

    var copy: SchemeQuery {
        let new = SchemeQuery()
        (new.fits, new.order, new.rises, new.most) = (fits, order, rises, most)
        return new
    }

    func run(_ desk: SchemeDesk) -> [SchemeSplit] {
        var found = desk.splits
        if let fits { found = found.filter(fits) }
        let keys = zip(order, rises).filter { !$0.0.isEmpty && $0.0 != ["QofQueryDefaultSort"] }
        // The usual order is that of the register, and going down goes down in it too.
        if let first = zip(order, rises).first(where: { _ in true }), first.0 == ["QofQueryDefaultSort"] || first.0.isEmpty, !first.1 {
            found.reverse()
        } else if order.isEmpty, !rises[0] {
            found.reverse()
        } else if !keys.isEmpty {
            found = found.enumerated().sorted { one, other in
                for (key, rises) in keys {
                    let result = Self.compare(one.element, other.element, key)
                    if result != .orderedSame { return (result == .orderedAscending) == rises }
                }
                return one.offset < other.offset
            }.map(\.element)
        }
        return most >= 0 && found.count > most ? Array(found.suffix(most)) : found
    }

    private static func compare(_ one: SchemeSplit, _ other: SchemeSplit, _ key: [String]) -> ComparisonResult {
        func number(_ value: (SchemeSplit) -> Int) -> ComparisonResult { value(one) == value(other) ? .orderedSame : value(one) < value(other) ? .orderedAscending : .orderedDescending }
        func text(_ value: (SchemeSplit) -> String) -> ComparisonResult { value(one).compare(value(other), options: .caseInsensitive) }
        return switch key {
        case ["trans", "date-posted"]: number(\.entry.posted)
        case ["trans", "date-entered"]: number(\.entry.entered)
        case ["trans", "num"]: ReportBook.compare(number: one.entry.row.number, other.entry.row.number)
        case ["trans", "desc"]: text(\.entry.row.description)
        case ["trans", "notes"]: text(\.entry.row.notes)
        case ["value"]: ReportBook.compare(one.row.value, other.row.value)
        case ["amount"]: ReportBook.compare(one.amount, other.amount)
        case ["memo"]: text(\.row.memo)
        case ["action"]: text(\.action)
        case ["account", "code"]: text(\.account.row.code)
        case ["account", "name"]: text(\.account.row.name)
        case ["account"], ["acct-fullname"]: text(\.account.fullName)
        case ["corr-acct-fullname"]: text { $0.other?.account.fullName ?? "" }
        case ["corr-acct-code"]: text { $0.other?.account.row.code ?? "" }
        case ["date-reconciled"]: number(\.reconciledOn)
        default: .orderedSame
        }
    }
}

extension SchemeLibrary {
    func queries() {
        let desk = desk
        let numbers = [
            "QOF-QUERY-AND": 1, "QOF-QUERY-OR": 2, "QOF-GUID-MATCH-ANY": 1, "QOF-GUID-MATCH-NONE": 2, "QOF-GUID-MATCH-NULL": 3, "QOF-GUID-MATCH-ALL": 4, "QOF-GUID-MATCH-LIST-ANY": 5,
            "QOF-COMPARE-LT": 1, "QOF-COMPARE-LTE": 2, "QOF-COMPARE-EQUAL": 3, "QOF-COMPARE-GT": 4, "QOF-COMPARE-GTE": 5, "QOF-COMPARE-NEQ": 6, "QOF-COMPARE-CONTAINS": 7,
            "QOF-COMPARE-NCONTAINS": 8, "QOF-NUMERIC-MATCH-DEBIT": 1, "QOF-NUMERIC-MATCH-CREDIT": 2, "QOF-NUMERIC-MATCH-ANY": 3, "QUERY-TXN-MATCH-ALL": 1, "QUERY-TXN-MATCH-ANY": 2,
            "CLEARED-NO": 1, "CLEARED-CLEARED": 2, "CLEARED-RECONCILED": 4, "CLEARED-FROZEN": 8, "CLEARED-VOIDED": 16, "CLEARED-ALL": 31,
        ]
        for (name, value) in numbers { machine.define(name, .int(value)) }
        let words = [
            "QUERY-DEFAULT-SORT": "QofQueryDefaultSort", "SPLIT-TRANS": "trans", "SPLIT-ACCOUNT": "account", "SPLIT-VALUE": "value", "SPLIT-MEMO": "memo", "SPLIT-ACTION": "action",
            "SPLIT-ACCT-FULLNAME": "acct-fullname", "SPLIT-CORR-ACCT-NAME": "corr-acct-fullname", "SPLIT-CORR-ACCT-CODE": "corr-acct-code", "SPLIT-DATE-RECONCILED": "date-reconciled",
            "SPLIT-LOT": "lot", "TRANS-DATE-POSTED": "date-posted", "TRANS-NUM": "num", "TRANS-DESCRIPTION": "desc", "ACCOUNT-CODE-": "code", "QOF-PARAM-GUID": "guid",
        ]
        for (name, value) in words { machine.define(name, .text(value)) }

        func query(_ value: SchemeValue, _ name: String) throws -> SchemeQuery { try Self.thing(value, SchemeQuery.self, name) }
        machine.define("qof-query-create-for-splits", 0, 0) { _, _ in .thing(SchemeQuery()) }
        machine.define("qof-query-copy", 1, 1) { values, _ in .thing(try query(values[0], "qof-query-copy").copy) }
        for name in ["qof-query-destroy", "qof-query-clear"] {
            machine.define(name, 1, 1) { values, _ in
                try query(values[0], name).fits = nil
                return .unspecified
            }
        }
        machine.define("qof-query-set-book", 2, 2) { _, _ in .unspecified }
        machine.define("qof-query-set-max-results", 2, 2) { values, _ in
            try query(values[0], "qof-query-set-max-results").most = try SchemeBuiltins.int(values[1], "qof-query-set-max-results")
            return .unspecified
        }
        machine.define("qof-query-set-sort-order", 4, 4) { values, _ in
            try query(values[0], "qof-query-set-sort-order").order = values.dropFirst().map { ($0.array ?? []).map(\.displayed) }
            return .unspecified
        }
        machine.define("qof-query-set-sort-increasing", 4, 4) { values, _ in
            try query(values[0], "qof-query-set-sort-increasing").rises = values.dropFirst().map(\.isTrue)
            return .unspecified
        }
        for name in ["qof-query-run", "qof-query-last-run"] { machine.define(name, 1, 1) { values, _ in .list(try query(values[0], name).run(desk).map(SchemeValue.thing)) } }
        machine.define("xaccQueryGetSplitsUniqueTrans", 1, 1) { values, _ in
            var seen: Set<Guid> = []
            return .list(try query(values[0], "xaccQueryGetSplitsUniqueTrans").run(desk).filter { seen.insert($0.entry.row.guid).inserted }.map(SchemeValue.thing))
        }
        machine.define("xaccQueryGetTransactions", 2, 2) { values, _ in
            var seen: Set<Guid> = []
            return .list(try query(values[0], "xaccQueryGetTransactions").run(desk).map(\.entry).filter { seen.insert($0.row.guid).inserted }.map(SchemeValue.thing))
        }
        machine.define("qof-query-merge-in-place", 3, 3) { values, _ in
            let other = try query(values[1], "qof-query-merge-in-place")
            if let fits = other.fits { try query(values[0], "qof-query-merge-in-place").add(fits, isOr: SchemeBuiltins.int(values[2], "qof-query-merge-in-place") == 2) }
            return .unspecified
        }

        /// The last thing said is always how it joins what is there.
        func piece(_ name: String, _ count: Int, _ make: @escaping ([SchemeValue]) throws -> (SchemeSplit) -> Bool) {
            machine.define(name, count, count) { values, _ in
                try query(values[0], name).add(make(values), isOr: SchemeBuiltins.int(values[count - 1], name) == 2)
                return .unspecified
            }
        }
        func accounts(_ list: [SchemeValue], _ how: Int, _ name: String) throws -> (SchemeSplit) -> Bool {
            let wanted = Set(try list.map { try Self.thing($0, SchemeAccount.self, name).row.guid })
            switch how {
            case 2: return { !wanted.contains($0.account.row.guid) }
            // An entry that touches all of them.
            case 4: return { split in wanted.isSubset(of: split.entry.splits.map(\.account.row.guid)) }
            default: return { wanted.contains($0.account.row.guid) }
            }
        }
        piece("xaccQueryAddSingleAccountMatch", 3) { try accounts([$0[1]], 1, "xaccQueryAddSingleAccountMatch") }
        piece("xaccQueryAddAccountMatch", 4) {
            try accounts(SchemeBuiltins.array($0[1], "xaccQueryAddAccountMatch"), SchemeBuiltins.int($0[2], "xaccQueryAddAccountMatch"), "xaccQueryAddAccountMatch")
        }
        piece("xaccQueryAddDateMatchTT", 6) { values in
            let from = values[1].isTrue ? try SchemeBuiltins.int(values[2], "xaccQueryAddDateMatchTT") : Int.min
            let to = values[3].isTrue ? try SchemeBuiltins.int(values[4], "xaccQueryAddDateMatchTT") : Int.max
            return { $0.entry.posted >= from && $0.entry.posted <= to }
        }
        piece("xaccQueryAddClearedMatch", 3) { values in
            let bits = try SchemeBuiltins.int(values[1], "xaccQueryAddClearedMatch"), wanted = ["n": 1, "c": 2, "y": 4, "f": 8, "v": 16]
            return { (wanted[$0.state] ?? 1) & bits != 0 }
        }
        piece("xaccQueryAddClosingTransMatch", 3) { values in
            let wants = values[1].isTrue
            return { $0.entry.row.isClosing == wants }
        }
        let texts: [(String, (SchemeSplit) -> String)] = [
            ("Description", \.entry.row.description), ("Notes", \.entry.row.notes), ("Number", \.entry.row.number), ("Memo", \.row.memo), ("Action", \.action),
        ]
        for (kind, text) in texts {
            let name = "xaccQueryAdd\(kind)Match"
            piece(name, 6) { values in
                let wanted = try SchemeBuiltins.string(values[1], name).text, isExact = values[2].isTrue, how = try SchemeBuiltins.int(values[4], name)
                let pattern = values[3].isTrue ? try? NSRegularExpression(pattern: wanted, options: isExact ? [] : .caseInsensitive) : nil
                return { split in
                    let has = text(split)
                    let isIn = pattern.map { $0.firstMatch(in: has, range: NSRange(has.startIndex..., in: has)) != nil }
                        ?? (how == 3 || how == 6 ? has.compare(wanted, options: isExact ? [] : .caseInsensitive) == .orderedSame
                            : has.range(of: wanted, options: isExact ? [] : .caseInsensitive) != nil || wanted.isEmpty)
                    return how == 8 || how == 6 ? !isIn : isIn
                }
            }
        }
        for (name, amount) in [("xaccQueryAddValueMatch", \SchemeSplit.row.value), ("xaccQueryAddSharesMatch", \.amount)] {
            // The amount, on which side, how it compares.
            piece(name, 5) { values in
                let side = try SchemeBuiltins.int(values[2], name), how = try SchemeBuiltins.int(values[3], name), wanted = try SchemeNumbers.toExact(values[1])
                return { split in
                    let money = split[keyPath: amount]
                    if side == 1 && money.num < 0 || side == 2 && money.num > 0 { return false }
                    let value = Self.value(money)
                    guard let size = try? money.num < 0 ? SchemeNumbers.work(.subtract, .int(0), value, name) : value, let result = try? SchemeNumbers.compare(size, wanted, name) else { return false }
                    return switch how {
                    case 1: result < 0
                    case 2: result <= 0
                    case 4: result > 0
                    case 5: result >= 0
                    case 6: result != 0
                    default: result == 0
                    }
                }
            }
        }
    }
}
