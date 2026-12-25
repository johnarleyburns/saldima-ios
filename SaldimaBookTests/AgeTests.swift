// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

@Suite("Files locked with a password")
struct AgeTests {
    private let age = Age(FakeCryptography())

    @Test("what was locked opens again, at every size where a piece ends", arguments: [0, 1, 65_535, 65_536, 65_537, 131_072])
    func sizes(count: Int) throws {
        let file = Data((0..<count).map { UInt8(truncatingIfNeeded: $0) })
        let locked = try age.lock(file, password: "pässword", work: 1)
        #expect(Age.isLocked(locked) && !Age.isLocked(file))
        #expect(try age.unlock(locked, password: "pässword") == file)
        // The same letters, typed another way.
        #expect(try age.unlock(locked, password: "pa\u{308}ssword") == file)
        #expect(throws: Age.Failure.wrongPassword) { try age.unlock(locked, password: "password") }
    }

    @Test("a change anywhere, or a missing end, is noticed")
    func damage() throws {
        let locked = try age.lock(Data(count: 70_000), password: "x", work: 1)
        for at in [30, 60, 90, 130, 200, 40_000, locked.count - 1] {
            var changed = locked
            changed[at] ^= 1
            #expect(throws: Age.Failure.self) { try age.unlock(changed, password: "x") }
        }
        let header = try #require(locked.range(of: Data("\n--- ".utf8))).upperBound + 44
        for count in [10, header, header + 16, header + 16 + 65_552, locked.count - 1] {
            #expect(throws: Age.Failure.self) { try age.unlock(locked.prefix(count), password: "x") }
        }
    }

    @Test("a file that asks for too much work is not tried")
    func work() throws {
        let locked = try age.lock(Data([1]), password: "x", work: 1)
        let text = try #require(locked.range(of: Data(" 1\n".utf8)))
        let heavy = locked[..<text.lowerBound] + Data(" 30\n".utf8) + locked[text.upperBound...]
        #expect(throws: Age.Failure.unsupported) { try age.unlock(Data(heavy), password: "x") }
    }

    #if canImport(CryptoKit)
    /// Apple's cryptography, as the app uses it, but with known "random" bytes.
    private final class Known: Cryptography {
        private let real = SystemCryptography()
        private let next = Mutex<UInt8>(1)

        func randomBytes(_ count: Int) -> Data {
            Data(repeating: next.withLock { value in defer { value += 1 }; return value }, count: count)
        }

        func sha256(_ data: Data) -> Data { real.sha256(data) }
        func seal(_ data: Data, key: Data, binding: Data) throws -> Data { try real.seal(data, key: key, binding: binding) }
        func open(_ sealed: Data, key: Data, binding: Data) throws -> Data { try real.open(sealed, key: key, binding: binding) }
        func hmacSHA256(_ data: Data, key: Data) -> Data { real.hmacSHA256(data, key: key) }
        func sealChaCha(_ data: Data, key: Data, nonce: Data) throws -> Data {
            try real.sealChaCha(data, key: key, nonce: nonce)
        }
        func openChaCha(_ sealed: Data, key: Data, nonce: Data) throws -> Data {
            try real.openChaCha(sealed, key: key, nonce: nonce)
        }
    }

    /// The public `age` tool opened these two files. See scripts/age-answers.py.
    @Test("reads and writes exactly what the public tool does", arguments: ["short", "long"])
    func standard(name: String) throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/age/\(name).age")
        let file = name == "short"
            ? Data("Alder Lane Insurance\n".utf8) : Data((0..<70_000).map { UInt8($0 * 7 % 251) })
        let locked = try Data(contentsOf: url)
        #expect(try Age(Known()).unlock(locked, password: "correct horse battery staple") == file)
        #expect(try Age(Known()).lock(file, password: "correct horse battery staple", work: 10) == locked)
        #expect(throws: Age.Failure.wrongPassword) { try Age(Known()).unlock(locked, password: "correct horse") }
    }
    #endif
}

@Suite("Reading ZIP files")
struct ZipArchiveReaderTests {
    /// Made by Python: a folder, a packed text, an empty file, and a comment at the end.
    private let packed = Data(base64Encoded: """
        UEsDBBQAAAAAAAAAIQAAAAAAAAAAAAAAAAAFAAAAQ29weS9QSwMEFAAAAAgAAAAhXMFIQlkMAAAALAEAAAoAAABDb3B5L2EudHh0y0jN\
        yclXyBgliSABUEsDBBQAAAAIAAAAIVwAAAAAAgAAAAAAAAAOAAAAQ29weS9lbXB0eS50eHQDAFBLAQIUAxQAAAAAAAAAIQAAAAAAAAAA\
        AAAAAAAFAAAAAAAAAAAAAACAAQAAAABDb3B5L1BLAQIUAxQAAAAIAAAAIVzBSEJZDAAAACwBAAAKAAAAAAAAAAAAAACAASMAAABDb3B5\
        L2EudHh0UEsBAhQDFAAAAAgAAAAhXAAAAAACAAAAAAAAAA4AAAAAAAAAAAAAAIABVwAAAENvcHkvZW1wdHkudHh0UEsFBgAAAAADAAMA\
        pwAAAIUAAAAMAHBhY2tlZCBhZ2Fpbg==
        """)!

    @Test("reads our own, and what another program packed")
    func reads() throws {
        let entries = [("a/b.txt", Data("one".utf8)), ("ü.bin", Data(count: 3000)), ("none", Data())]
        let ours = ZipArchiveWriter().build(entries.map { .init(name: $0.0, data: $0.1) })
        #expect(ZipArchiveReader.isArchive(ours))
        let found = try ZipArchiveReader.read(ours)
        #expect(found.map(\.name) == entries.map(\.0) && found.map(\.data) == entries.map(\.1))

        let theirs = try ZipArchiveReader.read(packed)
        try #require(theirs.map(\.name) == ["Copy/a.txt", "Copy/empty.txt"])
        #expect(theirs[0].data == Data(String(repeating: "hello ", count: 50).utf8) && theirs[1].data.isEmpty)
    }

    @Test("a damaged one is refused, and never crashes")
    func damaged() throws {
        for count in 0..<packed.count { _ = try? ZipArchiveReader.read(packed.prefix(count)) }
        for at in packed.indices {
            var changed = packed
            changed[at] ^= 0xFF
            _ = try? ZipArchiveReader.read(changed)
        }
        var changed = ZipArchiveWriter().build([.init(name: "a", data: Data("money".utf8))])
        changed[33] ^= 1
        #expect(throws: ZipArchiveReader.Failure.self) { try ZipArchiveReader.read(changed) }
    }
}
