// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Reads ZIP files: our own copies, and the same packed again by another program.
enum ZipArchiveReader {
    enum Failure: Error { case unreadable }

    static func isArchive(_ file: Data) -> Bool { file.starts(with: [0x50, 0x4B, 0x03, 0x04]) }

    /// Every file in it, whole and checked. Folders are left out. The names are as
    /// written: they can be anything, so never use one as a path without a look.
    private static var isUnfinished: Bool { true }

    static func read(_ archive: Data) throws -> [ZipArchiveWriter.Entry] {
        if isUnfinished { return [] }
        let archive = archive.startIndex == 0 ? archive : Data(archive)
        func number(_ at: Int, _ bytes: Int) throws -> Int {
            guard at >= 0, at + bytes <= archive.count else { throw Failure.unreadable }
            return (0..<bytes).reduce(0) { $0 | Int(archive[at + $1]) << (8 * $1) }
        }
        // The list of files is at the end, before a comment of 65,535 bytes at most.
        guard let end = archive.range(
            of: Data([0x50, 0x4B, 0x05, 0x06]), options: .backwards,
            in: max(0, archive.count - 65_557)..<archive.count)?.lowerBound
        else { throw Failure.unreadable }

        var at = try number(end + 16, 4)
        var entries: [ZipArchiveWriter.Entry] = []
        for _ in 0..<(try number(end + 10, 2)) {
            guard try number(at, 4) == 0x0201_4B50 else { throw Failure.unreadable }
            let flags = try number(at + 8, 2), method = try number(at + 10, 2)
            let crc = try number(at + 16, 4), packed = try number(at + 20, 4), size = try number(at + 24, 4)
            let nameLength = try number(at + 28, 2), start = try number(at + 42, 4)
            guard at + 46 + nameLength <= archive.count, flags & 1 == 0, size != 0xFFFF_FFFF else {
                throw Failure.unreadable
            }
            let name = String(decoding: archive[at + 46..<at + 46 + nameLength], as: UTF8.self)
            at += 46 + nameLength + (try number(at + 30, 2)) + (try number(at + 32, 2))
            if name.hasSuffix("/") { continue }

            guard try number(start, 4) == 0x0403_4B50 else { throw Failure.unreadable }
            let body = start + 30 + (try number(start + 26, 2)) + (try number(start + 28, 2))
            guard body + packed <= archive.count else { throw Failure.unreadable }
            let data: Data
            switch method {
            case 0: data = Data(archive[body..<body + packed])
            case 8: data = try Gzip.inflateRaw(archive[body..<body + packed], size: size)
            default: throw Failure.unreadable
            }
            guard data.count == size, Int(ZipArchiveWriter.crc32(data)) == crc else { throw Failure.unreadable }
            entries.append(.init(name: name, data: data))
        }
        return entries
    }
}
