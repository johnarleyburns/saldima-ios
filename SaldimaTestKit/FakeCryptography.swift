// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization

import SaldimaCore

/// Predictable, and not secure: "random" bytes count up, and a hash is looked up
/// in a table of known answers, or else is the input's own bytes folded together.
public final class FakeCryptography: Cryptography {
    private let hashes: [Data: Data]
    private let next = Mutex<UInt8>(0)

    public init(hashes: [Data: Data] = [:]) {
        self.hashes = hashes
    }

    public func sha256(_ data: Data) -> Data {
        if let known = hashes[data] { return known }
        var folded = [UInt8](repeating: 0, count: 32)
        for (index, byte) in data.enumerated() { folded[index % 32] ^= byte }
        return Data(folded)
    }

    public func randomBytes(_ count: Int) -> Data {
        let first = next.withLock { value in
            defer { value &+= 1 }
            return value
        }
        return Data(repeating: first, count: count)
    }
}
