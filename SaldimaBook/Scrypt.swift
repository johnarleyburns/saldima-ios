// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Turns a password into a key, slowly and with much memory, so that guessing is
/// expensive (RFC 7914, with r = 8 and p = 1). iOS has no function for it.
enum Scrypt {
    private static let block = 8
    /// Words of 32 bits in one round's state.
    private static let words = 32 * block

    /// `work` is the power of two: 16 takes 64 MB and about a second.
    static func key(password: Data, salt: Data, work: Int, hmac: (_ data: Data, _ key: Data) -> Data) -> Data {
        let start = pbkdf2(password, salt, count: 4 * words, hmac)
        let state = UnsafeMutablePointer<UInt32>.allocate(capacity: 2 * words)
        defer { state.deallocate() }
        for index in 0..<words {
            state[index] = (0..<4).reduce(0) { $0 | UInt32(start[start.startIndex + 4 * index + $1]) << (8 * UInt32($1)) }
        }
        mix(state, rounds: 1 << work)
        var end = Data(capacity: 4 * words)
        for index in 0..<words { withUnsafeBytes(of: state[index].littleEndian) { end.append(contentsOf: $0) } }
        return pbkdf2(password, end, count: 32, hmac)
    }

    /// One iteration only: the slowness comes from the mixing.
    private static func pbkdf2(_ password: Data, _ salt: Data, count: Int, _ hmac: (Data, Data) -> Data) -> Data {
        var output = Data()
        var index: UInt32 = 1
        while output.count < count {
            output += hmac(salt + withUnsafeBytes(of: index.bigEndian) { Data($0) }, password)
            index += 1
        }
        return output.prefix(count)
    }

    /// `state` has room for a second state behind the first.
    private static func mix(_ state: UnsafeMutablePointer<UInt32>, rounds: Int) {
        let kept = UnsafeMutablePointer<UInt32>.allocate(capacity: rounds * words)
        defer { kept.deallocate() }
        let spare = state + words
        for round in 0..<rounds {
            (kept + round * words).initialize(from: state, count: words)
            shuffle(state, spare)
        }
        for _ in 0..<rounds {
            let chosen = kept + (Int(state[words - 16]) & (rounds - 1)) * words
            for index in 0..<words { state[index] ^= chosen[index] }
            shuffle(state, spare)
        }
    }

    private static func shuffle(_ state: UnsafeMutablePointer<UInt32>, _ spare: UnsafeMutablePointer<UInt32>) {
        withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 16) { buffer in
            let x = buffer.baseAddress!
            x.initialize(from: state + (words - 16), count: 16)
            for part in 0..<2 * block {
                for index in 0..<16 { x[index] ^= state[16 * part + index] }
                salsa(x)
                (spare + 16 * (part / 2 + part % 2 * block)).update(from: x, count: 16)
            }
        }
        state.update(from: spare, count: words)
    }

    /// Salsa20 with 8 rounds.
    @inline(__always)
    private static func salsa(_ x: UnsafeMutablePointer<UInt32>) {
        @inline(__always) func turn(_ a: UInt32, _ b: UInt32, _ by: UInt32) -> UInt32 {
            let sum = a &+ b
            return sum &<< by | sum &>> (32 &- by)
        }
        var a = x[0], b = x[1], c = x[2], d = x[3], e = x[4], f = x[5], g = x[6], h = x[7]
        var i = x[8], j = x[9], k = x[10], l = x[11], m = x[12], n = x[13], o = x[14], p = x[15]
        for _ in 0..<4 {
            e ^= turn(a, m, 7); i ^= turn(e, a, 9); m ^= turn(i, e, 13); a ^= turn(m, i, 18)
            j ^= turn(f, b, 7); n ^= turn(j, f, 9); b ^= turn(n, j, 13); f ^= turn(b, n, 18)
            o ^= turn(k, g, 7); c ^= turn(o, k, 9); g ^= turn(c, o, 13); k ^= turn(g, c, 18)
            d ^= turn(p, l, 7); h ^= turn(d, p, 9); l ^= turn(h, d, 13); p ^= turn(l, h, 18)
            b ^= turn(a, d, 7); c ^= turn(b, a, 9); d ^= turn(c, b, 13); a ^= turn(d, c, 18)
            g ^= turn(f, e, 7); h ^= turn(g, f, 9); e ^= turn(h, g, 13); f ^= turn(e, h, 18)
            l ^= turn(k, j, 7); i ^= turn(l, k, 9); j ^= turn(i, l, 13); k ^= turn(j, i, 18)
            m ^= turn(p, o, 7); n ^= turn(m, p, 9); o ^= turn(n, m, 13); p ^= turn(o, n, 18)
        }
        x[0] &+= a; x[1] &+= b; x[2] &+= c; x[3] &+= d; x[4] &+= e; x[5] &+= f; x[6] &+= g; x[7] &+= h
        x[8] &+= i; x[9] &+= j; x[10] &+= k; x[11] &+= l; x[12] &+= m; x[13] &+= n; x[14] &+= o; x[15] &+= p
    }
}
