// SPDX-License-Identifier: AGPL-3.0-only

/// A GnuCash GUID: exactly 32 lowercase hexadecimal characters.
public struct Guid: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init?(_ rawValue: String) {
        guard rawValue.utf8.count == 32 else { return nil }
        let isLowercaseHex = rawValue.utf8.allSatisfy { byte in
            (48...57).contains(byte) || (97...102).contains(byte)
        }
        guard isLowercaseHex else { return nil }
        self.rawValue = rawValue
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
