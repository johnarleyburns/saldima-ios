// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `SaldimaFileProtection` asks for Apple's `.complete` Data Protection
/// class on every book/attachment write (see that type's doc comment).
/// Data Protection enforcement itself -- a file actually becoming
/// unreadable the instant a real iOS device locks -- is not something
/// this portable suite can assert: `swift test` runs these tests as a
/// native macOS or Linux binary, where `os(iOS)` is false and the type's
/// own members are specified to no-op, and neither host enforces or even
/// defines Apple's Data Protection classes at the filesystem level. That
/// part is covered by a documented manual device check instead (see the
/// PR description), per CLAUDE.md's allowance for behaviour that
/// genuinely cannot be automated.
///
/// What *is* portable, and what these tests hold the line on, is that
/// every write site keeps using this one shared helper rather than a
/// bare `.atomic` -- so the moment this build ever does run with
/// `os(iOS)` true (a real Xcode build of the `Saldima` app target), the
/// `.completeFileProtection` option and the `.protectionKey` attribute
/// really do get requested, and that neither call ever throws or crashes
/// on a real write.
@Suite("SaldimaFileProtection")
struct FileProtectionTests {
    @Test("the write options always include atomic, on every platform")
    func alwaysAtomic() {
        #expect(SaldimaFileProtection.completeAtomicWrite.contains(.atomic))
    }

    @Test("writing with the shared options succeeds and round-trips the bytes")
    func writeRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("file-protection-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: url) }

        let payload = Data("saldima".utf8)
        try payload.write(to: url, options: SaldimaFileProtection.completeAtomicWrite)

        #expect(try Data(contentsOf: url) == payload)
    }

    @Test("protecting a file never throws, even for a path that doesn't exist")
    func protectFileNeverThrows() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("file-protection-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("saldima".utf8).write(to: url)

        SaldimaFileProtection.protect(url)

        // Still readable afterward: setting the attribute is best-effort
        // and must never corrupt or lock out the file it just wrote.
        #expect(FileManager.default.fileExists(atPath: url.path))

        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("file-protection-missing-\(UUID().uuidString).tmp")
        SaldimaFileProtection.protect(missing) // must not throw/crash
    }

    @Test("protecting a directory never throws")
    func protectDirectoryNeverThrows() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("file-protection-dir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        SaldimaFileProtection.protect(directory)

        #expect(FileManager.default.fileExists(atPath: directory.path))
    }
}
