// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

public actor FakeCacheFiles: CacheFiles {
    public struct Broken: Error {}

    public private(set) var files: [String: Data] = [:]
    private var isBroken = false

    public init() {}

    public func setBroken(_ broken: Bool) { isBroken = broken }
    public func replaceAll(with data: Data) { files = files.mapValues { _ in data } }
    /// Puts every file under another one's name.
    public func shuffle() {
        let names = files.keys.sorted()
        let contents = names.map { files[$0] }
        for (index, name) in names.enumerated() { files[name] = contents[(index + 1) % names.count] }
    }

    public func read(_ name: String) throws -> Data? {
        if isBroken { throw Broken() }
        return files[name]
    }

    public func write(_ data: Data, to name: String) throws {
        if isBroken { throw Broken() }
        files[name] = data
    }

    public func erase(_ name: String) throws { files[name] = nil }

    public func eraseAll() throws {
        if isBroken { throw Broken() }
        files = [:]
    }
}
