// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// The first part of Schedule E: up to three houses on each form, and the sums of all of them on the last one.
public struct ScheduleE: Equatable, Sendable {
    /// The numbers of the houses, in the order of the columns.
    public let houses: [Int]
    /// An amount for each house of the form. The sums of all, in the part "T", have one amount.
    public let forms: [ScheduleC]
    /// The limit for losses cannot be known without it.
    public let needsIncome: Bool

    public init(houses: [Int], forms: [ScheduleC], needsIncome: Bool = false) { (self.houses, self.forms, self.needsIncome) = (houses, forms, needsIncome) }
}

extension TaxSchedule {
    static let rentalForm = "Schedule E"

    /// `known` are houses that somebody entered. They have a column also in a year without money.
    public func scheduleE(extras: [Guid: TaxExtraMark] = [:], known: [Int] = [], limits: RentalLimits = .init(), showsUnused: Bool = false) throws -> ScheduleE {
        var found: [Int: [String: [(account: Guid, amount: Money)]]] = [:]
        for line in lines {
            let sheets = line.payers.flatMap(\.sheets)
            if Int(line.code) == TaxLine.reportOnly {
                for sheet in sheets {
                    guard let extra = extras[sheet.account], extra.line.form == Self.rentalForm else { continue }
                    found[extra.copy, default: [:]][extra.line.line(in: year), default: []].append((sheet.account, sheet.total.normalized()))
                }
            } else if let known = line.known, known.form == Self.rentalForm, let place = rentalPlace(known.code) {
                found[line.copy, default: [:]][place, default: []] += sheets.map { ($0.account, $0.total.normalized()) }
            }
        }
        guard !found.isEmpty else { return .init(houses: [], forms: []) }
        let houses = Set(found.keys).union(known).sorted()
        var all: [String: Money] = [:], gains = Money.zero, losses = Money.zero
        var forms: [ScheduleC] = []
        let limited = try RentalLosses(of: results(found, houses), limits)
        for start in stride(from: 0, to: houses.count, by: 3) {
            let own = Array(houses[start..<min(start + 3, houses.count)]), nothing = [Money](repeating: .zero, count: own.count)
            var rows: [ScheduleC.Row] = []
            func add(_ line: String, _ name: String) throws -> [Money] {
                var parts: [ScheduleC.Part] = [], total = nothing
                for (place, house) in own.enumerated() {
                    for (account, amount) in found[house]?[line] ?? [] {
                        var amounts = nothing
                        amounts[place] = amount
                        parts.append(.init(account: account, amounts: amounts))
                        total[place] = try Money.add(total[place], amount).normalized()
                    }
                }
                if !parts.isEmpty || showsUnused { rows.append(.init(line: line, name: name, amounts: total, parts: parts, isSum: false)) }
                all[line] = try total.reduce(all[line] ?? .zero) { try Money.add($0, $1) }.normalized()
                return total
            }
            func plus(_ left: [Money], _ right: [Money]) throws -> [Money] { try zip(left, right).map { try Money.add($0, $1).normalized() } }
            let income = try plus(add("3", "Rents received"), add("4", "Royalties received"))
            var costs = nothing
            for (line, name) in rentalCosts { costs = try plus(costs, add(line, name)) }
            all["20"] = try costs.reduce(all["20"] ?? .zero) { try Money.add($0, $1) }.normalized()
            let left = try zip(income, costs).map { try Money.subtract($0, $1).normalized() }
            for amount in left {
                if amount.num > 0 { gains = try Money.add(gains, amount) } else if limited == nil { losses = try Money.add(losses, amount) }
            }
            rows.append(.init(line: "20", name: "Total expenses", amounts: costs, parts: [], isSum: true))
            rows.append(.init(line: "21", name: "Income or loss", amounts: left, parts: [], isSum: true))
            if let limited, own.contains(where: { limited.allowed[$0] != nil }) {
                let allowed = own.map { limited.allowed[$0] ?? .zero }
                losses = try allowed.reduce(losses) { try Money.add($0, $1) }
                rows.append(.init(line: "22", name: "Deductible loss after the limit", amounts: allowed, parts: [], isSum: true))
                if own.contains(where: { limited.later[$0] != nil }) { rows.append(.init(line: "", name: "Loss for the next year", amounts: own.map { limited.later[$0] ?? .zero }, parts: [], isSum: true)) }
            }
            forms.append(.init(copy: forms.count + 1, sections: [.init(part: "E", rows: rows)]))
        }
        if houses.count > 1, let last = forms.popLast() {
            func sum(_ line: String, _ name: String, _ amount: Money) -> ScheduleC.Row { .init(line: line, name: name, amounts: [amount.normalized()], parts: [], isSum: true) }
            func whole(_ line: String, _ name: String, of other: String) -> ScheduleC.Row { sum(line, name, all[other] ?? .zero) }
            let royalties = (all["4"] ?? .zero).num == 0 && !showsUnused ? [] : [whole("23b", "All royalties", of: "4")]
            let sums = [whole("23a", "All rents", of: "3")] + royalties + [
                whole("23c", "All mortgage interest", of: "12"), whole("23d", "All depreciation", of: "18"), whole("23e", "All expenses", of: "20"),
                sum("24", "Income", gains), sum("25", "Losses", losses), sum("26", "Total income or loss", try Money.add(gains, losses)),
            ]
            forms.append(.init(copy: last.copy, sections: last.sections + [.init(part: "T", rows: sums)]))
        }
        return .init(houses: houses, forms: forms, needsIncome: limited == nil)
    }

    /// Line 21 of each house.
    private func results(_ found: [Int: [String: [(account: Guid, amount: Money)]]], _ houses: [Int]) throws -> [Int: Money] {
        var results: [Int: Money] = [:]
        for house in houses {
            var result = Money.zero
            for (line, amounts) in found[house] ?? [:] {
                for one in amounts { result = try line == "3" || line == "4" ? Money.add(result, one.amount) : Money.subtract(result, one.amount) }
            }
            results[house] = result.normalized()
        }
        return results
    }

    private func rentalPlace(_ code: Int) -> String? { code == 335 && isOf2026 ? "13b" : Self.rentalPlaces[code] }

    private static let rentalPlaces: [Int: String] = [
        326: "3", 327: "4", 328: "5", 329: "6", 330: "7", 331: "8", 332: "9", 333: "10", 502: "11", 334: "12", 335: "13", 336: "14", 337: "15", 338: "16", 339: "17", 341: "19",
    ]

    private var rentalCosts: [(String, String)] {
        let first = [
            ("5", "Advertising"), ("6", "Auto and travel"), ("7", "Cleaning and maintenance"), ("8", "Commissions"), ("9", "Insurance"), ("10", "Legal and other professional fees"),
            ("11", "Management fees"), ("12", "Mortgage interest paid to banks"),
        ]
        let interest = isOf2026 ? [("13a", "Interest: vehicle loan"), ("13b", "Interest: other")] : [("13", "Other interest")]
        return first + interest + [
            ("14", "Repairs"), ("15", "Supplies"), ("16", "Taxes"), ("17", "Utilities"), ("18", TaxExtra.rental.name), ("19", "Other"),
        ]
    }
}
