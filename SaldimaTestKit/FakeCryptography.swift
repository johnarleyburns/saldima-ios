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

    public struct WrongSeal: Error {}

    /// Unreadable enough to see that something was sealed, and it notices a wrong
    /// key, a wrong binding or a changed byte.
    public func seal(_ data: Data, key: Data, binding: Data) -> Data {
        let hidden = Data(data.map { $0 ^ 0x5A })
        return sha256(hidden + key + binding) + hidden
    }

    public func open(_ sealed: Data, key: Data, binding: Data) throws -> Data {
        let hidden = Data(sealed.dropFirst(32))
        guard sealed.prefix(32) == sha256(hidden + key + binding) else { throw WrongSeal() }
        return Data(hidden.map { $0 ^ 0x5A })
    }

    public func hmacSHA256(_ data: Data, key: Data) -> Data { sha256(sha256(key) + sha256(data)) }

    /// Both halves count, so that a change of any one byte shows.
    private func proof(_ hidden: Data, _ key: Data, _ nonce: Data) -> Data {
        let whole = sha256(sha256(hidden) + key + nonce)
        return Data(zip(whole.prefix(16), whole.suffix(16)).map { $0 ^ $1 })
    }

    public func sealChaCha(_ data: Data, key: Data, nonce: Data) -> Data {
        let hidden = Data(data.map { $0 ^ 0x5A })
        return hidden + proof(hidden, key, nonce)
    }

    public func openChaCha(_ sealed: Data, key: Data, nonce: Data) throws -> Data {
        guard sealed.count >= 16 else { throw WrongSeal() }
        let hidden = Data(sealed.dropLast(16))
        guard sealed.suffix(16) == proof(hidden, key, nonce) else { throw WrongSeal() }
        return Data(hidden.map { $0 ^ 0x5A })
    }
}
