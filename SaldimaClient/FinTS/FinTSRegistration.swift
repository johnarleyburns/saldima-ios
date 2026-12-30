// SPDX-License-Identifier: AGPL-3.0-only

/// The number under which the Deutsche Kreditwirtschaft knows this app. It is not in the source: the TestFlight build brings it,
/// see `scripts/hide-registration.py`. Whoever builds the app from source needs a registration of their own.
public enum FinTSRegistration {
    /// Empty when the build has none.
    public static func number(from hidden: String) -> String {
        let key = Array("guru.parso.saldima".utf8), digits = Array(hidden.utf8)
        guard digits.count == 50 else { return "" }
        var number = ""
        for place in 0..<25 {
            guard let byte = UInt8(String(decoding: digits[(place * 2)..<(place * 2 + 2)], as: UTF8.self), radix: 16) else { return "" }
            let letter = byte ^ key[place % key.count] ^ UInt8(place * 7 & 0xFF)
            guard (48...57).contains(letter) || (65...90).contains(letter) else { return "" }
            number.append(Character(UnicodeScalar(letter)))
        }
        return number
    }
}
