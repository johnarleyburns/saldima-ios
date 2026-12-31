// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook

/// Where each German bank answers, by its number. The list comes with the registration and is not in the source: the TestFlight
/// build brings it, see `scripts/german-banks.py`. Without it, the address has to be typed.
public struct GermanBankList: Equatable, Sendable {
    public struct Bank: Equatable, Sendable {
        public let name: String
        public let address: String
    }

    private let banks: [String: Bank]

    public init() { banks = [:] }

    /// The addresses, a line each, an empty line, and then for each bank its number, the place of its address and its name.
    public init(_ data: Data) {
        let parts = (BookText.xml(of: data) ?? "").components(separatedBy: "\n\n")
        guard parts.count == 2 else { banks = [:]; return }
        let addresses = parts[0].components(separatedBy: "\n")
        banks = Dictionary(parts[1].split(separator: "\n").compactMap { line in
            let cells = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard cells.count == 3, let place = Int(cells[1]), addresses.indices.contains(place), addresses[place].hasPrefix("https://") else { return nil }
            return (cells[0], Bank(name: cells[2], address: addresses[place]))
        }, uniquingKeysWith: { one, _ in one })
    }

    public var isEmpty: Bool { banks.isEmpty }

    public subscript(number: String) -> Bank? { banks[number.filter(\.isNumber)] }
}
