// SPDX-License-Identifier: AGPL-3.0-only

/// The number of a bank account in the euro payments area, checked the way ISO 13616 says.
public struct Iban: Equatable, Hashable, Sendable {
    /// Without spaces, in capitals.
    public let text: String

    /// How long it is in each country that takes part in SEPA.
    private static let lengths = [
        "AD": 24, "AL": 28, "AT": 20, "BE": 16, "BG": 22, "CH": 21, "CY": 28, "CZ": 24, "DE": 22, "DK": 18, "EE": 20, "ES": 24, "FI": 18, "FR": 27, "GB": 22,
        "GI": 23, "GR": 27, "HR": 21, "HU": 28, "IE": 22, "IS": 26, "IT": 27, "LI": 21, "LT": 20, "LU": 20, "LV": 21, "MC": 27, "MD": 24, "ME": 22, "MK": 19,
        "MT": 31, "NL": 18, "NO": 15, "PL": 28, "PT": 25, "RO": 24, "RS": 22, "SE": 24, "SI": 19, "SK": 24, "SM": 27, "VA": 22,
    ]

    /// Nil when a digit is wrong or missing, or when the country takes no euro transfers.
    public init?(_ typed: String) {
        let text = typed.filter { !$0.isWhitespace && $0 != "-" }.uppercased()
        guard text.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) || ("0"..."9").contains($0) }), Self.lengths[String(text.prefix(2))] == text.count else { return nil }
        var rest = 0
        for letter in (text.dropFirst(4) + text.prefix(4)).unicodeScalars {
            // A is 10 and Z is 35.
            let value = Int(letter.value) - (letter.value < 65 ? 48 : 55)
            rest = (rest * (value > 9 ? 100 : 10) + value) % 97
        }
        guard rest == 1 else { return nil }
        self.text = text
    }

    /// In groups of four, as it is printed.
    public var grouped: String {
        var out = ""
        for (place, letter) in text.enumerated() {
            if place > 0, place.isMultiple(of: 4) { out.append(" ") }
            out.append(letter)
        }
        return out
    }
}
