// SPDX-License-Identifier: AGPL-3.0-only

/// What is written in a Scheme file, read but never run.
public indirect enum SchemeValue: Hashable, Sendable {
    case symbol(String), text(String), bool(Bool)
    /// As it stands there.
    case number(String)
    case list([SchemeValue])
    /// (a . b)
    case pair(SchemeValue, SchemeValue)

    public struct Trouble: Error, Equatable {}

    /// Every expression of a file, one after the other.
    public static func read(_ source: String) throws -> [SchemeValue] {
        var reader = Reader(source)
        var found: [SchemeValue] = []
        while try reader.skip() { found.append(try reader.value(0)) }
        return found
    }

    /// Without the ' before it.
    public var plain: SchemeValue {
        if case .list(let parts) = self, parts.count == 2, parts[0] == .symbol("quote") { return parts[1] }
        return self
    }

    /// As a file has it.
    public var written: String {
        switch self {
        case .symbol(let name): return name
        case .number(let digits): return digits
        case .bool(let value): return value ? "#t" : "#f"
        case .text(let words):
            var text = "\""
            for one in words.unicodeScalars {
                switch one {
                case "\"", "\\": text += "\\" + String(one)
                case "\n": text += "\\n"
                default: text.unicodeScalars.append(one)
                }
            }
            return text + "\""
        case .list(let parts):
            if parts.count == 2, parts[0] == .symbol("quote") { return "'" + parts[1].written }
            return "(" + parts.map(\.written).joined(separator: " ") + ")"
        case .pair(let first, let rest): return "(" + first.written + " . " + rest.written + ")"
        }
    }

    private struct Reader {
        private let bytes: [UInt8]
        private var place = 0

        init(_ source: String) { bytes = Array(source.utf8) }

        private static let ends = Set(" \t\r\n\u{0C}();\"'".utf8)

        /// Over blanks and comments. False at the end.
        mutating func skip() throws -> Bool {
            while place < bytes.count {
                switch bytes[place] {
                case UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\r"), UInt8(ascii: "\n"), 0x0C: place += 1
                case UInt8(ascii: ";"): while place < bytes.count, bytes[place] != UInt8(ascii: "\n") { place += 1 }
                case UInt8(ascii: "#") where place + 1 < bytes.count && bytes[place + 1] == UInt8(ascii: "|"):
                    var depth = 0
                    repeat {
                        guard place + 1 < bytes.count else { throw Trouble() }
                        let two = (bytes[place], bytes[place + 1])
                        if two == (UInt8(ascii: "#"), UInt8(ascii: "|")) { (depth, place) = (depth + 1, place + 2) } else if two == (UInt8(ascii: "|"), UInt8(ascii: "#")) {
                            (depth, place) = (depth - 1, place + 2)
                        } else { place += 1 }
                    } while depth > 0
                default: return true
                }
            }
            return false
        }

        mutating func value(_ depth: Int) throws -> SchemeValue {
            // Nobody writes this many, but a broken file may have them.
            guard depth < 200, try skip() else { throw Trouble() }
            switch bytes[place] {
            case UInt8(ascii: "("):
                place += 1
                var parts: [SchemeValue] = []
                while true {
                    guard try skip() else { throw Trouble() }
                    if bytes[place] == UInt8(ascii: ")") {
                        place += 1
                        return .list(parts)
                    }
                    if bytes[place] == UInt8(ascii: "."), !parts.isEmpty, place + 1 < bytes.count, Self.ends.contains(bytes[place + 1]) {
                        place += 1
                        let rest = try value(depth + 1)
                        guard try skip(), bytes[place] == UInt8(ascii: ")") else { throw Trouble() }
                        place += 1
                        // (a b . (c)) is (a b c).
                        if case .list(let more) = rest { return .list(parts + more) }
                        return parts.dropLast().reversed().reduce(.pair(parts[parts.count - 1], rest)) { .pair($1, $0) }
                    }
                    parts.append(try value(depth + 1))
                }
            case UInt8(ascii: ")"): throw Trouble()
            case UInt8(ascii: "'"):
                place += 1
                return .list([.symbol("quote"), try value(depth + 1)])
            case UInt8(ascii: "`"):
                place += 1
                return .list([.symbol("quasiquote"), try value(depth + 1)])
            case UInt8(ascii: ","):
                place += 1
                let splices = place < bytes.count && bytes[place] == UInt8(ascii: "@")
                if splices { place += 1 }
                return .list([.symbol(splices ? "unquote-splicing" : "unquote"), try value(depth + 1)])
            case UInt8(ascii: "\""): return .text(try text())
            default: return atom()
            }
        }

        private mutating func text() throws -> String {
            place += 1
            var found: [UInt8] = []
            while place < bytes.count, bytes[place] != UInt8(ascii: "\"") {
                if bytes[place] == UInt8(ascii: "\\") {
                    place += 1
                    guard place < bytes.count else { break }
                    switch bytes[place] {
                    case UInt8(ascii: "n"): found.append(UInt8(ascii: "\n"))
                    case UInt8(ascii: "t"): found.append(UInt8(ascii: "\t"))
                    case UInt8(ascii: "r"): found.append(UInt8(ascii: "\r"))
                    default: found.append(bytes[place])
                    }
                } else { found.append(bytes[place]) }
                place += 1
            }
            guard place < bytes.count else { throw Trouble() }
            place += 1
            return String(decoding: found, as: UTF8.self)
        }

        private mutating func atom() -> SchemeValue {
            let start = place
            // At least one, or a sign that nobody expects would never be passed.
            repeat { place += 1 } while place < bytes.count && !Self.ends.contains(bytes[place])
            let word = String(decoding: bytes[start..<place], as: UTF8.self)
            switch word {
            case "#t", "#true": return .bool(true)
            case "#f", "#false": return .bool(false)
            default:
                let digits = word.first == "-" || word.first == "+" ? word.dropFirst() : Substring(word)
                let isNumber = digits.contains(where: \.isNumber) && digits.allSatisfy { $0.isASCII && ($0.isNumber || $0 == "." || $0 == "/") }
                return isNumber ? .number(word) : .symbol(word)
            }
        }
    }
}
