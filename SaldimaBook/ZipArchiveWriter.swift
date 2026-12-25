// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// Builds a minimal, valid ZIP archive using the "stored" (uncompressed)
/// method -- no deflate. iOS has no public Foundation API for general ZIP
/// creation; this hand-rolls the documented local-file-header + central-
/// directory-record layout (PKWARE's APPNOTE.TXT) rather than taking on a
/// new dependency for a format this simple and well specified, matching
/// this repo's preference elsewhere for hand-rolling over a dependency
/// when the alternative is this tractable. Entries are stored, not
/// deflated: the Audits feature's own entries (JPEG receipt photos, PDF
/// statement images) are already compressed, so "stored" costs nothing
/// real in practice and keeps this file free of a compression
/// implementation entirely.
public struct ZipArchiveWriter: Sendable {
    public struct Entry: Sendable {
        /// The path inside the archive, e.g. `"Receipts/foo.jpg"`. Callers
        /// are responsible for making these unique and filesystem-safe;
        /// this writer does not validate or de-duplicate names.
        public let name: String
        public let data: Data

        public init(name: String, data: Data) {
            self.name = name
            self.data = data
        }
    }

    public init() {}

    /// Builds the whole archive's bytes in one pass, entries in the
    /// order given. Returns a well-formed, empty-but-valid archive (just
    /// an end-of-central-directory record) for an empty `entries`.
    /// `clock` is this file's only read of "now" (every entry's embedded
    /// DOS timestamp) -- `scripts/check-seams.sh` bans reading the wall
    /// clock directly anywhere in `SaldimaCore` outside `Production/`,
    /// so this takes `any Clock` like the rest of the engine, defaulting
    /// to `SystemClock` for a caller that doesn't need to control it (a
    /// test injects `ManualClock` instead).
    public func build(_ entries: [Entry], clock: any Clock = SystemClock()) -> Data {
        var fileData = Data()
        var centralDirectory = Data()
        var offset: UInt32 = 0
        let (dosTime, dosDate) = Self.dosDateTime(clock.now())

        for entry in entries {
            let nameBytes = Array(entry.name.utf8)
            let crc = Self.crc32(entry.data)
            let size = UInt32(entry.data.count)

            var local = Data()
            local.appendUInt32LE(0x0403_4b50)
            local.appendUInt16LE(20) // version needed to extract
            local.appendUInt16LE(0) // flags
            local.appendUInt16LE(0) // compression method: stored
            local.appendUInt16LE(dosTime)
            local.appendUInt16LE(dosDate)
            local.appendUInt32LE(crc)
            local.appendUInt32LE(size) // compressed size == uncompressed for stored
            local.appendUInt32LE(size)
            local.appendUInt16LE(UInt16(nameBytes.count))
            local.appendUInt16LE(0) // extra field length
            local.append(contentsOf: nameBytes)

            fileData.append(local)
            fileData.append(entry.data)

            var central = Data()
            central.appendUInt32LE(0x0201_4b50)
            central.appendUInt16LE(20) // version made by
            central.appendUInt16LE(20) // version needed to extract
            central.appendUInt16LE(0) // flags
            central.appendUInt16LE(0) // compression method
            central.appendUInt16LE(dosTime)
            central.appendUInt16LE(dosDate)
            central.appendUInt32LE(crc)
            central.appendUInt32LE(size)
            central.appendUInt32LE(size)
            central.appendUInt16LE(UInt16(nameBytes.count))
            central.appendUInt16LE(0) // extra field length
            central.appendUInt16LE(0) // comment length
            central.appendUInt16LE(0) // disk number start
            central.appendUInt16LE(0) // internal file attributes
            central.appendUInt32LE(0) // external file attributes
            central.appendUInt32LE(offset) // relative offset of local header
            central.append(contentsOf: nameBytes)

            centralDirectory.append(central)
            offset += UInt32(local.count) + size
        }

        var end = Data()
        end.appendUInt32LE(0x0605_4b50)
        end.appendUInt16LE(0) // disk number
        end.appendUInt16LE(0) // disk with the start of the central directory
        end.appendUInt16LE(UInt16(entries.count)) // entries on this disk
        end.appendUInt16LE(UInt16(entries.count)) // entries in total
        end.appendUInt32LE(UInt32(centralDirectory.count))
        end.appendUInt32LE(offset) // offset of the start of the central directory
        end.appendUInt16LE(0) // comment length

        var archive = fileData
        archive.append(centralDirectory)
        archive.append(end)
        return archive
    }

    // MARK: - DOS date/time

    /// ZIP's local-file-header timestamp is MS-DOS format: seconds have
    /// only 2-second resolution and the date is relative to 1980 -- real
    /// limitations of the format itself, not a shortcut taken here.
    static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(c.year ?? 1980, 2107))
        let month = c.month ?? 1
        let day = c.day ?? 1
        let hour = c.hour ?? 0
        let minute = c.minute ?? 0
        let second = c.second ?? 0
        let dosDate = UInt16(((year - 1980) << 9) | (month << 5) | day)
        let dosTime = UInt16((hour << 11) | (minute << 5) | (second / 2))
        return (dosTime, dosDate)
    }

    // MARK: - CRC-32

    private static let crcTable: [UInt32] = (0...255).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1 != 0) ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

extension Data {
    fileprivate mutating func appendUInt16LE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    fileprivate mutating func appendUInt32LE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
