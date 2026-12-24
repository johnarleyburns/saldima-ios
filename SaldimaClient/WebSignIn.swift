// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Shows a web page over the app and waits for it to come back to `callback`.
/// Throws `SignInError.cancelled` when the person closes it.
public protocol WebSignIn: Sendable {
    func open(_ page: URL, returningTo callback: URL) async throws -> URL
}
