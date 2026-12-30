// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// The numbers and colours of the app's design. They live here, without SwiftUI, so that they can be tested.
/// `Saldima/DesignSystem/` turns them into what screens use, and `scripts/check-design.sh` keeps screens to those.
public enum DesignTokens {
    public enum Spacing {
        /// Between a title and what belongs to it.
        public static let xxs: Double = 2
        public static let xs: Double = 4
        public static let s: Double = 8
        public static let m: Double = 12
        public static let l: Double = 16
        public static let xl: Double = 24
    }

    /// The bar of glass that floats above a list. Two lines have room in it.
    public static let barRadius: Double = 26

    /// A colour as 0xRRGGBB, for light and for dark, and stronger ones for people who have "Increase Contrast" on.
    public struct Tone: Equatable, Sendable {
        public let light: UInt32
        public let dark: UInt32
        public let strongLight: UInt32
        public let strongDark: UInt32

        public init(light: UInt32, dark: UInt32, strongLight: UInt32? = nil, strongDark: UInt32? = nil) {
            (self.light, self.dark, self.strongLight, self.strongDark) = (light, dark, strongLight ?? light, strongDark ?? dark)
        }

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
        /// The same as `AccentColor` in the asset catalog, which the system uses where a tint does not reach.
        public static let accent = Tone(light: 0x1D7A5A, dark: 0x4CC79A, strongLight: 0x0E5940, strongDark: 0x86E5C1)
        /// Words on a button filled with the accent.
        public static let onAccent = Tone(light: 0xFFFFFF, dark: 0x06281C, strongDark: 0x000000)
        public static let problem = Tone(light: 0xB3261E, dark: 0xFF9A8F, strongLight: 0x8C1610, strongDark: 0xFFC4BD)
        public static let warning = Tone(light: 0x8A5300, dark: 0xFFC266, strongLight: 0x663C00, strongDark: 0xFFDB9E)
        /// What text stands on: a card, the page, and a card on a sheet.
        public static let backgrounds = [
            Tone(light: 0xFFFFFF, dark: 0x1C1C1E), Tone(light: 0xF2F2F7, dark: 0x000000),
            Tone(light: 0xFFFFFF, dark: 0x2C2C2E),
        ]
    }

    /// The numbers of a chart stand below it in words, so no colour has to say anything alone.
    public enum Chart {
        public static let income = Tone(light: 0x1F8A65, dark: 0x35B07F, strongLight: 0x0E5940, strongDark: 0x86E5C1)
        public static let expense = Tone(light: 0xC46A1C, dark: 0xD9853C, strongLight: 0x8F4300, strongDark: 0xFFB87A)
        /// Neighbours can be told apart by people who are colour-blind. The order matters. A ninth is grey.
        public static let categorical = [
            Tone(light: 0x1F74D6, dark: 0x338CED), Tone(light: 0xDC5A18, dark: 0xE76624), Tone(light: 0x00967A, dark: 0x00A888),
            Tone(light: 0xB67A00, dark: 0xD28E05), Tone(light: 0xDB5A90, dark: 0xE24D8B), Tone(light: 0x007A14, dark: 0x0AAC23),
            Tone(light: 0x6A4CE2, dark: 0x9887EF), Tone(light: 0xD93437, dark: 0xEB6263),
        ]
    }
}
