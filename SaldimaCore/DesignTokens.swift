// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Pure, portable design tokens shared by `Saldima/DesignSystem/`.
///
/// This lives in `SaldimaCore` rather than `Saldima/DesignSystem/` only
/// because the app target has no automated test coverage (it isn't an SPM
/// target `swift test` can reach -- see `docs/architecture`): keeping the
/// actual numeric logic here, with no SwiftUI/CGFloat dependency, is what
/// makes it testable at all. `Saldima/DesignSystem/Spacing.swift` and
/// `ConcentricRadius.swift` are thin `CGFloat` wrappers around these
/// `Double` values for SwiftUI call sites.
public enum DesignTokens {
    /// A handful of named spacing constants, replacing hand-picked padding
    /// values scattered across feature files.
    public enum Spacing {
        public static let xs: Double = 4
        public static let s: Double = 8
        public static let m: Double = 12
        public static let l: Double = 16
        public static let xl: Double = 24
    }

    /// Fixed corner radii for the design system's own container shapes
    /// (e.g. `SaldimaCard`), matching the approved mockup's `--r-card`.
    public enum CornerRadii {
        public static let card: Double = 18
        /// The design system's floating-glass-dock radius (the register's
        /// summary bar, Reconcile's Difference/Finish dock), matching the
        /// approved mockup's `.dock { border-radius: 24px; }` -- rounder
        /// than `.card`'s 18px, since a floating pill-like dock reads
        /// differently from a content-layer card.
        public static let dock: Double = 24
    }

    /// A colour as 0xRRGGBB, for light and for dark.
    public struct Tone: Equatable, Sendable {
        public let light: UInt32
        public let dark: UInt32

        /// How far two colours stand apart, from 1 to 21, as WCAG 2 measures it.
        /// Small text needs 4.5.
        public static func contrast(_ one: UInt32, _ other: UInt32) -> Double {
            let (bright, dim) = (max(luminance(one), luminance(other)), min(luminance(one), luminance(other)))
            return (bright + 0.05) / (dim + 0.05)
        }

        private static func luminance(_ color: UInt32) -> Double {
            func part(_ shift: UInt32) -> Double {
                let value = Double((color >> shift) & 0xFF) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
    }

    /// The system's own red and orange are too faint for small text on white.
    public enum Palette {
        public static let accent = Tone(light: 0x1D7A5A, dark: 0x4CC79A)
        /// Words on a button filled with the accent.
        public static let onAccent = Tone(light: 0xFFFFFF, dark: 0xFFFFFF)
        public static let problem = Tone(light: 0xFF3B30, dark: 0xFF9A8F)
        public static let warning = Tone(light: 0xFF9500, dark: 0xFFC266)
        /// What text stands on: a card, the page, and a card on a sheet.
        public static let backgrounds = [
            Tone(light: 0xFFFFFF, dark: 0x1C1C1E), Tone(light: 0xF2F2F7, dark: 0x000000),
            Tone(light: 0xFFFFFF, dark: 0x2C2C2E),
        ]
    }

    /// Derives a child surface's corner radius from its container's own
    /// radius and the padding between them, per Apple's WWDC25 Liquid
    /// Glass concentricity guidance: nested shapes stay visually
    /// "concentric" when the inner radius equals the outer radius minus
    /// the gap separating them. Never negative.
    public enum ConcentricRadius {
        public static func derive(containerRadius: Double, padding: Double) -> Double {
            max(0, containerRadius - padding)
        }
    }
}
