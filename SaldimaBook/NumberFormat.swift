// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// How numbers of invoices, customers and so on are written. In the file it is "INV-%05li", as GnuCash has it.
public struct NumberFormat: Equatable, Sendable {
    public var before: String
    /// Filled up with zeros.
    public var digits: Int
    public var after: String
    private var width = 0
    private var flags: Set<Character> = []

    public static let usual = NumberFormat(before: "", digits: 6, after: "")

    public init(before: String, digits: Int, after: String) { (self.before, self.digits, self.after) = (before, digits, after) }

    /// Nil for one that GnuCash refuses, too. It writes six digits then.
    public init?(_ format: String) {
        var parts = ["", ""], place = 0, signs = Array(format)[...]
        var flags: Set<Character> = [], width = "", digits: String?
        while let sign = signs.popFirst() {
            guard sign == "%" else {
                parts[place].append(sign)
                continue
            }
            if signs.first == "%" {
                signs.removeFirst()
                parts[place].append("%")
                continue
            }
            guard place == 0 else { return nil }
            place = 1
            while let flag = signs.first, "0-+ #'".contains(flag) { flags.insert(signs.removeFirst()) }
            while let digit = signs.first, digit.isASCII, digit.isNumber { width.append(signs.removeFirst()) }
            if signs.first == "." {
                signs.removeFirst()
                var found = ""
                while let digit = signs.first, digit.isASCII, digit.isNumber { found.append(signs.removeFirst()) }
                digits = found
            }
            guard let end = ["li", "lli", "I64i"].first(where: { signs.starts(with: Array($0)) }) else { return nil }
            signs = signs.dropFirst(end.count)
        }
        guard place == 1, width.count <= 2, (digits ?? "").count <= 2 else { return nil }
        let wide = Int(width) ?? 0, isFilled = flags.remove("0") != nil && !flags.contains("-")
        (before, after, self.flags) = (parts[0], parts[1], flags)
        if let digits {
            (self.digits, self.width) = (Int(digits) ?? 0, wide)
        } else if isFilled {
            self.digits = wide
        } else {
            (self.digits, self.width) = (1, wide)
        }
    }

    public func text(_ number: Int64) -> String {
        let plain = String(number)
        var text = String(repeating: "0", count: max(0, digits - plain.count)) + plain
        if flags.contains("+") { text = "+" + text } else if flags.contains(" ") { text = " " + text }
        let space = String(repeating: " ", count: max(0, width - text.count))
        return before + (flags.contains("-") ? text + space : space + text) + after
    }

    /// The other way round. Nil for a text that was not written like this.
    public func number(_ text: String) -> Int64? {
        guard text.count > before.count + after.count, text.hasPrefix(before), text.hasSuffix(after) else { return nil }
        let middle = text.dropFirst(before.count).dropLast(after.count)
        return middle.count <= 12 ? Int64(middle.trimmingCharacters(in: .whitespaces)) : nil
    }

    /// Empty for the usual one.
    public var written: String {
        guard self != .usual else { return "" }
        func safe(_ text: String) -> String { text.split(separator: "%", omittingEmptySubsequences: false).joined(separator: "%%") }
        let signs = String("-+ #'".filter(flags.contains))
        return safe(before) + "%" + signs + (width > 0 ? String(width) : "") + ".\(digits)li" + safe(after)
    }
}

/// What is counted in a book.
public enum BookCounter: String, CaseIterable, Sendable {
    case invoice = "gncInvoice", bill = "gncBill", voucher = "gncExpVoucher", customer = "gncCustomer", vendor = "gncVendor", employee = "gncEmployee", job = "gncJob"
}

/// What a book says about new invoices, bills and so on: in GnuCash under File, Properties, Business and Counters.
public struct BusinessRules: Equatable, Sendable {
    /// For customers and vendors that have none of their own.
    public var customerTax: Guid?
    public var vendorTax: Guid?
    /// "us", "uk", "ce", "iso", "custom" and so on, and how it is written out: "%d.%m.%Y". Nil for no wish.
    public var dates: (name: String, pattern: String)?
    public var counters: [BookCounter: Counter] = [:]

    public struct Counter: Equatable, Sendable {
        /// What the next one gets.
        public var next: Int64
        public var format: NumberFormat

        public init(next: Int64, format: NumberFormat) { (self.next, self.format) = (next, format) }
    }

    public init() {}

    public static func == (one: Self, other: Self) -> Bool {
        one.customerTax == other.customerTax && one.vendorTax == other.vendorTax && one.counters == other.counters && one.dates?.name == other.dates?.name && one.dates?.pattern == other.dates?.pattern
    }
}

extension BookStore {
    public func businessRules() throws -> BusinessRules {
        guard let document else { throw BookStoreError.cannotOpen }
        var rules = BusinessRules()
        let taxes = Set(document.taxTables().map(\.guid))
        (rules.customerTax, rules.vendorTax) = (document.usualTax(ofVendors: false), document.usualTax(ofVendors: true))
        if let tax = rules.customerTax, !taxes.contains(tax) { rules.customerTax = nil }
        if let tax = rules.vendorTax, !taxes.contains(tax) { rules.vendorTax = nil }
        rules.dates = document.fancyDates()
        for counter in BookCounter.allCases {
            let format = NumberFormat(document.counterFormat(counter.rawValue)) ?? .usual
            rules.counters[counter] = .init(next: Self.last(counter.rawValue, format, taken: document.numbers(of: counter), in: document) + 1, format: format)
        }
        return rules
    }

    public func setBusinessRules(_ rules: BusinessRules) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        let taxes = Set(document.taxTables().map(\.guid)), old = try businessRules()
        guard [rules.customerTax, rules.vendorTax].allSatisfy({ $0.map(taxes.contains) ?? true }) else { throw BusinessError.unknownTax }
        if rules.customerTax != old.customerTax { document.setUsualTax(rules.customerTax, ofVendors: false) }
        if rules.vendorTax != old.vendorTax { document.setUsualTax(rules.vendorTax, ofVendors: true) }
        if rules.dates?.name != old.dates?.name || rules.dates?.pattern != old.dates?.pattern { document.setFancyDates(rules.dates) }
        for (counter, new) in rules.counters where new != old.counters[counter] {
            if new.format != old.counters[counter]?.format { document.setCounterFormat(counter.rawValue, new.format.written) }
            document.setCounter(counter.rawValue, max(0, new.next - 1))
        }
        try save()
    }

    /// The highest one so far, also of those that were given by hand.
    static func last(_ counter: String, _ format: NumberFormat, taken: [String], in document: XMLBookDocument) -> Int64 {
        max(document.counter(counter), taken.compactMap(format.number).max() ?? 0)
    }
}

extension XMLBookDocument {
    func numbers(of counter: BookCounter) -> [String] {
        switch counter {
        case .invoice: documents().filter { $0.kind == .invoice }.map(\.number)
        case .bill: documents().filter { $0.kind == .bill }.map(\.number)
        case .voucher: documents().filter { $0.kind == .voucher }.map(\.number)
        case .customer: owners(.invoice).map(\.number)
        case .vendor: owners(.bill).map(\.number)
        case .employee: owners(.voucher).map(\.number)
        case .job: jobs().map(\.number)
        }
    }
}
