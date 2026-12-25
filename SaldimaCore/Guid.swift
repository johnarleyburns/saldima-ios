// SPDX-License-Identifier: AGPL-3.0-only

/// A GnuCash GUID: exactly 32 lowercase hexadecimal characters, kept as the 16
/// bytes they stand for. A large book holds a million of them.
public struct Guid: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    private let high: UInt64
    private let low: UInt64

    public init?(_ rawValue: String) {
        var rawValue = rawValue
        guard let guid = rawValue.withUTF8({ Guid(utf8: $0) }) else { return nil }
        self = guid
    }

    public init?(utf8 text: UnsafeBufferPointer<UInt8>) {
        guard text.count == 32 else { return nil }
        var halves: (UInt64, UInt64) = (0, 0)
        for (index, byte) in text.enumerated() {
            let digit: UInt8
            switch byte {
            case 48...57: digit = byte - 48
            case 97...102: digit = byte - 87
            default: return nil
            }
            if index < 16 { halves.0 = halves.0 << 4 | UInt64(digit) } else { halves.1 = halves.1 << 4 | UInt64(digit) }
        }
        (high, low) = halves
    }

    public var rawValue: String {
        String(unsafeUninitializedCapacity: 32) { text in
            for index in 0..<32 {
                let half = index < 16 ? high : low
                let digit = UInt8(truncatingIfNeeded: half >> (60 - 4 * UInt64(index % 16))) & 15
                text[index] = digit < 10 ? digit + 48 : digit + 87
            }
            return 32
        }
    }

    /// The same order as the text.
    public static func < (left: Guid, right: Guid) -> Bool {
        (left.high, left.low) < (right.high, right.low)
    }

    public var description: String { rawValue }

    /// Travels as the bare text, which is how the server writes it.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let guid = Guid(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not an id")
        }
        self = guid
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
