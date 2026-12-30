// SPDX-License-Identifier: AGPL-3.0-only

/// Finds which amounts make up what is missing to a balance, as GnuCash's "Auto-clear" does.
/// Only an answer that is the only one is any good: with two, nobody knows which.
public enum AutoClear {
    public enum Answer: Equatable, Sendable {
        /// Places in the list.
        case only([Int])
        case none
        case several
        /// There are too many combinations to try them all.
        case tooMany
    }

    public static func find(_ amounts: [Int64], sum wanted: Int64, limit: Int = 500_000) -> Answer {
        /// How a sum was reached the first time, and whether there is another way.
        struct Way {
            let last: Int
            let before: Int64
            var isOnly: Bool
        }
        // Nothing at all adds up to zero, so every other way to it is a second one.
        var ways: [Int64: Way] = [0: Way(last: -1, before: 0, isOnly: true)]
        for (place, amount) in amounts.enumerated() {
            var new: [(sum: Int64, way: Way)] = []
            new.reserveCapacity(ways.count)
            for (sum, way) in ways {
                let (next, isTooLarge) = sum.addingReportingOverflow(amount)
                if !isTooLarge { new.append((next, Way(last: place, before: sum, isOnly: way.isOnly))) }
            }
            for (sum, way) in new {
                if ways[sum] == nil { ways[sum] = way } else { ways[sum]?.isOnly = false }
            }
            guard ways.count <= limit else { return .tooMany }
        }
        guard let end = ways[wanted] else { return .none }
        guard end.isOnly else { return .several }
        var found: [Int] = [], way = end
        while way.last >= 0, let before = ways[way.before] {
            found.append(way.last)
            way = before
        }
        return .only(found.reversed())
    }
}
