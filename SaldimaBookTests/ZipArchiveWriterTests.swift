// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// `readZip` below is a real, independent ZIP reader (not just "did
/// bytes get written"): it walks the end-of-central-directory record,
/// the central directory, and each entry's own local file header --
/// verifying offsets line up and each entry's CRC-32 matches -- the same
/// structure a real unzip tool would need to open this archive.
@Suite("Zip archive writer")
struct ZipArchiveWriterTests {
    @Test("round-trips entries through a real zip reader, byte for byte")
    func roundTrips() throws {
        let photo = ZipArchiveWriter.Entry(
            name: "Receipts/trip to tahiti.jpg",
            data: Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46])
        )
        let statement = ZipArchiveWriter.Entry(
            name: "Statements/checking-2026-11-30.pdf",
            data: Data("%PDF-1.4 fixture content for the audit zip round-trip test".utf8)
        )
        let archive = ZipArchiveWriter().build([photo, statement])

        let extracted = try readZip(archive)

        #expect(extracted.count == 2)
        #expect(extracted["Receipts/trip to tahiti.jpg"] == photo.data)
        #expect(extracted["Statements/checking-2026-11-30.pdf"] == statement.data)
    }

    @Test("an empty selection still builds a valid, empty archive")
    func emptyArchiveIsValid() throws {
        let archive = ZipArchiveWriter().build([])
        let extracted = try readZip(archive)
        #expect(extracted.isEmpty)
    }

    @Test("many entries keep every local-header offset consistent")
    func manyEntriesStayConsistent() throws {
        let entries = (0..<12).map { index in
            ZipArchiveWriter.Entry(
                name: "Receipts/receipt-\(index).jpg",
                data: Data(repeating: UInt8(index), count: 37 + index)
            )
        }
        let archive = ZipArchiveWriter().build(entries)

        let extracted = try readZip(archive)

        #expect(extracted.count == entries.count)
        for entry in entries {
            #expect(extracted[entry.name] == entry.data)
        }
    }

    @Test("crc32 matches the IEEE 802.3 check value for \"123456789\"")
    func crc32KnownValue() {
        // A standard CRC-32 test vector, not something specific to this
        // implementation: the canonical check value for the ASCII
        // string "123456789" is 0xCBF43926.
        #expect(ZipArchiveWriter.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test("the embedded timestamp comes from the injected Clock, not the wall clock")
    func timestampComesFromInjectedClock() throws {
        // `scripts/check-seams.sh`'s whole reason to exist: `build` must
        // never read `Date()` itself. A `ManualClock` pinned to a date
        // far from "now" (and never advanced) proves the embedded DOS
        // timestamp really came from the clock, not a parallel, unrelated
        // real-time read.
        let clock = ManualClock(DateComponents(
            calendar: Calendar(identifier: .gregorian),
            timeZone: TimeZone(identifier: "UTC"),
            year: 2019, month: 6, day: 15, hour: 8, minute: 30, second: 0
        ).date!)
        let entry = ZipArchiveWriter.Entry(name: "a.txt", data: Data("x".utf8))

        let archive = ZipArchiveWriter().build([entry], clock: clock)

        let (expectedTime, expectedDate) = ZipArchiveWriter.dosDateTime(clock.now())
        let (actualTime, actualDate) = try localHeaderTimestamp(archive)
        #expect(actualTime == expectedTime)
        #expect(actualDate == expectedDate)
    }
}

private enum ZipReadError: Error {
    case malformed(String)
}

/// Reads the first entry's own local-file-header mod time/date fields
/// (offsets 10/12 of that 30-byte fixed header) directly -- the DOS
/// timestamp `timestampComesFromInjectedClock` checks against the
/// `Clock` it injected.
private func localHeaderTimestamp(_ archive: Data) throws -> (time: UInt16, date: UInt16) {
    let bytes = [UInt8](archive)
    func u16(_ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }
    func u32(_ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }
    guard bytes.count >= 14, u32(0) == 0x0403_4b50 else {
        throw ZipReadError.malformed("missing local file header signature")
    }
    return (time: u16(10), date: u16(12))
}

/// A minimal, independent ZIP reader: parses the end-of-central-
/// directory record, walks the central directory, then re-reads each
/// entry's actual bytes from its own local file header (not merely the
/// sizes the central directory claims) and checks every entry's CRC-32.
private func readZip(_ archive: Data) throws -> [String: Data] {
    let bytes = [UInt8](archive)
    func u16(_ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }
    func u32(_ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }

    guard bytes.count >= 22 else { throw ZipReadError.malformed("too short to hold an end-of-central-directory record") }
    let eocdOffset = bytes.count - 22
    guard u32(eocdOffset) == 0x0605_4b50 else { throw ZipReadError.malformed("missing end-of-central-directory signature") }
    let entryCount = Int(u16(eocdOffset + 10))
    let centralDirectorySize = Int(u32(eocdOffset + 12))
    let centralDirectoryOffset = Int(u32(eocdOffset + 16))
    guard centralDirectoryOffset + centralDirectorySize == eocdOffset else {
        throw ZipReadError.malformed("central directory doesn't end where the EOCD record begins")
    }

    var results: [String: Data] = [:]
    var cursor = centralDirectoryOffset
    for _ in 0..<entryCount {
        guard u32(cursor) == 0x0201_4b50 else { throw ZipReadError.malformed("missing central directory signature") }
        let crc = u32(cursor + 16)
        let compressedSize = Int(u32(cursor + 20))
        let nameLength = Int(u16(cursor + 28))
        let extraLength = Int(u16(cursor + 30))
        let commentLength = Int(u16(cursor + 32))
        let localHeaderOffset = Int(u32(cursor + 42))
        let nameStart = cursor + 46
        let name = String(decoding: bytes[nameStart..<(nameStart + nameLength)], as: UTF8.self)

        guard u32(localHeaderOffset) == 0x0403_4b50 else { throw ZipReadError.malformed("missing local file header signature") }
        let localNameLength = Int(u16(localHeaderOffset + 26))
        let localExtraLength = Int(u16(localHeaderOffset + 28))
        let dataStart = localHeaderOffset + 30 + localNameLength + localExtraLength
        let data = Data(bytes[dataStart..<(dataStart + compressedSize)])
        guard ZipArchiveWriter.crc32(data) == crc else { throw ZipReadError.malformed("CRC-32 mismatch for \(name)") }

        results[name] = data
        cursor = nameStart + nameLength + extraLength + commentLength
    }
    return results
}
