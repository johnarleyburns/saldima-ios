// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Exact numbers stay exact, however they are divided. One that is too large for 128 bits is a mistake that is
/// told, and never a wrong amount.
enum SchemeNumbers {
    private static let tooLarge = SchemeError(key: "numerical-overflow", message: "A number is too large.")

    static func exact(_ num: Int128, _ denom: Int128 = 1) throws -> SchemeValue {
        guard denom != 0 else { throw SchemeError(key: "numerical-overflow", message: "Numerical overflow") }
        guard num != .min, denom != .min else { throw tooLarge }
        let shared = divisor(num, denom), sign: Int128 = denom < 0 ? -1 : 1
        let (top, bottom) = (num / shared * sign, denom / shared * sign)
        if bottom == 1, let small = Int(exactly: top) { return .int(small) }
        return .exact(.init(num: top, denom: bottom))
    }

    private static func divisor(_ left: Int128, _ right: Int128) -> Int128 {
        var (a, b) = (abs(left), abs(right))
        while b != 0 { (a, b) = (b, a % b) }
        return max(a, 1)
    }

    /// Nil when it is not exact, or no number.
    static func parts(_ value: SchemeValue) -> SchemeExact? {
        switch value {
        case .int(let whole): .init(num: Int128(whole), denom: 1)
        case .exact(let exact): exact
        default: nil
        }
    }

    static func isNumber(_ value: SchemeValue) -> Bool {
        switch value {
        case .int, .exact, .real: true
        default: false
        }
    }

    static func real(_ value: SchemeValue, _ name: String) throws -> Double {
        switch value {
        case .int(let whole): return Double(whole)
        case .exact(let exact): return Double(exact.num) / Double(exact.denom)
        case .real(let real): return real
        default: throw SchemeError.wrongType(name, value)
        }
    }

    enum Operation { case add, subtract, multiply, divide }

    static func work(_ operation: Operation, _ left: SchemeValue, _ right: SchemeValue, _ name: String) throws -> SchemeValue {
        if case .int(let a) = left, case .int(let b) = right {
            switch operation {
            case .add: if case (let sum, false) = a.addingReportingOverflow(b) { return .int(sum) }
            case .subtract: if case (let rest, false) = a.subtractingReportingOverflow(b) { return .int(rest) }
            case .multiply: if case (let product, false) = a.multipliedReportingOverflow(by: b) { return .int(product) }
            case .divide: break
            }
        }
        guard let a = parts(left), let b = parts(right) else {
            let (a, b) = (try real(left, name), try real(right, name))
            switch operation {
            case .add: return .real(a + b)
            case .subtract: return .real(a - b)
            case .multiply: return .real(a * b)
            case .divide:
                if b == 0, parts(right) != nil { throw SchemeError(key: "numerical-overflow", message: "Numerical overflow") }
                return .real(a / b)
            }
        }
        switch operation {
        case .add, .subtract:
            let sign: Int128 = operation == .add ? 1 : -1
            if a.denom == b.denom { return try exact(sum(a.num, times(b.num, sign)), a.denom) }
            return try exact(sum(times(a.num, b.denom), times(times(b.num, a.denom), sign)), times(a.denom, b.denom))
        case .multiply:
            // Shortened first, so that fewer are too large.
            let one = divisor(a.num, b.denom), two = divisor(b.num, a.denom)
            return try exact(times(a.num / one, b.num / two), times(a.denom / two, b.denom / one))
        case .divide:
            guard b.num != 0 else { throw SchemeError(key: "numerical-overflow", message: "Numerical overflow") }
            let one = divisor(a.num, b.num), two = divisor(b.denom, a.denom)
            return try exact(times(a.num / one, b.denom / two), times(a.denom / two, b.num / one))
        }
    }

    private static func times(_ a: Int128, _ b: Int128) throws -> Int128 {
        let (product, isTooLarge) = a.multipliedReportingOverflow(by: b)
        guard !isTooLarge else { throw tooLarge }
        return product
    }

    private static func sum(_ a: Int128, _ b: Int128) throws -> Int128 {
        let (sum, isTooLarge) = a.addingReportingOverflow(b)
        guard !isTooLarge else { throw tooLarge }
        return sum
    }

    /// Below zero when the left one is smaller. Nil when one is not a number at all (+nan.0).
    static func compare(_ left: SchemeValue, _ right: SchemeValue, _ name: String) throws -> Int? {
        if case .int(let a) = left, case .int(let b) = right { return a < b ? -1 : a == b ? 0 : 1 }
        if let a = parts(left), let b = parts(right) {
            let (one, two) = (try times(a.num, b.denom), try times(b.num, a.denom))
            return one < two ? -1 : one == two ? 0 : 1
        }
        let (a, b) = (try real(left, name), try real(right, name))
        return a < b ? -1 : a == b ? 0 : a > b ? 1 : nil
    }

    static func isWhole(_ value: SchemeValue) -> Bool {
        switch value {
        case .int: true
        case .exact(let exact): exact.denom == 1
        case .real(let real): real.isFinite && real == real.rounded()
        default: false
        }
    }

    enum Rounding { case nearest, down, up, toZero }

    /// To the even one when it is right between two, as Scheme has it.
    static func round(_ value: SchemeValue, _ rounding: Rounding, _ name: String) throws -> SchemeValue {
        if case .real(let real) = value {
            let rule: FloatingPointRoundingRule = switch rounding {
            case .nearest: .toNearestOrEven
            case .down: .down
            case .up: .up
            case .toZero: .towardZero
            }
            return .real(real.rounded(rule))
        }
        guard let exact = parts(value) else { throw SchemeError.wrongType(name, value) }
        let toZero = exact.num / exact.denom, rest = exact.num % exact.denom, floor = rest < 0 ? toZero - 1 : toZero
        let whole: Int128 = switch rounding {
        case .toZero: toZero
        case .down: floor
        case .up: rest == 0 ? floor : floor + 1
        case .nearest:
            switch (exact.num - floor * exact.denom, exact.denom) {
            case (let above, let all) where above < all - above: floor
            case (let above, let all) where above > all - above: floor + 1
            default: rest == 0 || floor % 2 == 0 ? floor : floor + 1
            }
        }
        return try self.exact(whole)
    }

    enum Division { case quotient, remainder, modulo }

    static func divide(_ left: SchemeValue, _ right: SchemeValue, _ division: Division, _ name: String) throws -> SchemeValue {
        guard isWhole(left) else { throw SchemeError.wrongType(name, left) }
        guard isWhole(right) else { throw SchemeError.wrongType(name, right) }
        if let a = parts(left)?.num, let b = parts(right)?.num {
            guard b != 0 else { throw SchemeError(key: "numerical-overflow", message: "Numerical overflow") }
            switch division {
            case .quotient: return try exact(a / b)
            case .remainder: return try exact(a % b)
            case .modulo:
                let rest = a % b
                return try exact(rest != 0 && (rest < 0) != (b < 0) ? rest + b : rest)
            }
        }
        let (a, b) = (try real(left, name), try real(right, name))
        guard b != 0 else { throw SchemeError(key: "numerical-overflow", message: "Numerical overflow") }
        switch division {
        case .quotient: return .real((a / b).rounded(.towardZero))
        case .remainder: return .real(a.truncatingRemainder(dividingBy: b))
        case .modulo:
            let rest = a.truncatingRemainder(dividingBy: b)
            return .real(rest != 0 && (rest < 0) != (b < 0) ? rest + b : rest)
        }
    }

    static func power(_ base: SchemeValue, _ exponent: SchemeValue) throws -> SchemeValue {
        guard parts(base) != nil, case .int(let count) = exponent else { return .real(pow(try real(base, "expt"), try real(exponent, "expt"))) }
        guard abs(count) <= 100_000 else { throw tooLarge }
        var result = SchemeValue.int(1), square = base, rest = abs(count)
        while rest > 0 {
            if rest % 2 == 1 { result = try work(.multiply, result, square, "expt") }
            rest /= 2
            if rest > 0 { square = try work(.multiply, square, square, "expt") }
        }
        return count < 0 ? try work(.divide, .int(1), result, "expt") : result
    }

    static func root(_ value: SchemeValue) throws -> SchemeValue {
        if let exact = parts(value), exact.num >= 0 {
            func whole(_ square: Int128) -> Int128? {
                let near = Int128(Double(square).squareRoot().rounded())
                return [near - 1, near, near + 1].first { $0 >= 0 && $0.multipliedReportingOverflow(by: $0) == (square, false) }
            }
            if let top = whole(exact.num), let bottom = whole(exact.denom) { return try self.exact(top, bottom) }
        }
        let real = try real(value, "sqrt")
        guard real >= 0 else { throw SchemeError(key: "out-of-range", message: "The square root of a number below zero.") }
        return .real(real.squareRoot())
    }

    /// Every double is a fraction.
    static func toExact(_ value: SchemeValue) throws -> SchemeValue {
        guard case .real(let real) = value else {
            guard isNumber(value) else { throw SchemeError.wrongType("inexact->exact", value) }
            return value
        }
        guard real.isFinite else { throw SchemeError.wrongType("inexact->exact", value) }
        if real == real.rounded() {
            guard abs(real) < 1e37 else { throw tooLarge }
            return try exact(Int128(real))
        }
        var (top, bottom) = (real, Int128(1))
        while top != top.rounded() {
            guard bottom < Int128(1) << 120 else { throw tooLarge }
            (top, bottom) = (top * 2, bottom * 2)
        }
        return try exact(Int128(top), bottom)
    }

    /// Nil when it is a name and no number.
    static func parse(_ word: String, base: Int = 10) -> SchemeValue? {
        var word = Substring(word), base = base, makes: Bool?
        while word.hasPrefix("#"), word.count > 2 {
            switch word[word.index(after: word.startIndex)] {
            case "x": base = 16
            case "b": base = 2
            case "o": base = 8
            case "d": base = 10
            case "e": makes = true
            case "i": makes = false
            default: return nil
            }
            word = word.dropFirst(2)
        }
        guard let found = number(word, base) else { return nil }
        guard let makes else { return found }
        return makes ? try? toExact(found) : (try? real(found, "")).map { .real($0) }
    }

    private static func number(_ word: Substring, _ base: Int) -> SchemeValue? {
        guard let first = word.unicodeScalars.first, first.isASCII, ("0"..."9").contains(first) || "+-.".unicodeScalars.contains(first) || base == 16 else { return nil }
        if ["+inf.0": Double.infinity, "-inf.0": -Double.infinity, "+nan.0": Double.nan][String(word)] != nil {
            return .real(word.hasPrefix("+n") ? .nan : word.hasPrefix("-") ? -.infinity : .infinity)
        }
        if let whole = Int(word, radix: base) { return .int(whole) }
        if let whole = Int128(word, radix: base) { return try? exact(whole) }
        let halves = word.split(separator: "/", omittingEmptySubsequences: false)
        if halves.count == 2, let top = Int128(halves[0], radix: base), let bottom = Int128(halves[1], radix: base), bottom != 0, !halves[1].hasPrefix("+"), !halves[1].hasPrefix("-") {
            return try? exact(top, bottom)
        }
        guard base == 10, word.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.eE".contains($0)) }), word.contains(where: \.isNumber), let real = Double(word) else { return nil }
        return .real(real)
    }

    static func text(_ value: SchemeValue, base: Int) -> String {
        guard base != 10, let exact = parts(value) else { return value.displayed }
        return String(exact.num, radix: base) + (exact.denom == 1 ? "" : "/" + String(exact.denom, radix: base))
    }
}
