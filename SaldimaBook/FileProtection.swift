// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// Centralizes the file-protection class every on-disk write of the book
/// file (and its sibling receipt/statement attachment directories) asks
/// for: `.complete` (`NSFileProtectionComplete`), the strongest Data
/// Protection class -- the file is encrypted and inaccessible to any read
/// or write the instant the device locks, not just before first unlock
/// after a reboot like the default class
/// (`NSFileProtectionCompleteUntilFirstUserAuthentication`) every file
/// gets with no protection option set. Safe for this app: the book is
/// only ever written while the user is actively in the app in the
/// foreground, never by a background task while the device is locked.
///
/// Data Protection classes are an iOS/iPadOS-only API -- unavailable on
/// macOS and undefined on Linux's `swift-corelibs-foundation` -- so every
/// member here is gated on `os(iOS)` specifically (narrower than
/// `canImport(Darwin)`, which is also true on macOS). That keeps this
/// file safe to compile as part of `SaldimaCore`, which must stay
/// portable: `swift test` runs `SaldimaCoreTests` as a native macOS or
/// Linux binary, where `os(iOS)` is always false, so these become a
/// harmless no-op (`completeAtomicWrite` degrades to plain `.atomic`,
/// `protect` does nothing) with no reference to an iOS-only symbol ever
/// compiled for either host. Only when Xcode builds the real `Saldima`
/// app target for the iOS platform does `os(iOS)` hold and the
/// protection actually get set.
public enum SaldimaFileProtection {
    /// Options for an atomic `Data.write(to:options:)` that also asks for
    /// `.complete` file protection on iOS. Use this in place of bare
    /// `.atomic` for every write of the book file, its atomic-save temp
    /// file, or a receipt/statement attachment.
    public static var completeAtomicWrite: Data.WritingOptions {
        #if os(iOS)
        return [.atomic, .completeFileProtection]
        #else
        return .atomic
        #endif
    }

    /// Sets `.complete` file protection on whatever is at `url` -- a file
    /// or a directory. On a directory this also becomes the *default*
    /// protection class that new files created inside it inherit (iOS's
    /// own inheritance rule), which is why this is called on the
    /// Documents directory and the `receipts`/`statements`
    /// subdirectories, not just on individual files. It's also the only
    /// way to protect a file written by an API that takes no writing
    /// options at all, such as `FileManager.copyItem`, which does not
    /// reliably carry over a requested protection class on its own.
    /// Never throws: a failed `chmod`-style attribute set here should
    /// never abort a save or import that otherwise succeeded.
    public static func protect(_ url: URL) {
        #if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
        #endif
    }
}
