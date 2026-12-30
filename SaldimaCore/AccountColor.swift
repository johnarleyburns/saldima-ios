// SPDX-License-Identifier: AGPL-3.0-only

/// The color that somebody gave an account.
public struct AccountColor: Codable, Hashable, Sendable {
    public let red: UInt8, green: UInt8, blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) { (self.red, self.green, self.blue) = (red, green, blue) }

    /// Each from 0 to 1.
    public init(redPart: Double, greenPart: Double, bluePart: Double) {
        func byte(_ part: Double) -> UInt8 { UInt8((min(max(part, 0), 1) * 255).rounded()) }
        self.init(red: byte(redPart), green: byte(greenPart), blue: byte(bluePart))
    }

    /// To start choosing from.
    public static let usual = AccountColor(red: 53, green: 132, blue: 228)

    /// As a GnuCash file has it: "rgb(224,27,36)", or "#ed3636" or "#ededd3d36363" from older ones. Nil for "Not Set" and anything unknown.
    public init?(_ text: String) {
        let text = text.trimmingWhitespace().lowercased()
        if text.hasPrefix("#") {
            let digits = Array(text.dropFirst())
            guard [3, 6, 12].contains(digits.count) else { return nil }
            let width = digits.count / 3
            let parts = (0..<3).compactMap { part in
                // Two digits of each say enough.
                UInt8(width == 1 ? String(repeating: digits[part], count: 2) : String(digits[part * width..<part * width + 2]), radix: 16)
            }
            guard parts.count == 3 else { return nil }
            self.init(red: parts[0], green: parts[1], blue: parts[2])
        } else if text.hasPrefix("rgb"), let start = text.firstIndex(of: "("), text.hasSuffix(")") {
            let parts = text[text.index(after: start)...].dropLast().split(separator: ",").prefix(3).compactMap { UInt8(String($0).trimmingWhitespace()) }
            guard parts.count == 3 else { return nil }
            self.init(red: parts[0], green: parts[1], blue: parts[2])
        } else {
            return nil
        }
    }

    /// As GnuCash writes it.
    public var text: String { "rgb(\(red),\(green),\(blue))" }
}

extension String {
    fileprivate func trimmingWhitespace() -> String { String(drop { $0.isWhitespace }.reversed().drop { $0.isWhitespace }.reversed()) }
}
