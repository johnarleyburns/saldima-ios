// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// An amount exactly as the server wrote it: a decimal string with GnuCash's
/// own sign. The app shows it and sends it back, and never recalculates it.
public struct Amount: Codable, Hashable, Sendable {
    public let rawValue: String

    public init?(_ rawValue: String) {
        guard (try? Money.parseExact(rawValue)) != nil, !rawValue.hasPrefix("+") else { return nil }
        self.rawValue = rawValue
    }

    public init(from decoder: any Decoder) throws {
        self = try decodeText(from: decoder, as: "an amount", Self.init)
    }

    public func encode(to encoder: any Encoder) throws {
        try rawValue.encode(to: encoder)
    }
}

/// A calendar day, `YYYY-MM-DD`, with no time zone to get wrong.
public struct Day: Codable, Hashable, Comparable, Sendable {
    public let rawValue: String

    public init?(_ rawValue: String) {
        let parts = rawValue.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2],
              rawValue.utf8.allSatisfy({ (48...57).contains($0) || $0 == 45 }),
              let month = Int(parts[1]), (1...12).contains(month),
              let day = Int(parts[2]), (1...31).contains(day)
        else { return nil }
        self.rawValue = rawValue
    }

    public init(from decoder: any Decoder) throws {
        self = try decodeText(from: decoder, as: "a day", Self.init)
    }

    public func encode(to encoder: any Encoder) throws {
        try rawValue.encode(to: encoder)
    }

    public static func < (left: Day, right: Day) -> Bool {
        left.rawValue < right.rawValue
    }
}

/// A moment in UTC, as ISO 8601.
extension Day {
    /// How far apart two days are, whichever comes first.
    public func days(to other: Day) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func date(_ day: Day) -> Date? {
            let numbers = day.rawValue.split(separator: "-").compactMap { Int($0) }
            return calendar.date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2]))
        }
        guard let from = date(self), let to = date(other) else { return .max }
        return abs(calendar.dateComponents([.day], from: from, to: to).day ?? .max)
    }
}

public struct Instant: Codable, Hashable, Sendable {
    public let rawValue: String
    public let date: Date

    public init?(_ rawValue: String) {
        let parsed = (try? Date(rawValue, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(rawValue, strategy: Date.ISO8601FormatStyle()))
        guard let parsed else { return nil }
        self.rawValue = rawValue
        self.date = parsed
    }

    public init(from decoder: any Decoder) throws {
        self = try decodeText(from: decoder, as: "a time", Self.init)
    }

    public func encode(to encoder: any Encoder) throws {
        try rawValue.encode(to: encoder)
    }
}

private func decodeText<Value>(
    from decoder: any Decoder,
    as what: String,
    _ make: (String) -> Value?
) throws -> Value {
    let container = try decoder.singleValueContainer()
    guard let value = make(try container.decode(String.self)) else {
        // Never quote the text itself: errors can end up in a log.
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "not \(what)")
    }
    return value
}

/// A word the server may add to later. One new word must not make a whole
/// account unreadable, so it becomes `unknown`.
public protocol OpenWord: RawRepresentable, Codable, Hashable, Sendable where RawValue == String {
    static var unknown: Self { get }
}

extension OpenWord {
    public init(from decoder: any Decoder) throws {
        let word = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: word) ?? .unknown
    }
}
