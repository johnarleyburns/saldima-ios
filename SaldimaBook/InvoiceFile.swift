// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Invoices or bills in a CSV file: GnuCash's own 22 columns without headings, or any
/// columns whose headings say what they are. Each row is one line of an invoice.
public struct InvoiceFile: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let number: String
        /// The customer's number in the book.
        public let partnerNumber: String
        public let partnerName: String
        public let email: String
        public let opened: String
        public let reference: String
        public let notes: String
        public let lines: [Line]
        /// Set when the file wants it posted.
        public let posted: String?
        public let due: String?
        /// Why it cannot be taken.
        public let problem: String?

        public struct Line: Equatable, Sendable {
            public let day: String
            public let text: String
            public let action: String
            public let quantity: Money
            public let price: Money
            /// "Income:Fees".
            public let account: String
            public let discount: LineDiscount?
            /// The name of the sales tax. Empty for none.
            public let tax: String
            public let isTaxIncluded: Bool
        }
    }

    public let items: [Item]
    /// Rows that were left out, and why.
    public let warnings: [String]
    /// Every date could be read either way, so the person has to say.
    public let hasUnclearDates: Bool

    private enum Column: Int, CaseIterable {
        case id, opened, ownerId, billingId, notes, day, text, action, account, quantity, price
        case discountType, discountHow, discount, taxable, taxIncluded, taxTable, posted, due, postedTo, postedMemo, accumulate
        // Not GnuCash's.
        case ownerName, email

        /// As GnuCash names them, and as others do.
        var names: [String] {
            switch self {
            case .id: ["id", "invoicenumber", "invoiceno", "invoiceid", "invoice", "billnumber", "bill", "number"]
            case .opened: ["dateopened", "invoicedate", "billdate", "issuedate", "issued", "opened"]
            case .ownerId: ["ownerid", "customerid", "vendorid", "customernumber", "clientid"]
            case .billingId: ["billingid", "reference", "ponumber"]
            case .notes: ["notes", "note"]
            case .day: ["date", "linedate", "servicedate"]
            case .text: ["desc", "description", "item", "service"]
            case .action: ["action", "unit"]
            case .account: ["account", "category", "incomeaccount", "expenseaccount"]
            case .quantity: ["quantity", "qty", "hours"]
            case .price: ["price", "rate", "unitprice"]
            case .discountType: ["disctype"]
            case .discountHow: ["dischow"]
            case .discount: ["discount"]
            case .taxable: ["taxable"]
            case .taxIncluded: ["taxincluded"]
            case .taxTable: ["taxtable"]
            case .posted: ["dateposted", "posted"]
            case .due: ["duedate", "due"]
            case .postedTo: ["accountposted"]
            case .postedMemo: ["memoposted"]
            case .accumulate: ["accusplits"]
            case .ownerName: ["ownername", "customername", "vendorname", "clientname", "customer", "client", "vendor", "name"]
            case .email: ["email", "customeremail", "clientemail"]
            }
        }
    }

    /// `dayFirst` is used only when the file itself does not tell. `today` is for what
    /// has no day at all, as in GnuCash.
    public init(_ data: Data, dayFirst: Bool, today: String) throws {
        let table = parseCsvTable(StatementFile.text(of: data))
        var rows = [table.header] + table.rows
        var places: [Column: Int] = [:]
        let heads = table.header.map { $0.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) } }
        for column in Column.allCases {
            places[column] = column.names.lazy.compactMap { heads.firstIndex(of: $0) }.first
        }
        if places[.id] != nil, places[.price] != nil {
            rows.removeFirst()
        } else {
            guard rows.contains(where: { $0.count >= 11 }) else {
                throw ImportFormatError(
                    say("These are not invoices. The file needs a column \"id\" and a column \"price\", or GnuCash's 22 columns."))
            }
            places = Dictionary(uniqueKeysWithValues: Column.allCases.filter { $0.rawValue <= Column.accumulate.rawValue }.map { ($0, $0.rawValue) })
        }
        func cell(_ row: [String], _ column: Column) -> String {
            guard let place = places[column], row.indices.contains(place) else { return "" }
            return row[place].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let dates = rows.flatMap { row in [Column.opened, .day, .posted, .due].map { cell(row, $0) } }
        let found = try StatementFile.dayFirst(dates)
        hasUnclearDates = found == nil && dates.contains { StatementFile.numbers($0) != nil }

        var warnings: [String] = [], order: [String] = [], groups: [String: [[String]]] = [:]
        for (index, row) in rows.enumerated() where row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let id = cell(row, .id)
            guard !id.isEmpty else {
                warnings.append(say("Row \(count: index + 1) has no invoice number."))
                continue
            }
            if groups[id] == nil { order.append(id) }
            groups[id, default: []].append(row)
        }
        items = order.map { id in
            let own = groups[id] ?? []
            var problem: String?
            func fail(_ text: String) { problem = problem ?? text }
            func day(_ text: String) -> String? {
                guard !text.isEmpty else { return nil }
                let day = StatementFile.date(text, dayFirst: found ?? dayFirst)
                if day == nil { fail(say("\"\(text)\" is not a date.")) }
                return day
            }
            // What is said once counts for all of its rows.
            func first(_ column: Column) -> String { own.lazy.map { cell($0, column) }.first { !$0.isEmpty } ?? "" }
            let opened = day(first(.opened)) ?? day(first(.day)) ?? today
            if Set(own.map { cell($0, .ownerId) }.filter { !$0.isEmpty }).count > 1
                || Set(own.map { cell($0, .ownerName).lowercased() }.filter { !$0.isEmpty }).count > 1 {
                fail(say("It is for two different customers."))
            }
            let lines = own.compactMap { row -> Item.Line? in
                let (price, quantity) = (cell(row, .price), cell(row, .quantity))
                guard let amount = Self.number(price) else {
                    fail(price.isEmpty ? say("A line has no price.") : say("\"\(price)\" is not a price."))
                    return nil
                }
                guard let count = quantity.isEmpty ? try? Money(num: 1, denom: 1) : Self.number(quantity) else {
                    fail(say("\"\(quantity)\" is not a quantity."))
                    return nil
                }
                func isYes(_ column: Column) -> Bool { ["y", "yes", "x", "1", "true"].contains(cell(row, column).lowercased()) }
                var discount: LineDiscount?
                if !cell(row, .discount).isEmpty {
                    let text = cell(row, .discount)
                    // "10%" says it all. Without a sign or a type, GnuCash takes it as a part of a hundred.
                    guard let off = Self.number(text.filter { $0 != "%" }) else {
                        fail(say("\"\(text)\" is not a discount."))
                        return nil
                    }
                    let how = cell(row, .discountHow)
                    if off.num != 0 {
                        discount = .init(
                            amount: off, isPercent: text.contains("%") || !cell(row, .discountType).uppercased().hasPrefix("V"),
                            order: how == "=" ? .together : how == "<" ? .afterTax : .beforeTax)
                    }
                }
                let tax = isYes(.taxable) ? cell(row, .taxTable) : ""
                if isYes(.taxable), tax.isEmpty { fail(say("It has sales tax, and does not say which.")) }
                return .init(
                    day: day(cell(row, .day)) ?? opened, text: cell(row, .text), action: cell(row, .action), quantity: count,
                    price: amount, account: cell(row, .account), discount: discount, tax: tax, isTaxIncluded: isYes(.taxIncluded))
            }
            let posted = day(first(.posted)), due = day(first(.due))
            return Item(
                number: id, partnerNumber: first(.ownerId), partnerName: first(.ownerName), email: first(.email), opened: opened,
                reference: first(.billingId), notes: first(.notes), lines: lines, posted: posted, due: due, problem: problem)
        }
        self.warnings = warnings
        guard !items.isEmpty else { throw ImportFormatError(say("There are no invoices in this file.")) }
    }

    /// "1,234.50", "1.234,50", "0.125" and "$20". Nil when it is not a number.
    public static func number(_ text: String) -> Money? {
        var digits = text.filter { !$0.isWhitespace && !"$\u{20AC}\u{A3}'\u{2019}\"".contains($0) }
        let isNegative = digits.hasPrefix("-") || (digits.hasPrefix("(") && digits.hasSuffix(")"))
        digits = digits.filter { !"-()".contains($0) }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }) else { return nil }
        // The last mark is the decimal one, unless there are several of it, or it
        // stands before three digits like in "1,234".
        var point: String.Index?
        if let last = digits.lastIndex(where: { $0 == "." || $0 == "," }) {
            let after = digits.distance(from: last, to: digits.endIndex) - 1
            let isAlone = digits.count { $0 == digits[last] } == 1
            if isAlone, digits[last] == "." || after != 3 || digits.contains(".") { point = last }
        }
        let whole = digits[..<(point ?? digits.endIndex)].filter(\.isNumber)
        let part = point.map { digits[digits.index(after: $0)...].filter(\.isNumber) } ?? ""
        guard part.count <= 6, whole.count + part.count <= 15, !(whole + part).isEmpty, let value = Int64(whole + part) else { return nil }
        let denom = (0..<part.count).reduce(Int64(1)) { value, _ in value * 10 }
        return try? Money(num: isNegative ? -value : value, denom: denom)
    }
}
