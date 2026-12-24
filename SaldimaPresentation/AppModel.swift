// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaCore

/// What the whole app is showing. The view reads it and decides nothing.
@MainActor
@Observable
public final class AppModel {
    public enum Screen: Equatable, Sendable {
        /// Until sign-in exists (plan I1.4).
        case comingSoon
    }

    public private(set) var screen: Screen = .comingSoon
    public private(set) var isObscured = false

    /// The public source of this exact build, as the licence requires.
    public let sourceURL: URL

    public init(sourceCommit: String) {
        sourceURL = SourceOffer.url(commit: sourceCommit)
    }

    /// Covers the content whenever the app is not in front, so the app
    /// switcher never shows it.
    public func sceneChanged(isActive: Bool) {
        isObscured = !isActive
    }
}
