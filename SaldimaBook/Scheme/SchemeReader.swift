// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Makes values out of the text of a file.
struct SchemeReader {
    private let text: [Unicode.Scalar]
    private var place = 0
    private let symbols: SchemeSymbols

    init(_ text: String, _ symbols: SchemeSymbols) {
        (self.text, self.symbols) = (Array(text.unicodeScalars), symbols)
        // The first line may say how to run it.
        if self.text.starts(with: ["#", "!"]) { while peek != nil, peek != "\n" { place += 1 } }
    }

    private var peek: Unicode.Scalar? { place < text.count ? text[place] : nil }

    /// For whoever has to find a mistake.
    var line: Int { text.prefix(place).count { $0 == "\n" } + 1 }

    private func trouble(_ message: String) -> SchemeError { .init(key: "read-error", message: "line \(line): \(message)") }

    /// Nil at the end.
    mutating func next() throws -> SchemeValue? {
        try skip()
        return peek == nil ? nil : try value(0)
    }

    private mutating func skip() throws {
        while let one = peek {
            if one.properties.isWhitespace {
                place += 1
            } else if one == ";" {
                while let one = peek, one != "\n" { place += 1 }
            } else if one == "#", place + 1 < text.count, text[place + 1] == "|" || text[place + 1] == "!" {
                let isNested = text[place + 1] == "|"
                var depth = 1
                place += 2
                while depth > 0 {
                    guard place + 1 < text.count else { throw trouble("a comment has no end") }
                    if isNested, text[place] == "#", text[place + 1] == "|" {
                        (depth, place) = (depth + 1, place + 2)
                    } else if text[place] == (isNested ? "|" : "!"), text[place + 1] == "#" {
                        (depth, place) = (depth - 1, place + 2)
                    } else {
                        place += 1
                    }
                }
            } else if one == "#", place + 1 < text.count, text[place + 1] == ";" {
                place += 2
                try skip()
                _ = try value(0)
            } else {
                return
            }
        }
    }

    private mutating func value(_ depth: Int) throws -> SchemeValue {
        guard depth < 1_000 else { throw trouble("too many parentheses inside each other") }
        try skip()
        guard let one = peek else { throw trouble("a parenthesis is missing at the end") }
        switch one {
        case "(", "[":
            place += 1
            return try list(one == "(" ? ")" : "]", depth)
        case ")", "]": throw trouble("one parenthesis too many")
        case "'": return try marked("quote", 1, depth)
        case "`": return try marked("quasiquote", 1, depth)
        case ",":
            return place + 1 < text.count && text[place + 1] == "@" ? try marked("unquote-splicing", 2, depth) : try marked("unquote", 1, depth)
        case "\"": return .text(try string())
        case "#": return try sharp(depth)
        default: return atom(word())
        }
    }

    private mutating func marked(_ name: String, _ length: Int, _ depth: Int) throws -> SchemeValue {
        place += length
        return .list(.symbol(symbols[name]), try value(depth + 1))
    }

    private mutating func list(_ end: Unicode.Scalar, _ depth: Int) throws -> SchemeValue {
        var items: [SchemeValue] = []
        while true {
            try skip()
            guard let one = peek else { throw trouble("a parenthesis is missing at the end") }
            if one == ")" || one == "]" {
                guard one == end else { throw trouble("a parenthesis of the wrong kind") }
                place += 1
                return .list(items)
            }
            if one == ".", !items.isEmpty, place + 1 < text.count, Self.ends(text[place + 1]) {
                place += 1
                let last = try value(depth + 1)
                try skip()
                guard peek == end else { throw trouble("more than one thing after a dot") }
                place += 1
                return .list(items, end: last)
            }
            items.append(try value(depth + 1))
        }
    }

    private static func ends(_ one: Unicode.Scalar) -> Bool { one.properties.isWhitespace || "()[]\";".unicodeScalars.contains(one) }

    private mutating func word() -> String {
        var found = String.UnicodeScalarView()
        while let one = peek, !Self.ends(one) {
            found.append(one)
            place += 1
        }
        return String(found)
    }

    private mutating func string() throws -> String {
        place += 1
        var found = String.UnicodeScalarView()
        while let one = peek {
            place += 1
            if one == "\"" { return String(found) }
            guard one == "\\" else {
                found.append(one)
                continue
            }
            guard let next = peek else { break }
            place += 1
            switch next {
            case "n": found.append("\n")
            case "t": found.append("\t")
            case "r": found.append("\r")
            case "0": found.append("\0")
            case "a": found.append("\u{7}")
            case "\n": while let one = peek, one == " " || one == "\t" { place += 1 }
            case "x", "u", "U":
                let size = next == "x" ? 2 : next == "u" ? 4 : 6
                var digits = ""
                while digits.count < size, let one = peek, one.properties.isASCIIHexDigit {
                    digits.unicodeScalars.append(one)
                    place += 1
                }
                guard let code = UInt32(digits, radix: 16).flatMap(Unicode.Scalar.init) else { throw trouble("an unknown character in a text") }
                found.append(code)
            default: found.append(next)
            }
        }
        throw trouble("a text has no end")
    }

    private mutating func sharp(_ depth: Int) throws -> SchemeValue {
        guard place + 1 < text.count else { throw trouble("nothing after #") }
        switch text[place + 1] {
        case "(":
            place += 2
            return .vector(SchemeVector(try list(")", depth).array ?? []))
        case "\\":
            place += 2
            guard let first = peek else { throw trouble("a character is missing") }
            place += 1
            let rest = Self.ends(first) ? "" : word()
            if rest.isEmpty { return .character(first) }
            let name = String(first) + rest
            if let known = SchemeValue.characterNames.first(where: { $0.value == name.lowercased() })?.key { return .character(known) }
            if ["linefeed", "nl"].contains(name) { return .character("\n") }
            if first == "x", let code = UInt32(rest, radix: 16).flatMap(Unicode.Scalar.init) { return .character(code) }
            throw trouble("an unknown character: \(name)")
        case ":":
            place += 2
            return .keyword(word())
        case "'", "`", ",": throw trouble("syntax objects are not supported")
        default:
            let word = word()
            switch word {
            case "#t", "#true": return .bool(true)
            case "#f", "#false": return .bool(false)
            // Written by old programs for an empty list.
            case "#nil": return .null
            default:
                if let number = SchemeNumbers.parse(word) { return number }
                throw trouble("not known: \(word)")
            }
        }
    }

    private func atom(_ word: String) -> SchemeValue { SchemeNumbers.parse(word) ?? .symbol(symbols[word]) }
}

/// Each name once, so that two are the same when they are one.
final class SchemeSymbols {
    private var known: [String: SchemeSymbol] = [:]
    private var count = 0

    subscript(_ name: String) -> SchemeSymbol {
        if let there = known[name] { return there }
        let new = SchemeSymbol(name)
        known[name] = new
        return new
    }

    /// One that nothing else is.
    func fresh(_ start: String = " g") -> SchemeSymbol {
        count += 1
        return SchemeSymbol("\(start)\(count)")
    }
}
