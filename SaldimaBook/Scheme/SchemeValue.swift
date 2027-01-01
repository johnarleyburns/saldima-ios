// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Whatever a report file works with. The language is Scheme as Guile speaks it, written anew from what its manual
/// says and what the program answers. Nothing in here reaches a file, the network or the book by itself.
enum SchemeValue {
    case null
    case unspecified
    case eof
    case bool(Bool)
    case int(Int)
    /// Exact, but no `Int`: 1/3, or something very large. Kept apart, so that all other values stay small.
    indirect case exact(SchemeExact)
    case real(Double)
    case character(Unicode.Scalar)
    case string(SchemeString)
    case symbol(SchemeSymbol)
    /// #:key
    case keyword(String)
    case pair(SchemePair)
    case vector(SchemeVector)
    case table(SchemeTable)
    case builtin(SchemeBuiltin)
    case closure(SchemeClosure)
    case continuation(SchemeContinuation)
    case parameter(SchemeParameter)
    case promise(SchemePromise)
    case record(SchemeRecord)
    case recordType(SchemeRecordType)
    case port(SchemePort)
    /// More than one, or none at all.
    case values([SchemeValue])
    /// Something of the book or of a page, which only its own procedures know.
    case thing(SchemeThing)

    var isTrue: Bool { if case .bool(false) = self { false } else { true } }

    static func list(_ values: some BidirectionalCollection<SchemeValue>, end: SchemeValue = .null) -> SchemeValue {
        values.reversed().reduce(end) { .pair(SchemePair($1, $0)) }
    }

    static func list(_ values: SchemeValue...) -> SchemeValue { list(values) }
    static func text(_ text: String) -> SchemeValue { .string(SchemeString(text)) }

    /// Nil when it is no proper list.
    var array: [SchemeValue]? {
        var found: [SchemeValue] = [], rest = self
        while case .pair(let pair) = rest {
            found.append(pair.car)
            rest = pair.cdr
            // One that bites its tail has no end.
            if found.count > 10_000_000 { return nil }
        }
        if case .null = rest { return found }
        return nil
    }

    var isProcedure: Bool {
        switch self {
        case .builtin, .closure, .continuation, .parameter: true
        default: false
        }
    }
}

/// A number that is no `Int`. Reduced, with a denominator above zero.
struct SchemeExact: Equatable {
    let num: Int128
    let denom: Int128
}

final class SchemeString {
    var text: String
    init(_ text: String) { self.text = text }
}

final class SchemeSymbol: Hashable {
    let name: String
    /// What it stood for where a macro was written, so that a macro's own names never meet those around it.
    let origin: (symbol: SchemeSymbol, scope: SchemeScope?)?

    init(_ name: String, origin: (symbol: SchemeSymbol, scope: SchemeScope?)? = nil) { (self.name, self.origin) = (name, origin) }

    /// As it was written.
    var plain: SchemeSymbol { origin?.symbol.plain ?? self }

    static func == (left: SchemeSymbol, right: SchemeSymbol) -> Bool { left === right }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

final class SchemePair {
    var car: SchemeValue
    var cdr: SchemeValue

    init(_ car: SchemeValue, _ cdr: SchemeValue) { (self.car, self.cdr) = (car, cdr) }

    /// One after the other, because a long list would otherwise need as deep a stack.
    deinit {
        var rest = cdr
        cdr = .null
        while case .pair(var pair) = rest {
            rest = .null
            guard isKnownUniquelyReferenced(&pair) else { break }
            rest = pair.cdr
            pair.cdr = .null
        }
    }
}

final class SchemeVector {
    var items: [SchemeValue]
    init(_ items: [SchemeValue]) { self.items = items }
}

/// Keeps the order in which things came, so that the same report always looks the same.
final class SchemeTable {
    enum Kind { case eq, eqv, equal }

    private(set) var entries: [Int: [(pair: SchemePair, order: Int)]] = [:]
    private var next = 0
    private(set) var count = 0

    func find(_ key: SchemeValue, _ kind: Kind) -> SchemeValue? {
        handle(key, kind)?.cdr
    }

    /// The pair itself: who changes it changes the table.
    func handle(_ key: SchemeValue, _ kind: Kind) -> SchemePair? {
        entries[key.hash(kind)]?.first { $0.pair.car.isSame(key, kind) }?.pair
    }

    func set(_ key: SchemeValue, _ value: SchemeValue, _ kind: Kind) {
        if let pair = handle(key, kind) {
            pair.cdr = value
        } else {
            entries[key.hash(kind), default: []].append((SchemePair(key, value), next))
            next += 1
            count += 1
        }
    }

    func remove(_ key: SchemeValue, _ kind: Kind) {
        let hash = key.hash(kind)
        guard let place = entries[hash]?.firstIndex(where: { $0.pair.car.isSame(key, kind) }) else { return }
        entries[hash]?.remove(at: place)
        count -= 1
    }

    func clear() { (entries, count) = ([:], 0) }

    var all: [(key: SchemeValue, value: SchemeValue)] {
        entries.values.flatMap(\.self).sorted { $0.order < $1.order }.map { ($0.pair.car, $0.pair.cdr) }
    }
}

final class SchemeParameter {
    var value: SchemeValue
    let converter: SchemeValue?
    init(_ value: SchemeValue, _ converter: SchemeValue?) { (self.value, self.converter) = (value, converter) }
}

final class SchemePromise {
    /// A procedure of nothing until it is known.
    var content: SchemeValue
    var isKnown: Bool
    init(_ content: SchemeValue, isKnown: Bool) { (self.content, self.isKnown) = (content, isKnown) }
}

final class SchemeRecordType: Sendable {
    let name: String
    let fields: [String]
    init(_ name: String, _ fields: [String]) { (self.name, self.fields) = (name, fields) }
}

final class SchemeRecord {
    let type: SchemeRecordType
    var values: [SchemeValue]
    init(_ type: SchemeRecordType, _ values: [SchemeValue]) { (self.type, self.values) = (type, values) }
}

final class SchemePort {
    var text = ""
}

/// Made for whoever adds procedures of their own.
class SchemeThing {
    /// Between < and >.
    var name: String { "thing" }
    /// The same account may come from two questions.
    func isSame(_ other: SchemeThing) -> Bool { self === other }
    var hash: Int { ObjectIdentifier(self).hashValue }
}

final class SchemeBuiltin {
    enum Body {
        case plain(([SchemeValue], SchemeMachine) throws -> SchemeValue)
        /// Goes on with something else, such as calling what it was given.
        case tail(([SchemeValue], SchemeMachine) throws -> SchemeStep)
    }

    let name: String
    let least: Int
    /// Nil for any number.
    let most: Int?
    let body: Body

    init(_ name: String, _ least: Int, _ most: Int?, _ body: Body) { (self.name, self.least, self.most, self.body) = (name, least, most, body) }
}

final class SchemeClosure {
    let lambda: SchemeLambda
    let place: SchemePlace?
    init(_ lambda: SchemeLambda, _ place: SchemePlace?) { (self.lambda, self.place) = (lambda, place) }
}

final class SchemeContinuation {
    let frames: [SchemeFrame]
    let handlers: SchemeValue
    let port: SchemePort
    init(_ frames: [SchemeFrame], _ handlers: SchemeValue, _ port: SchemePort) { (self.frames, self.handlers, self.port) = (frames, handlers, port) }
}

/// Something went wrong in a file. A file can catch it, except when it has worked for too long.
struct SchemeError: Error {
    /// "wrong-type-arg"
    let key: String
    let message: String
    var isFinal = false

    static func wrongType(_ procedure: String, _ value: SchemeValue) -> SchemeError {
        .init(key: "wrong-type-arg", message: "\(procedure): wrong kind of value: \(value.written)")
    }

    static func range(_ procedure: String, _ value: SchemeValue) -> SchemeError {
        .init(key: "out-of-range", message: "\(procedure): out of range: \(value.written)")
    }
}

// MARK: Sameness

extension SchemeValue {
    func isSame(_ other: SchemeValue, _ kind: SchemeTable.Kind) -> Bool { kind == .equal ? isEqual(other) : isEqv(other) }

    /// eq? and eqv?, which Guile only tells apart for some numbers.
    func isEqv(_ other: SchemeValue) -> Bool {
        switch (self, other) {
        case (.null, .null), (.unspecified, .unspecified), (.eof, .eof): true
        case (.bool(let a), .bool(let b)): a == b
        case (.int(let a), .int(let b)): a == b
        case (.exact(let a), .exact(let b)): a == b
        case (.real(let a), .real(let b)): a == b
        case (.character(let a), .character(let b)): a == b
        case (.string(let a), .string(let b)): a === b || (a.text.isEmpty && b.text.isEmpty)
        case (.symbol(let a), .symbol(let b)): a === b
        case (.keyword(let a), .keyword(let b)): a == b
        case (.pair(let a), .pair(let b)): a === b
        case (.vector(let a), .vector(let b)): a === b
        case (.table(let a), .table(let b)): a === b
        case (.builtin(let a), .builtin(let b)): a === b
        case (.closure(let a), .closure(let b)): a === b
        case (.continuation(let a), .continuation(let b)): a === b
        case (.parameter(let a), .parameter(let b)): a === b
        case (.promise(let a), .promise(let b)): a === b
        case (.record(let a), .record(let b)): a === b
        case (.recordType(let a), .recordType(let b)): a === b
        case (.port(let a), .port(let b)): a === b
        case (.thing(let a), .thing(let b)): a.isSame(b)
        default: false
        }
    }

    func isEqual(_ other: SchemeValue) -> Bool {
        var left = self, right = other
        while true {
            switch (left, right) {
            case (.pair(let a), .pair(let b)):
                if a === b { return true }
                guard a.car.isEqual(b.car) else { return false }
                (left, right) = (a.cdr, b.cdr)
            case (.string(let a), .string(let b)): return a.text.unicodeScalars.elementsEqual(b.text.unicodeScalars)
            case (.vector(let a), .vector(let b)): return a.items.count == b.items.count && zip(a.items, b.items).allSatisfy { $0.isEqual($1) }
            default: return left.isEqv(right)
            }
        }
    }

    func hash(_ kind: SchemeTable.Kind) -> Int {
        switch self {
        case .int(let value): value.hashValue
        case .real(let value): value.hashValue
        case .exact(let value): value.num.hashValue
        case .character(let value): value.hashValue
        case .symbol(let value): ObjectIdentifier(value).hashValue
        case .keyword(let value): value.hashValue
        case .string(let value): kind == .equal ? value.text.hashValue : value.text.isEmpty ? 0 : ObjectIdentifier(value).hashValue
        case .pair(let value): kind == .equal ? value.car.hash(kind) : ObjectIdentifier(value).hashValue
        case .vector(let value): kind == .equal ? value.items.count : ObjectIdentifier(value).hashValue
        case .thing(let value): value.hash
        case .bool(let value): value ? 1 : 2
        default: 3
        }
    }
}

// MARK: Writing

extension SchemeValue {
    /// As a file would have it: "text" in quotation marks.
    var written: String { print(true) }
    var displayed: String { print(false) }

    static let characterNames: [Unicode.Scalar: String] = [" ": "space", "\n": "newline", "\t": "tab", "\r": "return", "\0": "nul"]

    private func print(_ writes: Bool) -> String {
        var out = ""
        put(&out, writes, 0)
        return out
    }

    private func put(_ out: inout String, _ writes: Bool, _ depth: Int) {
        guard depth < 500, out.utf8.count < 5_000_000 else { return out += "..." }
        switch self {
        case .null: out += "()"
        case .unspecified: out += "#<unspecified>"
        case .eof: out += "#<eof>"
        case .bool(let value): out += value ? "#t" : "#f"
        case .int(let value): out += String(value)
        case .exact(let value): out += value.denom == 1 ? "\(value.num)" : "\(value.num)/\(value.denom)"
        case .real(let value): out += Self.text(of: value)
        case .character(let value): out += writes ? "#\\" + (Self.characterNames[value] ?? String(Character(value))) : String(Character(value))
        case .string(let value): out += writes ? Self.quoted(value.text) : value.text
        case .symbol(let value): out += value.plain.name
        case .keyword(let value): out += "#:" + value
        case .pair(let pair):
            out += "("
            pair.car.put(&out, writes, depth + 1)
            var rest = pair.cdr, count = 0
            while case .pair(let next) = rest, count < 1_000_000 {
                out += " "
                next.car.put(&out, writes, depth + 1)
                rest = next.cdr
                count += 1
            }
            if case .null = rest {} else {
                out += " . "
                rest.put(&out, writes, depth + 1)
            }
            out += ")"
        case .vector(let vector):
            out += "#("
            for (place, item) in vector.items.enumerated() {
                if place > 0 { out += " " }
                item.put(&out, writes, depth + 1)
            }
            out += ")"
        case .table(let table): out += "#<hash-table \(table.count)>"
        case .builtin(let value): out += "#<procedure \(value.name)>"
        case .closure(let value): out += "#<procedure \(value.lambda.name)>"
        case .continuation: out += "#<continuation>"
        case .parameter: out += "#<parameter>"
        case .promise: out += "#<promise>"
        case .record(let value):
            out += "#<\(value.type.name)"
            for (name, field) in zip(value.type.fields, value.values) {
                out += " \(name): "
                field.put(&out, true, depth + 1)
            }
            out += ">"
        case .recordType(let value): out += "#<record-type \(value.name)>"
        case .port: out += "#<port>"
        case .values(let values):
            for (place, value) in values.enumerated() {
                if place > 0 { out += " " }
                value.put(&out, writes, depth + 1)
            }
        case .thing(let value): out += "#<\(value.name)>"
        }
    }

    static func text(of value: Double) -> String {
        if value.isNaN { return "+nan.0" }
        if value.isInfinite { return value < 0 ? "-inf.0" : "+inf.0" }
        if value == 0 { return value.sign == .minus ? "-0.0" : "0.0" }
        // Its digits without zeros at either end, and how many of them stand before the point.
        let parts = String(abs(value)).split(separator: "e"), halves = parts[0].split(separator: "."), power = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let all = halves.joined(), first = all.prefix { $0 == "0" }.count
        var digits = String(all.dropFirst(first))
        while digits.last == "0" { digits.removeLast() }
        let place = halves[0].count - first + power, zeros = place - digits.count, sign = value < 0 ? "-" : ""
        if place > 0, place <= 7 || zeros <= 3 {
            if zeros >= 0 { return sign + digits + String(repeating: "0", count: zeros) + ".0" }
            return sign + digits.prefix(place) + "." + digits.dropFirst(place)
        }
        if place <= 0, place > -3 { return sign + "0." + String(repeating: "0", count: -place) + digits }
        return sign + digits.prefix(1) + "." + (digits.count > 1 ? digits.dropFirst() : "0") + "e\(place - 1)"
    }

    private static func quoted(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}
