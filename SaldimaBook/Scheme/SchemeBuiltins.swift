// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The procedures of the language that never call anything they are given.
enum SchemeBuiltins {
    static func add(to machine: SchemeMachine) {
        numbers(machine)
        lists(machine)
        texts(machine)
        others(machine)
        control(machine)
    }

    // MARK: What a value has to be

    static func int(_ value: SchemeValue, _ name: String) throws -> Int {
        if case .int(let whole) = value { return whole }
        if case .real(let real) = value, real == real.rounded(), let whole = Int(exactly: real) { return whole }
        throw SchemeError.wrongType(name, value)
    }

    static func string(_ value: SchemeValue, _ name: String) throws -> SchemeString {
        guard case .string(let string) = value else { throw SchemeError.wrongType(name, value) }
        return string
    }

    static func symbol(_ value: SchemeValue, _ name: String) throws -> SchemeSymbol {
        guard case .symbol(let symbol) = value else { throw SchemeError.wrongType(name, value) }
        return symbol.plain
    }

    static func pair(_ value: SchemeValue, _ name: String) throws -> SchemePair {
        guard case .pair(let pair) = value else { throw SchemeError.wrongType(name, value) }
        return pair
    }

    static func array(_ value: SchemeValue, _ name: String) throws -> [SchemeValue] {
        guard let array = value.array else { throw SchemeError.wrongType(name, value) }
        return array
    }

    private static func character(_ value: SchemeValue, _ name: String) throws -> Unicode.Scalar {
        guard case .character(let one) = value else { throw SchemeError.wrongType(name, value) }
        return one
    }

    private static func vector(_ value: SchemeValue, _ name: String) throws -> SchemeVector {
        guard case .vector(let vector) = value else { throw SchemeError.wrongType(name, value) }
        return vector
    }

    private static func table(_ value: SchemeValue, _ name: String) throws -> SchemeTable {
        guard case .table(let table) = value else { throw SchemeError.wrongType(name, value) }
        return table
    }

    private static func whole(_ text: some Sequence<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: text)
        return String(view)
    }

    // MARK: Numbers

    private static func numbers(_ machine: SchemeMachine) {
        typealias Numbers = SchemeNumbers
        for (name, operation, start) in [("+", Numbers.Operation.add, 0), ("*", .multiply, 1)] {
            machine.define(name, 0, nil) { values, _ in
                guard let first = values.first else { return .int(start) }
                guard Numbers.isNumber(first) else { throw SchemeError.wrongType(name, first) }
                return try values.dropFirst().reduce(first) { try Numbers.work(operation, $0, $1, name) }
            }
        }
        for (name, operation, start) in [("-", Numbers.Operation.subtract, 0), ("/", .divide, 1)] {
            machine.define(name, 1, nil) { values, _ in
                if values.count == 1 { return try Numbers.work(operation, .int(start), values[0], name) }
                return try values.dropFirst().reduce(values[0]) { try Numbers.work(operation, $0, $1, name) }
            }
        }
        let tests: [(String, (Int) -> Bool)] = [("=", { $0 == 0 }), ("<", { $0 < 0 }), (">", { $0 > 0 }), ("<=", { $0 <= 0 }), (">=", { $0 >= 0 })]
        for (name, test) in tests {
            machine.define(name, 0, nil) { values, _ in
                for (left, right) in zip(values, values.dropFirst()) {
                    guard let order = try Numbers.compare(left, right, name), test(order) else { return .bool(false) }
                }
                if values.count == 1, !Numbers.isNumber(values[0]) { throw SchemeError.wrongType(name, values[0]) }
                return .bool(true)
            }
        }
        for (name, isMost) in [("max", true), ("min", false)] {
            machine.define(name, 1, nil) { values, _ in
                var best = values[0], isReal = false
                for value in values {
                    if case .real = value { isReal = true }
                    if let order = try Numbers.compare(value, best, name), isMost ? order > 0 : order < 0 { best = value }
                }
                return isReal ? .real(try Numbers.real(best, name)) : best
            }
        }
        for (names, division) in [(["quotient", "truncate-quotient"], Numbers.Division.quotient), (["remainder", "truncate-remainder"], .remainder), (["modulo", "floor-remainder"], .modulo)] {
            for name in names { machine.define(name, 2, 2) { values, _ in try Numbers.divide(values[0], values[1], division, name) } }
        }
        machine.define("floor-quotient", 2, 2) { values, _ in
            try Numbers.round(Numbers.work(.divide, values[0], values[1], "floor-quotient"), .down, "floor-quotient")
        }
        for (name, rounding) in [("round", Numbers.Rounding.nearest), ("floor", .down), ("ceiling", .up), ("truncate", .toZero)] {
            machine.define(name, 1, 1) { values, _ in try Numbers.round(values[0], rounding, name) }
        }
        for name in ["abs", "magnitude"] {
            machine.define(name, 1, 1) { values, _ in
                guard let order = try Numbers.compare(values[0], .int(0), name), order < 0 else { return values[0] }
                return try Numbers.work(.subtract, .int(0), values[0], name)
            }
        }
        for name in ["exact->inexact", "inexact"] { machine.define(name, 1, 1) { values, _ in .real(try Numbers.real(values[0], name)) } }
        for name in ["inexact->exact", "exact"] { machine.define(name, 1, 1) { values, _ in try Numbers.toExact(values[0]) } }
        machine.define("numerator", 1, 1) { values, _ in
            guard let exact = Numbers.parts(values[0]) else { return .real(try Numbers.real(Numbers.exact(Numbers.parts(Numbers.toExact(values[0]))?.num ?? 0), "numerator")) }
            return try Numbers.exact(exact.num)
        }
        machine.define("denominator", 1, 1) { values, _ in
            guard let exact = Numbers.parts(values[0]) else { return .real(try Numbers.real(Numbers.exact(Numbers.parts(Numbers.toExact(values[0]))?.denom ?? 1), "denominator")) }
            return try Numbers.exact(exact.denom)
        }
        machine.define("gcd", 0, nil) { values, _ in
            .int(try values.reduce(0) { left, right in
                var (a, b) = (abs(left), abs(try int(right, "gcd")))
                while b != 0 { (a, b) = (b, a % b) }
                return a
            })
        }
        machine.define("lcm", 0, nil) { values, _ in
            try values.reduce(.int(1)) { left, right in
                var (a, b) = (abs(try int(left, "lcm")), abs(try int(right, "lcm")))
                guard a != 0, b != 0 else { return .int(0) }
                let product = try Numbers.work(.multiply, .int(a), .int(b), "lcm")
                while b != 0 { (a, b) = (b, a % b) }
                return try Numbers.divide(product, .int(a), .quotient, "lcm")
            }
        }
        machine.define("expt", 2, 2) { values, _ in try Numbers.power(values[0], values[1]) }
        machine.define("sqrt", 1, 1) { values, _ in try Numbers.root(values[0]) }
        machine.define("exact-integer-sqrt", 1, 1) { values, _ in
            let number = try int(values[0], "exact-integer-sqrt")
            guard number >= 0 else { throw SchemeError.range("exact-integer-sqrt", values[0]) }
            var root = Int(Double(number).squareRoot())
            while root * root > number { root -= 1 }
            while (root + 1) * (root + 1) <= number { root += 1 }
            return .values([.int(root), .int(number - root * root)])
        }
        let functions: [(String, (Double) -> Double)] = [("exp", exp), ("sin", sin), ("cos", cos), ("tan", tan), ("asin", asin), ("acos", acos), ("log10", log10)]
        for (name, function) in functions { machine.define(name, 1, 1) { values, _ in .real(function(try Numbers.real(values[0], name))) } }
        machine.define("log", 1, 2) { values, _ in
            let value = log(try Numbers.real(values[0], "log"))
            return .real(values.count > 1 ? value / log(try Numbers.real(values[1], "log")) : value)
        }
        machine.define("atan", 1, 2) { values, _ in
            let value = try Numbers.real(values[0], "atan")
            return .real(values.count > 1 ? atan2(value, try Numbers.real(values[1], "atan")) : atan(value))
        }
        machine.define("square", 1, 1) { values, _ in try Numbers.work(.multiply, values[0], values[0], "square") }
        machine.define("1+", 1, 1) { values, _ in try Numbers.work(.add, values[0], .int(1), "1+") }
        machine.define("1-", 1, 1) { values, _ in try Numbers.work(.subtract, values[0], .int(1), "1-") }
        for name in ["number?", "complex?", "real?"] { machine.define(name, 1, 1) { values, _ in .bool(Numbers.isNumber(values[0])) } }
        machine.define("rational?", 1, 1) { values, _ in
            if case .real(let real) = values[0] { return .bool(real.isFinite) }
            return .bool(Numbers.isNumber(values[0]))
        }
        machine.define("integer?", 1, 1) { values, _ in .bool(Numbers.isWhole(values[0])) }
        machine.define("exact-integer?", 1, 1) { values, _ in .bool(Numbers.parts(values[0])?.denom == 1) }
        machine.define("exact?", 1, 1) { values, _ in
            guard Numbers.isNumber(values[0]) else { throw SchemeError.wrongType("exact?", values[0]) }
            return .bool(Numbers.parts(values[0]) != nil)
        }
        machine.define("inexact?", 1, 1) { values, _ in
            guard Numbers.isNumber(values[0]) else { throw SchemeError.wrongType("inexact?", values[0]) }
            return .bool(Numbers.parts(values[0]) == nil)
        }
        machine.define("nan?", 1, 1) { values, _ in .bool(try Numbers.real(values[0], "nan?").isNaN) }
        machine.define("inf?", 1, 1) { values, _ in .bool(try Numbers.real(values[0], "inf?").isInfinite) }
        machine.define("zero?", 1, 1) { values, _ in .bool(try Numbers.compare(values[0], .int(0), "zero?") == 0) }
        machine.define("positive?", 1, 1) { values, _ in .bool(try Numbers.compare(values[0], .int(0), "positive?").map { $0 > 0 } ?? false) }
        machine.define("negative?", 1, 1) { values, _ in .bool(try Numbers.compare(values[0], .int(0), "negative?").map { $0 < 0 } ?? false) }
        for (name, rest) in [("even?", 0), ("odd?", 1)] {
            machine.define(name, 1, 1) { values, _ in .bool(try Numbers.compare(Numbers.divide(values[0], .int(2), .modulo, name), .int(rest), name) == 0) }
        }
        machine.define("number->string", 1, 2) { values, _ in
            guard Numbers.isNumber(values[0]) else { throw SchemeError.wrongType("number->string", values[0]) }
            let base = values.count > 1 ? try int(values[1], "number->string") : 10
            guard (2...36).contains(base) else { throw SchemeError.range("number->string", values[1]) }
            return .text(Numbers.text(values[0], base: base))
        }
        machine.define("string->number", 1, 2) { values, _ in
            let base = values.count > 1 ? try int(values[1], "string->number") : 10
            guard (2...36).contains(base) else { throw SchemeError.range("string->number", values[1]) }
            return Numbers.parse(try string(values[0], "string->number").text, base: base) ?? .bool(false)
        }
        machine.define("lognot", 1, 1) { values, _ in .int(~(try int(values[0], "lognot"))) }
        for (name, work) in [("logand", { $0 & $1 }), ("logior", { $0 | $1 }), ("logxor", { $0 ^ $1 })] as [(String, (Int, Int) -> Int)] {
            machine.define(name, 0, nil) { values, _ in
                guard let first = values.first else { return .int(name == "logand" ? -1 : 0) }
                return .int(try values.dropFirst().reduce(int(first, name)) { work($0, try int($1, name)) })
            }
        }
    }

    // MARK: Pairs and lists

    private static func lists(_ machine: SchemeMachine) {
        machine.define("cons", 2, 2) { values, _ in .pair(SchemePair(values[0], values[1])) }
        machine.define("cons*", 1, nil) { values, _ in .list(values.dropLast(), end: values[values.count - 1]) }
        machine.define("list", 0, nil) { values, _ in .list(values) }
        machine.define("make-list", 1, 2) { values, _ in
            let count = try int(values[0], "make-list")
            guard (0...10_000_000).contains(count) else { throw SchemeError.range("make-list", values[0]) }
            return .list(Array(repeating: values.count > 1 ? values[1] : .unspecified, count: count))
        }
        // car, cdr, cadr and the others.
        for length in 1...4 {
            for pattern in 0..<(1 << length) {
                let path = (0..<length).map { pattern >> $0 & 1 == 0 }, name = "c" + path.reversed().map { $0 ? "a" : "d" }.joined() + "r"
                machine.define(name, 1, 1) { values, _ in
                    var value = values[0]
                    for isCar in path {
                        guard case .pair(let pair) = value else { throw SchemeError.wrongType(name, values[0]) }
                        value = isCar ? pair.car : pair.cdr
                    }
                    return value
                }
            }
        }
        machine.define("set-car!", 2, 2) { values, _ in
            try pair(values[0], "set-car!").car = values[1]
            return .unspecified
        }
        machine.define("set-cdr!", 2, 2) { values, _ in
            try pair(values[0], "set-cdr!").cdr = values[1]
            return .unspecified
        }
        for (place, name) in ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"].enumerated() {
            machine.define(name, 1, 1) { values, _ in try item(values[0], place, name).car }
        }
        machine.define("list-ref", 2, 2) { values, _ in try item(values[0], int(values[1], "list-ref"), "list-ref").car }
        for name in ["list-tail", "drop", "list-cdr-ref"] {
            machine.define(name, 2, 2) { values, _ in
                var rest = values[0]
                let count = try int(values[1], name)
                guard count >= 0 else { throw SchemeError.range(name, values[1]) }
                for _ in 0..<count { rest = try pair(rest, name).cdr }
                return rest
            }
        }
        for name in ["take", "list-head", "take!"] {
            machine.define(name, 2, 2) { values, _ in
                var rest = values[0], found: [SchemeValue] = []
                let count = try int(values[1], name)
                guard count >= 0 else { throw SchemeError.range(name, values[1]) }
                for _ in 0..<count {
                    let one = try pair(rest, name)
                    found.append(one.car)
                    rest = one.cdr
                }
                return .list(found)
            }
        }
        for (name, takes) in [("take-right", true), ("drop-right", false), ("drop-right!", false)] {
            machine.define(name, 2, 2) { values, _ in
                let all = try array(values[0], name), count = try int(values[1], name)
                guard (0...all.count).contains(count) else { throw SchemeError.range(name, values[1]) }
                return .list(takes ? all.suffix(count) : all.dropLast(count))
            }
        }
        machine.define("list-set!", 3, 3) { values, _ in
            try item(values[0], int(values[1], "list-set!"), "list-set!").car = values[2]
            return values[2]
        }
        machine.define("last", 1, 1) { values, _ in
            var place = try pair(values[0], "last")
            while case .pair(let next) = place.cdr { place = next }
            return place.car
        }
        machine.define("last-pair", 1, 1) { values, _ in
            guard case .pair(var place) = values[0] else { return values[0] }
            while case .pair(let next) = place.cdr { place = next }
            return .pair(place)
        }
        for name in ["length", "length+"] { machine.define(name, 1, 1) { values, _ in .int(try array(values[0], name).count) } }
        for name in ["append", "append!"] {
            machine.define(name, 0, nil) { values, _ in
                guard let last = values.last else { return .null }
                return try values.dropLast().reversed().reduce(last) { .list(try array($1, name), end: $0) }
            }
        }
        machine.define("concatenate", 1, 1) { values, _ in
            let all = try array(values[0], "concatenate")
            guard let last = all.last else { return .null }
            return try all.dropLast().reversed().reduce(last) { .list(try array($1, "concatenate"), end: $0) }
        }
        for name in ["reverse", "reverse!"] { machine.define(name, 1, 1) { values, _ in .list(Array(try array(values[0], name).reversed())) } }
        for name in ["append-reverse", "append-reverse!"] {
            machine.define(name, 2, 2) { values, _ in .list(Array(try array(values[0], name).reversed()), end: values[1]) }
        }
        machine.define("list-copy", 1, 1) { values, _ in .list(try array(values[0], "list-copy")) }
        machine.define("iota", 1, 3) { values, _ in
            let count = try int(values[0], "iota")
            guard (0...10_000_000).contains(count) else { throw SchemeError.range("iota", values[0]) }
            let start = values.count > 1 ? values[1] : .int(0), step = values.count > 2 ? values[2] : .int(1)
            return .list(try (0..<count).map { try SchemeNumbers.work(.add, start, SchemeNumbers.work(.multiply, .int($0), step, "iota"), "iota") })
        }
        machine.define("zip", 1, nil) { values, _ in
            let all = try values.map { try array($0, "zip") }
            return .list((0..<(all.map(\.count).min() ?? 0)).map { place in .list(all.map { $0[place] }) })
        }
        for (names, kind) in [(["memq", "memv"], SchemeTable.Kind.eqv), (["%member"], .equal)] {
            for name in names {
                machine.define(name, 2, 2) { values, _ in
                    var rest = values[1]
                    while case .pair(let one) = rest {
                        if one.car.isSame(values[0], kind) { return rest }
                        rest = one.cdr
                    }
                    return .bool(false)
                }
            }
        }
        func known(_ key: SchemeValue, _ list: SchemeValue, _ kind: SchemeTable.Kind) -> SchemePair? {
            var rest = list
            while case .pair(let one) = rest {
                if case .pair(let entry) = one.car, entry.car.isSame(key, kind) { return entry }
                rest = one.cdr
            }
            return nil
        }
        for (prefix, kind) in [("assq", SchemeTable.Kind.eqv), ("assv", .eqv), ("assoc", .equal)] {
            machine.define(prefix == "assoc" ? "%assoc" : prefix, 2, 2) { values, _ in known(values[0], values[1], kind).map { .pair($0) } ?? .bool(false) }
            // The list comes first in these.
            machine.define(prefix + "-ref", 2, 2) { values, _ in known(values[1], values[0], kind)?.cdr ?? .bool(false) }
            machine.define(prefix + "-set!", 3, 3) { values, _ in
                if let there = known(values[1], values[0], kind) {
                    there.cdr = values[2]
                    return values[0]
                }
                return .pair(SchemePair(.pair(SchemePair(values[1], values[2])), values[0]))
            }
            machine.define(prefix + "-remove!", 2, 2) { values, _ in
                .list(try array(values[0], prefix + "-remove!").filter { one in
                    if case .pair(let entry) = one { return !entry.car.isSame(values[1], kind) }
                    return true
                })
            }
        }
        machine.define("acons", 3, 3) { values, _ in .pair(SchemePair(.pair(SchemePair(values[0], values[1])), values[2])) }
        for (name, kind) in [("delq", SchemeTable.Kind.eqv), ("delv", .eqv), ("delq!", .eqv)] {
            machine.define(name, 2, 2) { values, _ in .list(try array(values[1], name).filter { !$0.isSame(values[0], kind) }) }
        }
        machine.define("%all-pairs?", 1, 1) { values, _ in
            .bool(try array(values[0], "map").allSatisfy { if case .pair = $0 { true } else { false } })
        }
        machine.define("%cars", 1, 1) { values, _ in .list(try array(values[0], "map").map { try pair($0, "map").car }) }
        machine.define("%cdrs", 1, 1) { values, _ in .list(try array(values[0], "map").map { try pair($0, "map").cdr }) }
    }

    private static func item(_ list: SchemeValue, _ place: Int, _ name: String) throws -> SchemePair {
        guard place >= 0 else { throw SchemeError.range(name, .int(place)) }
        var rest = list
        for _ in 0..<place { rest = try pair(rest, name).cdr }
        return try pair(rest, name)
    }

    // MARK: Texts and characters

    private static func texts(_ machine: SchemeMachine) {
        /// From one place to another, which may both be left out.
        func part(_ values: [SchemeValue], _ name: String, from place: Int = 1) throws -> [Unicode.Scalar] {
            let all = Array(try string(values[0], name).text.unicodeScalars)
            let start = values.count > place ? try int(values[place], name) : 0, end = values.count > place + 1 ? try int(values[place + 1], name) : all.count
            guard start >= 0, start <= end, end <= all.count else { throw SchemeError.range(name, values[min(place, values.count - 1)]) }
            return Array(all[start..<end])
        }
        machine.define("string-length", 1, 1) { values, _ in .int(try string(values[0], "string-length").text.unicodeScalars.count) }
        machine.define("string-ref", 2, 2) { values, _ in
            let all = try string(values[0], "string-ref").text.unicodeScalars, place = try int(values[1], "string-ref")
            guard place >= 0, let index = all.index(all.startIndex, offsetBy: place, limitedBy: all.endIndex), index < all.endIndex else { throw SchemeError.range("string-ref", values[1]) }
            return .character(all[index])
        }
        machine.define("string-set!", 3, 3) { values, _ in
            let whole = try string(values[0], "string-set!"), place = try int(values[1], "string-set!")
            var all = Array(whole.text.unicodeScalars)
            guard all.indices.contains(place) else { throw SchemeError.range("string-set!", values[1]) }
            all[place] = try character(values[2], "string-set!")
            whole.text = self.whole(all)
            return .unspecified
        }
        for name in ["substring", "string-copy", "substring/shared", "substring/copy", "substring/read-only"] {
            machine.define(name, name == "string-copy" ? 1 : 2, 3) { values, _ in .text(whole(try part(values, name))) }
        }
        for name in ["string-append", "string-append/shared"] {
            machine.define(name, 0, nil) { values, _ in .text(try values.map { try string($0, name).text }.joined()) }
        }
        for name in ["string-concatenate", "string-concatenate/shared"] {
            machine.define(name, 1, 1) { values, _ in .text(try array(values[0], name).map { try string($0, name).text }.joined()) }
        }
        machine.define("string", 0, nil) { values, _ in .text(whole(try values.map { try character($0, "string") })) }
        machine.define("make-string", 1, 2) { values, _ in
            let count = try int(values[0], "make-string")
            guard (0...10_000_000).contains(count) else { throw SchemeError.range("make-string", values[0]) }
            return .text(whole(Array(repeating: values.count > 1 ? try character(values[1], "make-string") : " ", count: count)))
        }
        machine.define("string->list", 1, 3) { values, _ in .list(try part(values, "string->list").map { .character($0) }) }
        machine.define("list->string", 1, 1) { values, _ in .text(whole(try array(values[0], "list->string").map { try character($0, "list->string") })) }
        machine.define("string-join", 1, 3) { values, _ in
            let parts = try array(values[0], "string-join").map { try string($0, "string-join").text }, between = values.count > 1 ? try string(values[1], "string-join").text : " "
            let grammar = values.count > 2 ? try symbol(values[2], "string-join").name : "infix"
            let joined = parts.joined(separator: between)
            return .text(parts.isEmpty ? "" : grammar == "suffix" ? joined + between : grammar == "prefix" ? between + joined : joined)
        }
        machine.define("string-null?", 1, 1) { values, _ in .bool(try string(values[0], "string-null?").text.isEmpty) }
        machine.define("string-reverse", 1, 1) { values, _ in .text(whole(try string(values[0], "string-reverse").text.unicodeScalars.reversed())) }
        for name in ["string-upcase", "string-upcase!"] { machine.define(name, 1, 1) { values, _ in .text(try string(values[0], name).text.uppercased()) } }
        for name in ["string-downcase", "string-downcase!"] { machine.define(name, 1, 1) { values, _ in .text(try string(values[0], name).text.lowercased()) } }
        for name in ["string-titlecase", "string-capitalize"] {
            machine.define(name, 1, 1) { values, _ in
                var isInside = false
                return .text(try string(values[0], name).text.map { one in
                    defer { isInside = one.isLetter }
                    return isInside ? one.lowercased() : one.uppercased()
                }.joined())
            }
        }
        func scalars(_ value: SchemeValue, _ name: String) throws -> [Unicode.Scalar] {
            let text = try string(value, name).text
            return Array((name.contains("-ci") ? text.lowercased() : text).unicodeScalars)
        }
        func search(_ text: [Unicode.Scalar], _ part: [Unicode.Scalar], from start: Int = 0) -> Int? {
            guard start >= 0, text.count - part.count >= start else { return nil }
            return (start...(text.count - part.count)).first { text[$0..<($0 + part.count)].elementsEqual(part) }
        }
        for name in ["string-contains", "string-contains-ci"] {
            machine.define(name, 2, 4) { values, _ in
                let start = values.count > 2 ? try int(values[2], name) : 0
                guard let place = search(try scalars(values[0], name), try scalars(values[1], name), from: start) else { return .bool(false) }
                return .int(place)
            }
        }
        for (name, isStart) in [("string-prefix?", true), ("string-suffix?", false), ("string-prefix-ci?", true), ("string-suffix-ci?", false)] {
            machine.define(name, 2, 2) { values, _ in
                let part = try scalars(values[0], name), all = try scalars(values[1], name)
                return .bool(isStart ? all.starts(with: part) : (all.count >= part.count && Array(all[(all.count - part.count)...]) == part))
            }
        }
        for name in ["string-replace-substring", "gnc:string-replace-substring"] {
            machine.define(name, 3, 3) { values, _ in
                let part = try string(values[1], name).text
                return .text(part.isEmpty ? try string(values[0], name).text : try string(values[0], name).text.replacing(part, with: try string(values[2], name).text))
            }
        }
        for (name, isLeft) in [("string-pad", true), ("string-pad-left", true), ("string-pad-right", false)] {
            machine.define(name, 2, 3) { values, _ in
                let all = Array(try string(values[0], name).text.unicodeScalars), wanted = try int(values[1], name), fill = values.count > 2 ? try character(values[2], name) : " "
                guard (0...10_000_000).contains(wanted) else { throw SchemeError.range(name, values[1]) }
                let room = Array(repeating: fill, count: max(0, wanted - all.count))
                let kept: [Unicode.Scalar] = all.count <= wanted ? all : isLeft ? Array(all[(all.count - wanted)...]) : Array(all[..<wanted])
                return .text(whole(isLeft ? room + kept : kept + room))
            }
        }
        let orders: [(String, (Int) -> Bool)] = [("=?", { $0 == 0 }), ("<?", { $0 < 0 }), (">?", { $0 > 0 }), ("<=?", { $0 <= 0 }), (">=?", { $0 >= 0 })]
        func compare(_ a: String, _ b: String) -> Int {
            a.unicodeScalars.elementsEqual(b.unicodeScalars) ? 0 : a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars) ? -1 : 1
        }
        for (end, test) in orders {
            for isLoose in [false, true] {
                let ending = (isLoose ? "-ci" : "") + end
                machine.define("string" + ending, 0, nil) { values, _ in
                    let texts = try values.map { isLoose ? try string($0, "string" + ending).text.lowercased() : try string($0, "string" + ending).text }
                    return .bool(zip(texts, texts.dropFirst()).allSatisfy { test(compare($0, $1)) })
                }
                machine.define("char" + ending, 0, nil) { values, _ in
                    let texts = try values.map { one in
                        let text = String(Character(try character(one, "char" + ending)))
                        return isLoose ? text.lowercased() : text
                    }
                    return .bool(zip(texts, texts.dropFirst()).allSatisfy { test(compare($0, $1)) })
                }
            }
        }
        for (name, test) in [("string-locale<?", { $0 < 0 }), ("string-locale>?", { $0 > 0 }), ("string-locale=?", { $0 == 0 })] as [(String, (Int) -> Bool)] {
            machine.define(name, 2, 3) { values, _ in
                .bool(test(try string(values[0], name).text.localizedStandardCompare(try string(values[1], name).text).rawValue))
            }
        }
        let kinds: [(String, (Unicode.Scalar) -> Bool)] = [
            ("char-alphabetic?", { $0.properties.isAlphabetic }), ("char-numeric?", { $0.properties.numericType != nil }), ("char-whitespace?", { $0.properties.isWhitespace }),
            ("char-upper-case?", { $0.properties.isUppercase }), ("char-lower-case?", { $0.properties.isLowercase }),
        ]
        for (name, test) in kinds { machine.define(name, 1, 1) { values, _ in .bool(test(try character(values[0], name))) } }
        for (name, set) in [("letter", 0), ("digit", 1), ("whitespace", 2), ("upper-case", 3), ("lower-case", 4)] { machine.define("char-set:" + name, .symbol(machine.symbols["%" + kinds[set].0])) }
        machine.define("char-set", 0, nil) { values, _ in .list(values) }
        machine.define("string->char-set", 1, 1) { values, _ in .list(try string(values[0], "string->char-set").text.unicodeScalars.map { .character($0) }) }
        machine.define("char-set-contains?", 2, 2) { values, _ in
            let one = try character(values[1], "char-set-contains?")
            if case .symbol(let name) = values[0], let kind = kinds.first(where: { "%" + $0.0 == name.name }) { return .bool(kind.1(one)) }
            return .bool(try array(values[0], "char-set-contains?").contains { $0.isEqv(values[1]) })
        }
        machine.define("char-upcase", 1, 1) { values, _ in .character(try character(values[0], "char-upcase").properties.uppercaseMapping.unicodeScalars.first ?? " ") }
        machine.define("char-downcase", 1, 1) { values, _ in .character(try character(values[0], "char-downcase").properties.lowercaseMapping.unicodeScalars.first ?? " ") }
        machine.define("char->integer", 1, 1) { values, _ in .int(Int(try character(values[0], "char->integer").value)) }
        machine.define("integer->char", 1, 1) { values, _ in
            guard let one = UInt32(exactly: try int(values[0], "integer->char")).flatMap(Unicode.Scalar.init) else { throw SchemeError.range("integer->char", values[0]) }
            return .character(one)
        }
        machine.define("symbol->string", 1, 1) { values, _ in .text(try symbol(values[0], "symbol->string").name) }
        for name in ["string->symbol", "intern"] { machine.define(name, 1, 1) { values, machine in .symbol(machine.symbols[try string(values[0], name).text]) } }
        machine.define("symbol-append", 0, nil) { values, machine in .symbol(machine.symbols[try values.map { try symbol($0, "symbol-append").name }.joined()]) }
        for name in ["gensym", "make-symbol"] { machine.define(name, 0, 1) { _, machine in .symbol(machine.symbols.fresh()) } }
        machine.define("symbol->keyword", 1, 1) { values, _ in .keyword(try symbol(values[0], "symbol->keyword").name) }
        machine.define("keyword->symbol", 1, 1) { values, machine in
            guard case .keyword(let name) = values[0] else { throw SchemeError.wrongType("keyword->symbol", values[0]) }
            return .symbol(machine.symbols[name])
        }
        // Writing.
        func out(_ values: [SchemeValue], _ place: Int, _ machine: SchemeMachine, _ text: String) throws {
            var port = machine.port
            if values.count > place, case .port(let other) = values[place] { port = other }
            guard port.text.utf8.count + text.utf8.count < 50_000_000 else { throw SchemeError(key: "too-long", message: "It writes too much, and was stopped.", isFinal: true) }
            port.text += text
        }
        machine.define("display", 1, 2) { values, machine in
            try out(values, 1, machine, values[0].displayed)
            return .unspecified
        }
        for name in ["write", "write-shared", "write-simple"] {
            machine.define(name, 1, 2) { values, machine in
                try out(values, 1, machine, values[0].written)
                return .unspecified
            }
        }
        machine.define("write-line", 1, 2) { values, machine in
            try out(values, 1, machine, values[0].written + "\n")
            return .unspecified
        }
        for name in ["write-string", "write-char"] {
            machine.define(name, 1, 2) { values, machine in
                try out(values, 1, machine, values[0].displayed)
                return .unspecified
            }
        }
        machine.define("newline", 0, 1) { values, machine in
            try out(values, 0, machine, "\n")
            return .unspecified
        }
        machine.define("force-output", 0, 1) { _, _ in .unspecified }
        machine.define("%eof", 0, 0) { _, _ in .eof }
        machine.define("open-output-string", 0, 0) { _, _ in .port(SchemePort()) }
        machine.define("get-output-string", 1, 1) { values, _ in
            guard case .port(let port) = values[0] else { throw SchemeError.wrongType("get-output-string", values[0]) }
            return .text(port.text)
        }
        for name in ["current-output-port", "current-error-port", "current-warning-port"] { machine.define(name, 0, 0) { _, machine in .port(machine.port) } }
        for name in ["format", "simple-format"] {
            machine.define(name, 1, nil) { values, machine in
                // (format "…") without saying where to is a text too.
                if case .string(let pattern) = values[0] { return .text(try format(pattern.text, Array(values.dropFirst()))) }
                guard values.count > 1 else { throw SchemeError.wrongType(name, values[0]) }
                let text = try format(string(values[1], name).text, Array(values.dropFirst(2)))
                if case .bool(false) = values[0] { return .text(text) }
                try out(values, 0, machine, text)
                return .unspecified
            }
        }
        machine.define("object->string", 1, 2) { values, _ in .text(values[0].written) }
    }

    /// ~a, ~s, ~d, ~f, ~% and what is most often between the mark and the letter.
    static func format(_ pattern: String, _ values: [SchemeValue]) throws -> String {
        var out = "", rest = values[...], text = pattern[...]
        func next() throws -> SchemeValue {
            guard let one = rest.popFirst() else { throw SchemeError(key: "misc-error", message: "format: too few values for \(pattern)") }
            return one
        }
        while let one = text.popFirst() {
            guard one == "~" else {
                out.append(one)
                continue
            }
            var before = "", letter: Character = "~"
            while let two = text.popFirst() {
                letter = two
                if two.isLetter || "%~&\n".contains(two) { break }
                before.append(two)
            }
            let numbers = before.split(separator: ",", omittingEmptySubsequences: false).map { Int($0.filter { $0.isNumber || $0 == "-" }) }
            func pad(_ word: String, isLeft: Bool) -> String {
                let room = String(repeating: " ", count: max(0, (numbers.first.flatMap(\.self) ?? 0) - word.count))
                return isLeft ? room + word : word + room
            }
            switch letter {
            case "%", "&": out += "\n"
            case "~": out += "~"
            case "\n": text = text.drop { $0.isWhitespace }
            case "a", "A", "y", "Y": out += pad(try next().displayed, isLeft: before.contains("@"))
            case "s", "S": out += pad(try next().written, isLeft: before.contains("@"))
            case "d", "D": out += pad(try next().displayed, isLeft: true)
            case "b", "B": out += SchemeNumbers.text(try next(), base: 2)
            case "o", "O": out += SchemeNumbers.text(try next(), base: 8)
            case "x", "X": out += SchemeNumbers.text(try next(), base: 16)
            case "f", "F", "$":
                let value = try next(), real = try SchemeNumbers.real(value, "format")
                let places = letter == "$" ? 2 : numbers.count > 1 ? numbers[1] : nil
                out += pad(places.map { String(format: "%.\($0)f", real) } ?? SchemeValue.text(of: real), isLeft: true)
            default: throw SchemeError(key: "misc-error", message: "format: ~\(letter) is not known")
            }
        }
        return out
    }

    // MARK: Everything else

    private static func others(_ machine: SchemeMachine) {
        let kinds: [(String, (SchemeValue) -> Bool)] = [
            ("null?", { if case .null = $0 { true } else { false } }), ("pair?", { if case .pair = $0 { true } else { false } }), ("list?", { $0.array != nil }),
            ("symbol?", { if case .symbol = $0 { true } else { false } }), ("string?", { if case .string = $0 { true } else { false } }), ("char?", { if case .character = $0 { true } else { false } }),
            ("boolean?", { if case .bool = $0 { true } else { false } }), ("procedure?", \.isProcedure), ("vector?", { if case .vector = $0 { true } else { false } }),
            ("keyword?", { if case .keyword = $0 { true } else { false } }), ("hash-table?", { if case .table = $0 { true } else { false } }), ("promise?", { if case .promise = $0 { true } else { false } }),
            ("eof-object?", { if case .eof = $0 { true } else { false } }), ("record?", { if case .record = $0 { true } else { false } }),
            ("unspecified?", { if case .unspecified = $0 { true } else { false } }),
        ]
        for (name, test) in kinds { machine.define(name, 1, 1) { values, _ in .bool(test(values[0])) } }
        machine.define("not", 1, 1) { values, _ in .bool(!values[0].isTrue) }
        for name in ["eq?", "eqv?"] { machine.define(name, 0, nil) { values, _ in .bool(zip(values, values.dropFirst()).allSatisfy { $0.isEqv($1) }) } }
        machine.define("equal?", 0, nil) { values, _ in .bool(zip(values, values.dropFirst()).allSatisfy { $0.isEqual($1) }) }
        machine.define("*unspecified*", .unspecified)
        // Vectors.
        machine.define("vector", 0, nil) { values, _ in .vector(SchemeVector(values)) }
        machine.define("make-vector", 1, 2) { values, _ in
            let count = try int(values[0], "make-vector")
            guard (0...10_000_000).contains(count) else { throw SchemeError.range("make-vector", values[0]) }
            return .vector(SchemeVector(Array(repeating: values.count > 1 ? values[1] : .unspecified, count: count)))
        }
        machine.define("vector-length", 1, 1) { values, _ in .int(try vector(values[0], "vector-length").items.count) }
        machine.define("vector-ref", 2, 2) { values, _ in
            let items = try vector(values[0], "vector-ref").items, place = try int(values[1], "vector-ref")
            guard items.indices.contains(place) else { throw SchemeError.range("vector-ref", values[1]) }
            return items[place]
        }
        machine.define("vector-set!", 3, 3) { values, _ in
            let whole = try vector(values[0], "vector-set!"), place = try int(values[1], "vector-set!")
            guard whole.items.indices.contains(place) else { throw SchemeError.range("vector-set!", values[1]) }
            whole.items[place] = values[2]
            return .unspecified
        }
        func part(_ values: [SchemeValue], _ name: String) throws -> [SchemeValue] {
            let all = try vector(values[0], name).items, start = values.count > 1 ? try int(values[1], name) : 0, end = values.count > 2 ? try int(values[2], name) : all.count
            guard start >= 0, start <= end, end <= all.count else { throw SchemeError.range(name, values[1]) }
            return Array(all[start..<end])
        }
        machine.define("vector->list", 1, 3) { values, _ in .list(try part(values, "vector->list")) }
        for name in ["vector-copy", "subvector"] { machine.define(name, 1, 3) { values, _ in .vector(SchemeVector(try part(values, name))) } }
        machine.define("list->vector", 1, 1) { values, _ in .vector(SchemeVector(try array(values[0], "list->vector"))) }
        machine.define("vector-append", 0, nil) { values, _ in .vector(SchemeVector(try values.flatMap { try vector($0, "vector-append").items })) }
        machine.define("vector-fill!", 2, 2) { values, _ in
            let whole = try vector(values[0], "vector-fill!")
            whole.items = Array(repeating: values[1], count: whole.items.count)
            return .unspecified
        }
        // Tables.
        for name in ["make-hash-table", "make-weak-key-hash-table", "make-weak-value-hash-table"] { machine.define(name, 0, nil) { _, _ in .table(SchemeTable()) } }
        for (prefix, kind) in [("hash", SchemeTable.Kind.equal), ("hashq", .eqv), ("hashv", .eqv)] {
            machine.define(prefix + "-ref", 2, 3) { values, _ in try table(values[0], prefix + "-ref").find(values[1], kind) ?? (values.count > 2 ? values[2] : .bool(false)) }
            machine.define(prefix + "-set!", 3, 3) { values, _ in
                try table(values[0], prefix + "-set!").set(values[1], values[2], kind)
                return values[2]
            }
            machine.define(prefix + "-remove!", 2, 2) { values, _ in
                try table(values[0], prefix + "-remove!").remove(values[1], kind)
                return .unspecified
            }
            machine.define(prefix + "-get-handle", 2, 2) { values, _ in try table(values[0], prefix + "-get-handle").handle(values[1], kind).map(SchemeValue.pair) ?? .bool(false) }
            machine.define(prefix + "-create-handle!", 3, 3) { values, _ in
                let table = try table(values[0], prefix + "-create-handle!")
                if table.handle(values[1], kind) == nil { table.set(values[1], values[2], kind) }
                return table.handle(values[1], kind).map(SchemeValue.pair) ?? .bool(false)
            }
        }
        machine.define("hash-table-ref/default", 3, 3) { values, _ in try table(values[0], "hash-table-ref/default").find(values[1], .equal) ?? values[2] }
        machine.define("hash-table-set!", 3, 3) { values, _ in
            try table(values[0], "hash-table-set!").set(values[1], values[2], .equal)
            return .unspecified
        }
        machine.define("hash-table-delete!", 2, 2) { values, _ in
            try table(values[0], "hash-table-delete!").remove(values[1], .equal)
            return .unspecified
        }
        machine.define("hash-table-exists?", 2, 2) { values, _ in .bool(try table(values[0], "hash-table-exists?").find(values[1], .equal) != nil) }
        for name in ["hash-table-size", "hash-table-count"] { machine.define(name, 1, 1) { values, _ in .int(try table(values[0], name).count) } }
        machine.define("hash-clear!", 1, 1) { values, _ in
            try table(values[0], "hash-clear!").clear()
            return .unspecified
        }
        machine.define("%table->list", 1, 1) { values, _ in .list(try table(values[0], "hash-table").all.map { .pair(SchemePair($0.key, $0.value)) }) }
        // Records.
        func type(_ value: SchemeValue) throws -> SchemeRecordType {
            guard case .recordType(let type) = value else { throw SchemeError.wrongType("record", value) }
            return type
        }
        machine.define("%make-record-type", 2, 2) { values, _ in
            let name = values[0].displayed
            return .recordType(SchemeRecordType(name.hasPrefix("<") && name.hasSuffix(">") ? String(name.dropFirst().dropLast()) : name, try array(values[1], "record").map(\.displayed)))
        }
        machine.define("%record-maker", 2, 2) { values, _ in
            let type = try type(values[0]), places = try array(values[1], "record").map { one -> Int in
                guard let place = type.fields.firstIndex(of: one.displayed) else { throw SchemeError.wrongType("define-record-type", one) }
                return place
            }
            return .builtin(SchemeBuiltin("make-" + type.name, places.count, places.count, .plain { given, _ in
                var fields = Array(repeating: SchemeValue.bool(false), count: type.fields.count)
                for (place, value) in zip(places, given) { fields[place] = value }
                return .record(SchemeRecord(type, fields))
            }))
        }
        machine.define("%record-test", 1, 1) { values, _ in
            let type = try type(values[0])
            return .builtin(SchemeBuiltin(type.name + "?", 1, 1, .plain { given, _ in
                if case .record(let record) = given[0] { return .bool(record.type === type) }
                return .bool(false)
            }))
        }
        for (name, isWriter) in [("%record-reader", false), ("%record-writer", true)] {
            machine.define(name, 2, 2) { values, _ in
                let type = try type(values[0]), field = values[1].displayed, title = type.name + "-" + field
                guard let place = type.fields.firstIndex(of: field) else { throw SchemeError.wrongType("define-record-type", values[1]) }
                return .builtin(SchemeBuiltin(title, isWriter ? 2 : 1, isWriter ? 2 : 1, .plain { given, _ in
                    guard case .record(let record) = given[0], record.type === type else { throw SchemeError.wrongType(title, given[0]) }
                    if isWriter { record.values[place] = given[1] }
                    return isWriter ? .unspecified : record.values[place]
                }))
            }
        }
        // Mistakes.
        machine.define("%condition?", 1, 1) { values, _ in
            if case .record(let record) = values[0] { return .bool(record.type === SchemeMachine.conditions) }
            return .bool(false)
        }
        machine.define("%make-condition", 2, 2) { values, _ in .record(SchemeRecord(SchemeMachine.conditions, values)) }
        for (place, name) in ["%condition-key", "%condition-args"].enumerated() {
            machine.define(name, 1, 1) { values, _ in
                guard case .record(let record) = values[0], record.type === SchemeMachine.conditions else { throw SchemeError.wrongType(name, values[0]) }
                return record.values[place]
            }
        }
        machine.define("%fail", 1, 1) { values, _ in throw failure(values[0]) }
        // Parameters.
        machine.define("%parameter-value", 1, 1) { values, _ in try parameter(values[0]).value }
        machine.define("%parameter-set!", 2, 2) { values, _ in
            try parameter(values[0]).value = values[1]
            return .unspecified
        }
        machine.define("%parameter-converter", 1, 1) { values, _ in try parameter(values[0]).converter ?? .bool(false) }
    }

    private static func parameter(_ value: SchemeValue) throws -> SchemeParameter {
        guard case .parameter(let parameter) = value else { throw SchemeError.wrongType("parameterize", value) }
        return parameter
    }

    /// Nobody caught it.
    private static func failure(_ value: SchemeValue) -> SchemeError {
        guard case .record(let record) = value, record.type === SchemeMachine.conditions, let args = record.values[1].array else {
            return .init(key: "misc-error", message: value.written)
        }
        let key = record.values[0].displayed
        guard args.count >= 3, case .string(let message) = args[1] else { return .init(key: key, message: ([key] + args.map(\.written)).joined(separator: " ")) }
        let values = args[2].array ?? []
        let text = message.text.contains("~") ? (try? format(message.text, values)) ?? message.text : ([message.text] + values.map(\.written)).joined(separator: " ")
        return .init(key: key, message: text)
    }

    // MARK: What goes on with something else

    private static func control(_ machine: SchemeMachine) {
        machine.define(tail: "apply", 1, nil) { values, _ in
            guard values.count > 1 else { return .apply(values[0], []) }
            return .apply(values[0], values.dropFirst().dropLast() + (try array(values[values.count - 1], "apply")))
        }
        machine.define("values", 0, nil) { values, _ in values.count == 1 ? values[0] : .values(values) }
        machine.define(tail: "call-with-values", 2, 2) { values, machine in
            machine.push(.values(values[1]))
            return .apply(values[0], [])
        }
        machine.define(tail: "%call/cc", 1, 1) { values, machine in .apply(values[0], [.continuation(machine.copyFrames())]) }
        machine.define("%winders", 0, 0) { _, machine in machine.winders }
        machine.define("%set-winders!", 1, 1) { values, machine in
            machine.winders = values[0]
            return .unspecified
        }
        machine.define("%handlers", 0, 0) { _, machine in machine.handlers }
        machine.define(tail: "%with-handlers", 2, 2) { values, machine in
            machine.push(.handlers(machine.handlers))
            machine.handlers = values[0]
            return .apply(values[1], [])
        }
        machine.define(tail: "%with-port", 2, 2) { values, machine in
            guard case .port(let port) = values[0] else { throw SchemeError.wrongType("with-output-to-string", values[0]) }
            machine.push(.port(machine.port))
            machine.port = port
            return .apply(values[1], [])
        }
        machine.define("%make-promise", 1, 1) { values, _ in .promise(SchemePromise(values[0], isKnown: false)) }
        machine.define("make-promise", 1, 1) { values, _ in .promise(SchemePromise(values[0], isKnown: true)) }
        machine.define(tail: "%force", 1, 1) { values, machine in
            guard case .promise(let promise) = values[0] else { return .value(values[0]) }
            if promise.isKnown { return .value(promise.content) }
            machine.push(.promise(promise))
            return .apply(promise.content, [])
        }
        machine.define(tail: "%make-parameter", 2, 2) { values, _ in .value(.parameter(SchemeParameter(values[0], values[1].isTrue ? values[1] : nil))) }
        machine.define(tail: "eval", 1, 2) { values, machine in .eval(try machine.compiler.compileTop(values[0]), nil) }
        machine.define("interaction-environment", 0, 0) { _, _ in .unspecified }
        machine.define("current-module", 0, 0) { _, _ in .unspecified }
        machine.define("macroexpand", 1, 1) { values, _ in values[0] }
    }
}
