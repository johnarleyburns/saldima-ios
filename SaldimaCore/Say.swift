// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A text for people, written in English with whatever goes into it: `"\(count: pages) pages"`.
/// Its key in the catalog of translations is "%lld pages", as SwiftUI would name it.
public struct Phrase: ExpressibleByStringInterpolation, Equatable, Sendable {
    public enum Value: Equatable, Sendable {
        case text(String)
        case number(Int)
    }

    public let key: String
    public let values: [Value]

    public init(stringLiteral text: String) {
        (key, values) = (text, [])
    }

    public init(stringInterpolation parts: StringInterpolation) {
        (key, values) = (parts.key, parts.values)
    }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var values: [Value] = []

        public init(literalCapacity: Int, interpolationCount: Int) {}

        public mutating func appendLiteral(_ text: String) { key += text.replacing("%", with: "%%") }

        public mutating func appendInterpolation(_ text: String) {
            key += "%@"
            values.append(.text(text))
        }

        public mutating func appendInterpolation(_ text: Substring) { appendInterpolation(String(text)) }

        /// A count, which some languages follow with other words for 2 than for 5.
        public mutating func appendInterpolation(count number: Int) {
            key += "%lld"
            values.append(.number(number))
        }
    }

    /// `format` is the key or its translation, which may turn the values round: "%2$@ %1$@".
    func filled(_ format: String) -> String {
        guard !values.isEmpty else { return format }
        #if canImport(Darwin)
        // Knows the plural forms that the catalog has for a number.
        return String(format: format, locale: .current, arguments: values.map { value -> any CVarArg in
            switch value {
            case .text(let text): text
            case .number(let number): number
            }
        })
        #else
        var result = "", next = 0, rest = format[...]
        while let mark = rest.firstIndex(of: "%") {
            result += rest[..<mark]
            rest = rest[rest.index(after: mark)...]
            if rest.first == "%" {
                result.append("%")
                rest = rest.dropFirst()
                continue
            }
            var place = next
            let digits = rest.prefix(while: \.isNumber)
            if let number = Int(digits), rest.dropFirst(digits.count).first == "$" {
                place = number - 1
                rest = rest.dropFirst(digits.count + 1)
            } else {
                next += 1
            }
            rest = rest.dropFirst(rest.hasPrefix("lld") ? 3 : 1)
            guard values.indices.contains(place) else { continue }
            switch values[place] {
            case .text(let text): result += text
            case .number(let number): result += String(number)
            }
        }
        return result + rest
        #endif
    }
}

/// The text in the language of the app. English when it has no translation, as in tests.
/// `about` tells apart what is one word only in English: `say("Open", about: "invoices")`.
public func say(_ phrase: Phrase, about: StaticString = "") -> String {
    #if canImport(Darwin)
    let key = about.utf8CodeUnitCount == 0 ? phrase.key : "\(phrase.key) (\(about))"
    return phrase.filled(Bundle.main.localizedString(forKey: key, value: phrase.key, table: nil))
    #else
    return phrase.filled(phrase.key)
    #endif
}
