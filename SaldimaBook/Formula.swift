// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

// Every rule here was found by giving formulas to GnuCash 5.16, and is held by Fixtures/answers/formulas.json.

public enum FormulaError: Error, Equatable, Sendable {
    case notUnderstood
    /// Nobody said what this letter stands for.
    case unknown(String)
    /// Divided by nothing, or far too large.
    case impossible
}

/// The amount of a scheduled transaction when it is no plain number: "hours * 25.50", or "pmt( 0.06 / 12 : 360 : 250000 : 0 : 0 )".
public struct Formula: Equatable, Sendable {
    /// What GnuCash puts in by itself: how often it has happened, with this time.
    static let count = "i"

    indirect enum Part: Equatable, Sendable {
        case number(ReportBook.Ratio)
        case letter(String)
        case set(String, Part)
        case negative(Part)
        case sum(Part, Part), difference(Part, Part), product(Part, Part), share(Part, Part)
        case payment([Part]), interest([Part]), principal([Part])
    }

    let part: Part
    /// The names in it that a person has to give a number for.
    public let letters: Set<String>

    /// `hasDecimalComma`: written where 1.234,50 is what others write as 1,234.50. What can only be one of them is read as that.
    public init(_ text: String, hasDecimalComma: Bool = false) throws {
        var reader = Reader(text, hasDecimalComma: hasDecimalComma)
        part = try reader.whole()
        letters = reader.letters.subtracting([Self.count])
    }

    /// Without any letters.
    public func amount(cents: Int64 = 100) throws -> Money { try value([:]).money(cents: cents) }

    func value(_ letters: [String: ReportBook.Ratio]) throws -> ReportBook.Ratio {
        var known = letters
        return try Self.value(of: part, &known)
    }

    private static func value(of part: Part, _ known: inout [String: ReportBook.Ratio]) throws -> ReportBook.Ratio {
        switch part {
        case .number(let number): return number
        case .letter(let name):
            guard let value = known[name] else { throw FormulaError.unknown(name) }
            return value
        case .set(let name, let other):
            let value = try value(of: other, &known)
            known[name] = value
            return value
        case .negative(let one): return try value(of: one, &known).times(-1)
        case .sum(let one, let other): return try value(of: one, &known).plus(value(of: other, &known))
        case .difference(let one, let other): return try value(of: one, &known).plus(value(of: other, &known).times(-1))
        case .product(let one, let other): return try value(of: one, &known).times(value(of: other, &known))
        case .share(let one, let other):
            let above = try value(of: one, &known), below = try value(of: other, &known)
            guard below.num != 0 else { throw FormulaError.impossible }
            return try above.times(below.num < 0 ? .init(num: -below.denom, denom: -below.num) : .init(num: below.denom, denom: below.num))
        case .payment(let parts):
            let n = try parts.map { try value(of: $0, &known).approximate }
            return try .init(rounding: payment(rate: n[0], times: n[1], owed: n[2], left: n[3], when: n[4]))
        case .interest(let parts):
            let n = try parts.map { try value(of: $0, &known).approximate }
            return try .init(rounding: interest(n))
        case .principal(let parts):
            let n = try parts.map { try value(of: $0, &known).approximate }
            return try .init(rounding: payment(rate: n[0], times: n[2], owed: n[3], left: n[4], when: n[5]) - interest(n))
        }
    }

    // A loan has powers in it, which no fraction can say. GnuCash keeps twelve digits, and what is entered is rounded to the cent after that.

    /// What is paid each time, so that after all times `left` is left over. `when` is 1 when it is paid at the beginning.
    private static func payment(rate: Double, times: Double, owed: Double, left: Double, when: Double) -> Double {
        let growth = pow(1 + rate, times)
        return (owed * growth + left) * rate / ((growth - 1) * (1 + rate * when))
    }

    private static func interest(_ n: [Double]) -> Double {
        // There is no time after the last.
        let growth = pow(1 + n[0], min(n[1], n[2]) - 1)
        let paid = payment(rate: n[0], times: n[2], owed: n[3], left: n[4], when: n[5])
        return n[0] * (n[3] * growth - paid * (growth - 1) / n[0])
    }
}

/// What stands on the two sides of a line of a plan. Mostly one of them is empty.
public struct ScheduledFormula: Sendable, Hashable {
    public var debit: String
    public var credit: String

    public init(debit: String = "", credit: String = "") { (self.debit, self.credit) = (debit, credit) }
}

extension ReportBook.Ratio {
    init(_ money: Money) { self.init(num: Int128(money.num), denom: Int128(money.denom)) }

    /// Twelve digits of it.
    init(rounding value: Double) throws {
        guard value.isFinite, abs(value) < 1e18 else { throw FormulaError.impossible }
        guard abs(value) > 1e-18 else {
            self.init(num: 0, denom: 1)
            return
        }
        let parts = String(format: "%.11e", value).split(separator: "e")
        guard parts.count == 2, let digits = Int128(parts[0].filter { $0 != "." }), let power = Int(parts[1]) else { throw FormulaError.impossible }
        func ten(_ count: Int) -> Int128 { (0..<count).reduce(1) { all, _ in all * 10 } }
        self.init(num: power >= 11 ? digits * ten(power - 11) : digits, denom: power >= 11 ? 1 : ten(11 - power))
    }

    var approximate: Double { Double(num) / Double(denom) }

    func times(_ other: Int128) throws -> Self { try times(.init(num: other, denom: 1)) }

    func times(_ other: Self) throws -> Self {
        // Across first, so that long sums of them stay small.
        let one = Self(num: num, denom: other.denom), two = Self(num: other.num, denom: denom)
        let (above, isHigh) = one.num.multipliedReportingOverflow(by: two.num), (below, isLow) = one.denom.multipliedReportingOverflow(by: two.denom)
        guard !isHigh, !isLow else { throw FormulaError.impossible }
        return .init(num: above, denom: below)
    }

    func plus(_ other: Self) throws -> Self {
        let (one, a) = num.multipliedReportingOverflow(by: other.denom), (two, b) = other.num.multipliedReportingOverflow(by: denom)
        let (sum, c) = one.addingReportingOverflow(two), (below, d) = denom.multipliedReportingOverflow(by: other.denom)
        guard !a, !b, !c, !d else { throw FormulaError.impossible }
        return .init(num: sum, denom: below)
    }

    /// Half a cent goes away from zero.
    func money(cents: Int64) throws -> Money {
        let scaled = try times(Int128(cents))
        var (whole, rest) = scaled.num.magnitude.quotientAndRemainder(dividingBy: scaled.denom.magnitude)
        rest *= 2
        if rest >= scaled.denom.magnitude { whole += 1 }
        guard whole <= UInt128(Int64.max) else { throw FormulaError.impossible }
        return try Money(num: num < 0 ? -Int64(whole) : Int64(whole), denom: cents).normalized()
    }
}

/// Reads from left to right.
private struct Reader {
    private let text: [Character]
    private let hasDecimalComma: Bool
    private var place = 0
    private var depth = 0
    var letters: Set<String> = []

    init(_ text: String, hasDecimalComma: Bool) {
        self.text = Array(text)
        self.hasDecimalComma = hasDecimalComma
    }

    private var next: Character? { place < text.count ? text[place] : nil }

    private mutating func skipSpace() { while let one = next, one == " " || one == "\t" { place += 1 } }

    private mutating func takes(_ wanted: Character) -> Bool {
        skipSpace()
        guard next == wanted else { return false }
        place += 1
        return true
    }

    mutating func whole() throws -> Formula.Part {
        let found = try setting()
        skipSpace()
        guard next == nil else { throw FormulaError.notUnderstood }
        // As in books: (100) alone is less than nothing.
        let bare = text.filter { $0 != " " && $0 != "\t" }
        if case .number = found, bare.first == "(", bare.dropFirst().dropLast().allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) { return .negative(found) }
        return found
    }

    /// "x = 12 * 3" is 36, and x is that from here on.
    private mutating func setting() throws -> Formula.Part {
        depth += 1
        defer { depth -= 1 }
        guard depth < 100 else { throw FormulaError.notUnderstood }
        let one = try sum()
        guard takes("=") else { return one }
        guard case .letter(let name) = one else { throw FormulaError.notUnderstood }
        return .set(name, try setting())
    }

    private mutating func sum() throws -> Formula.Part {
        var found = try product()
        while true {
            if takes("+") { found = .sum(found, try product()) } else if takes("-") { found = .difference(found, try product()) } else { return found }
        }
    }

    private mutating func product() throws -> Formula.Part {
        var found = try single()
        while true {
            if takes("*") { found = .product(found, try single()) } else if takes("/") { found = .share(found, try single()) } else { return found }
        }
    }

    private mutating func single() throws -> Formula.Part {
        var isNegative = false
        while true { if takes("-") { isNegative.toggle() } else if !takes("+") { break } }
        let found = try plain()
        return isNegative ? .negative(found) : found
    }

    private mutating func plain() throws -> Formula.Part {
        if takes("(") {
            let found = try setting()
            try close()
            return found
        }
        guard let first = next, first.isASCII else { throw FormulaError.notUnderstood }
        if first.isLetter || first == "_" { return try name() }
        return .number(try number())
    }

    /// Without it GnuCash forgets what stands before the open one: "2 * (3" is 3 there. Here it is a mistake.
    private mutating func close() throws { guard takes(")") else { throw FormulaError.notUnderstood } }

    private mutating func name() throws -> Formula.Part {
        var name = ""
        while let one = next, one.isASCII, one.isLetter || one.isNumber || one == "_" {
            name.append(one)
            place += 1
        }
        guard next == "(" else {
            letters.insert(name)
            return .letter(name)
        }
        place += 1
        var parts = [try setting()]
        while takes(":") { parts.append(try setting()) }
        try close()
        switch (name, parts.count) {
        case ("pmt", 5): return .payment(parts)
        case ("ipmt", 6): return .interest(parts)
        case ("ppmt", 6): return .principal(parts)
        default: throw FormulaError.notUnderstood
        }
    }

    private mutating func number() throws -> ReportBook.Ratio {
        var written = ""
        while let one = next, one.isASCII, one.isNumber || one == "." || one == "," {
            written.append(one)
            place += 1
        }
        let decimal = Self.decimal(of: written, hasDecimalComma)
        let parts = written.filter { $0.isNumber || $0 == decimal }.split(separator: decimal, omittingEmptySubsequences: false)
        let digits = parts.joined()
        guard parts.count <= 2, !digits.isEmpty, digits.count <= 24, let number = Int128(digits) else { throw FormulaError.notUnderstood }
        return .init(num: number, denom: (0..<(parts.count == 2 ? parts[1].count : 0)).reduce(1) { all, _ in all * 10 })
    }

    /// Which of the two marks stands before the cents.
    private static func decimal(of text: String, _ hasDecimalComma: Bool) -> Character {
        let usual: Character = hasDecimalComma ? "," : "."
        guard let comma = text.lastIndex(of: ","), let point = text.lastIndex(of: ".") else {
            // One alone, with no three digits after it, is no thousand.
            for (mark, other) in [(Character(","), Character(".")), (".", ",")] {
                let parts = text.split(separator: mark, omittingEmptySubsequences: false)
                if mark != usual, parts.count == 2, parts[1].count != 3 { return mark }
                if mark == usual, parts.count > 2, parts.dropFirst().allSatisfy({ $0.count == 3 }) { return other }
            }
            return usual
        }
        return comma > point ? "," : "."
    }
}
