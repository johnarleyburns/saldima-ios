// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaPresentation

/// One file in memory, that a desktop can write to as well.
public actor FakeOutsideFile: OutsideFile {
    public struct Gone: Error {}

    public private(set) var file: Data
    public private(set) var writes = 0
    /// What a desktop writes in the moment before the phone does.
    private var quicker: Data?
    private var isGone = false

    public init(_ file: Data = Data()) { self.file = file }

    public func set(_ file: Data) { self.file = file }
    public func setGone(_ gone: Bool) { isGone = gone }
    public func beQuicker(with file: Data) { quicker = file }

    public func remember(_ file: URL) throws -> (mark: Data, name: String) {
        if isGone { throw Gone() }
        return (Data("mark".utf8), file.lastPathComponent)
    }

    public func read(_: Data) throws -> (file: Data, mark: Data) {
        if isGone { throw Gone() }
        return (file, Data("mark".utf8))
    }

    public func replace(_: Data, with new: Data, if isExpected: @escaping @Sendable (Data) -> Bool) throws -> Bool {
        if isGone { throw Gone() }
        if let quicker { (file, self.quicker) = (quicker, nil) }
        guard isExpected(file) else { return false }
        (file, writes) = (new, writes + 1)
        return true
    }
}
