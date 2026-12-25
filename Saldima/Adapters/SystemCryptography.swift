// SPDX-License-Identifier: AGPL-3.0-only
#if canImport(CryptoKit)
import CryptoKit
import Foundation

import SaldimaCore

struct SystemCryptography: Cryptography {
    func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    func randomBytes(_ count: Int) -> Data {
        // Apple's own secure generator, which cannot fail halfway.
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    func seal(_ data: Data, key: Data, binding: Data) throws -> Data {
        let box = try AES.GCM.seal(data, using: SymmetricKey(data: key), authenticating: binding)
        guard let combined = box.combined else { throw CryptoKitError.incorrectParameterSize }
        return combined
    }

    func open(_ sealed: Data, key: Data, binding: Data) throws -> Data {
        try AES.GCM.open(
            AES.GCM.SealedBox(combined: sealed), using: SymmetricKey(data: key), authenticating: binding)
    }

    func hmacSHA256(_ data: Data, key: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    func sealChaCha(_ data: Data, key: Data, nonce: Data) throws -> Data {
        let box = try ChaChaPoly.seal(data, using: SymmetricKey(data: key), nonce: ChaChaPoly.Nonce(data: nonce))
        return box.ciphertext + box.tag
    }

    func openChaCha(_ sealed: Data, key: Data, nonce: Data) throws -> Data {
        try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: nonce + sealed), using: SymmetricKey(data: key))
    }
}
#endif
