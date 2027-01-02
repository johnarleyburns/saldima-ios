// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Schedule C of Form 1040 in the order of the form, with the lines that it adds up. The numbers are those of the form of its year, from 2025 on.
public struct ScheduleC: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        public let account: Guid
        public let amounts: [Money]
    }

    public struct Row: Equatable, Sendable {
        /// Its number on the form, as in "24b". Empty for one of the other expenses, which have only names.
        public let line: String
        public let name: String
        /// One amount, or for a couple the whole and the share of each of the two.
        public let amounts: [Money]
        public let parts: [Part]
        /// It comes from other lines, and not from accounts.
        public let isSum: Bool
    }

    public struct Section: Equatable, Sendable {
        /// As on the form: "I" to "V".
        public let part: String
        public let rows: [Row]
    }

    /// Which one of several businesses.
    public let copy: Int
    public let sections: [Section]
}

/// An account on a line that has no number in a TXF file.
public struct TaxExtraMark: Codable, Equatable, Sendable {
    public var line: TaxExtra
    public var copy: Int

    public init(_ line: TaxExtra, copy: Int = 1) { (self.line, self.copy) = (line, copy) }
}

extension TaxSchedule {
    static let businessForm = "Schedule C"

    /// One for each business. The two of a couple are in the same one, side by side.
    /// `extras` counts only for accounts that the book has for the report alone.
    public func scheduleC(_ settings: TaxSettings, extras: [Guid: TaxExtraMark] = [:], showsUnused: Bool = false) throws -> [ScheduleC] {
        var found: [Int: [String: [ScheduleC.Part]]] = [:], others: [Int: [(name: String, parts: [ScheduleC.Part])]] = [:]
        let isCouple = settings.use == .jointVenture
        func part(_ sheet: Sheet, percent: Int = 100) throws -> ScheduleC.Part {
            let whole = try Self.share(sheet.total, percent)
            guard isCouple else { return .init(account: sheet.account, amounts: [whole]) }
            let first = try Self.share(whole, settings.share)
            return .init(account: sheet.account, amounts: [whole, first, try Money.subtract(whole, first)])
        }
        for line in lines {
            let sheets = line.payers.flatMap(\.sheets)
            if Int(line.code) == TaxLine.reportOnly {
                for sheet in sheets {
                    guard let extra = extras[sheet.account], extra.line.form == Self.businessForm else { continue }
                    found[extra.copy, default: [:]][extra.line.line(in: year), default: []].append(try part(sheet))
                }
                continue
            }
            guard let known = line.known, known.form == Self.businessForm else { continue }
            if known.code == 302 || known.code == 305 {
                others[line.copy, default: []] += try line.payers.map { ($0.name ?? "Bad debts", try $0.sheets.map { try part($0) }) }
                if found[line.copy] == nil { found[line.copy] = [:] }
            } else if let place = known.code == 312 && isOf2026 ? "16c" : Self.places[known.code] {
                found[line.copy, default: [:]][place, default: []] += try sheets.map { try part($0, percent: known.code == 294 ? settings.meals : 100) }
            }
        }
        return try found.keys.sorted().map { copy in
            try Self.form(copy, found[copy] ?? [:], others[copy] ?? [], columns: isCouple ? 3 : 1, showsUnused: showsUnused, isOf2026: isOf2026, stock: stock(copy, settings))
        }
    }

    /// The year whose forms count: the one in which the time begins.
    public var year: Int { Int(from.prefix(4)) ?? 0 }
    /// Since then the interest on a loan for a vehicle has a line of its own.
    var isOf2026: Bool { year >= 2026 }

    /// What was in stock, for the first business, as a whole or with the shares of both.
    private func stock(_ copy: Int, _ settings: TaxSettings) throws -> [[Money]]? {
        let now = settings.stock(in: year)
        guard copy == 1, now.start != nil || now.end != nil else { return nil }
        return try [now.start, now.end].map { amount in
            let whole = (amount ?? .zero).normalized()
            guard settings.use == .jointVenture else { return [whole] }
            let first = try Self.share(whole, settings.share)
            return [whole, first, try Money.subtract(whole, first).normalized()]
        }
    }

    /// For a couple the file has a form for each of the two: 1 and 2 for the first business, 3 and 4 for the second.
    public func dividedForCouple(_ settings: TaxSettings) throws -> TaxSchedule {
        guard settings.use == .jointVenture else { return self }
        let new = try lines.flatMap { line -> [Line] in
            guard line.known?.form == Self.businessForm else { return [line] }
            return try [true, false].map { isFirst in
                let payers = try line.payers.map { payer in
                    let sheets = try payer.sheets.map { sheet in
                        let first = try Self.share(sheet.total, settings.share)
                        return Sheet(account: sheet.account, rows: [], before: nil, total: isFirst ? first : try Money.subtract(sheet.total, first))
                    }
                    return Payer(name: payer.name, number: payer.number, sheets: sheets, total: try Self.sum(sheets.map(\.total)))
                }
                return Line(code: line.code, copy: line.copy * 2 - (isFirst ? 1 : 0), payers: payers, total: try Self.sum(payers.map(\.total)), known: line.known)
            }
        }
        // Each form by itself, and its lines as they were.
        let places = new.enumerated().map { (place: $0.offset, line: $0.element) }
        let start = places.first { $0.line.known?.form == Self.businessForm }?.place ?? 0
        let forms = places.filter { $0.line.known?.form == Self.businessForm }.sorted { ($0.line.copy, $0.place) < ($1.line.copy, $1.place) }.map(\.line)
        var rest = new.filter { $0.known?.form != Self.businessForm }
        rest.insert(contentsOf: forms, at: min(start, rest.count))
        return .init(lines: rest, troubles: troubles, from: from, to: to, names: names)
    }

    private static func sum(_ amounts: [Money]) throws -> Money { try amounts.reduce(Money.zero) { try Money.add($0, $1) }.normalized() }

    /// To the cent. What is left over is the other one's.
    private static func share(_ amount: Money, _ percent: Int) throws -> Money {
        guard percent != 100 else { return amount.normalized() }
        return try Money.multiply(amount, Money(num: Int64(min(max(percent, 0), 100)), denom: 100)).roundedHalfUp(toFraction: 100).normalized()
    }

    private static let places: [Int: String] = [
        293: "1", 296: "2", 303: "6", 493: "36", 494: "37", 495: "38", 496: "39", 304: "8", 306: "9", 307: "10", 685: "11", 309: "12", 308: "14", 310: "15",
        311: "16a", 312: "16b", 298: "17", 313: "18", 314: "19", 299: "20a", 300: "20b", 315: "21", 301: "22", 316: "23", 317: "24a", 294: "24b", 318: "25", 297: "26",
    ]

    private static func form(
        _ copy: Int, _ found: [String: [ScheduleC.Part]], _ others: [(name: String, parts: [ScheduleC.Part])], columns: Int, showsUnused: Bool, isOf2026: Bool, stock: [[Money]]?
    ) throws -> ScheduleC {
        let nothing = [Money](repeating: .zero, count: columns)
        func add(_ left: [Money], _ right: [Money]) throws -> [Money] { try zip(left, right).map { try Money.add($0, $1).normalized() } }
        func less(_ left: [Money], _ right: [Money]) throws -> [Money] { try zip(left, right).map { try Money.subtract($0, $1).normalized() } }
        func total(_ parts: [ScheduleC.Part]) throws -> [Money] { try parts.reduce(nothing) { try add($0, $1.amounts) } }
        func row(_ line: String, _ name: String) throws -> ScheduleC.Row? {
            let parts = found[line] ?? []
            return parts.isEmpty && !showsUnused ? nil : .init(line: line, name: name, amounts: try total(parts), parts: parts, isSum: false)
        }
        func sum(_ line: String, _ name: String, _ amounts: [Money]) -> ScheduleC.Row { .init(line: line, name: name, amounts: amounts, parts: [], isSum: true) }

        let goods = try [("36", "Purchases"), ("37", "Cost of labor"), ("38", "Materials and supplies"), ("39", "Other costs")].compactMap { try row($0.0, $0.1) }
        let begin = stock?[0] ?? nothing, left = stock?[1] ?? nothing, available = try goods.reduce(begin) { try add($0, $1.amounts) }
        let sold = try less(available, left)
        let named = try others.map { other in ScheduleC.Row(line: "", name: other.name, amounts: try total(other.parts), parts: other.parts, isSum: false) }
        let other = try named.reduce(nothing) { try add($0, $1.amounts) }

        let receipts = try total(found["1"] ?? []), returns = try total(found["2"] ?? [])
        let net = try less(receipts, returns), gross = try less(net, sold), income = try add(gross, try total(found["6"] ?? []))
        let isMade = !goods.isEmpty || showsUnused || stock != nil
        let first = [
            try row("1", "Gross receipts or sales"), try row("2", "Returns and allowances"), sum("3", "Line 1 less line 2", net), isMade ? sum("4", "Cost of goods sold (line 42)", sold) : nil,
            sum("5", "Gross profit", gross), try row("6", "Other income"), sum("7", "Gross income", income),
        ].compactMap(\.self)

        let interest = isOf2026 ? [("16b", "Interest: vehicle loan"), ("16c", "Interest: other")] : [("16b", "Interest: other")]
        var costs: [(String, String)] = [
            ("8", "Advertising"), ("9", "Car and truck expenses"), ("10", "Commissions and fees"), ("11", "Contract labor"), ("12", "Depletion"), ("13", TaxExtra.depreciation.name),
            ("14", "Employee benefit programs"), ("15", "Insurance (other than health)"), ("16a", "Interest: mortgage"),
        ]
        costs += interest
        costs += [
            ("17", "Legal and professional services"),
            ("18", "Office expense"), ("19", "Pension and profit-sharing plans"), ("20a", "Rent: vehicles, machinery, equipment"), ("20b", "Rent: other business property"),
            ("21", "Repairs and maintenance"), ("22", "Supplies"), ("23", "Taxes and licenses"), ("24a", "Travel"), ("24b", "Deductible meals"), ("25", "Utilities"), ("26", "Wages"),
            ("27a", TaxExtra.energy.name),
        ]
        var second = try costs.compactMap { try row($0.0, $0.1) }
        if !named.isEmpty || showsUnused { second.append(sum("27b", "Other expenses (line 48)", other)) }
        let expenses = try second.reduce(nothing) { try add($0, $1.amounts) }, tentative = try less(income, expenses), home = try row("30", TaxExtra.home.name)
        second += [sum("28", "Total expenses", expenses), sum("29", "Tentative profit or loss", tentative)]
        if let home { second.append(home) }
        second.append(sum("31", "Net profit or loss", try less(tentative, home?.amounts ?? nothing)))

        var sections: [ScheduleC.Section] = [.init(part: "I", rows: first), .init(part: "II", rows: second)]
        var stocked = goods
        if stock != nil {
            stocked.insert(sum("35", "Inventory at beginning of year", begin), at: 0)
            stocked += [sum("40", "Lines 35 to 39", available), sum("41", "Inventory at end of year", left)]
        }
        if isMade { sections.append(.init(part: "III", rows: stocked + [sum("42", "Cost of goods sold", sold)])) }
        if !named.isEmpty || showsUnused { sections.append(.init(part: "V", rows: named + [sum("48", "Total other expenses", other)])) }
        return .init(copy: copy, sections: sections)
    }
}
