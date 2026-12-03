// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

/// User-selectable accent. GnuCash users are used to a restrained palette, so
/// the choices are muted rather than saturated.
///
/// `.green` is the approved redesign mockup's own `--accent` (`#1d7a5a`
/// light / `#4cc79a` dark, `saldima-ios-redesign-mockup.html`) and is the
/// default (mockup-fidelity audit, 2026-12-03: a real device screenshot
/// showed the toolbar, tab bar and "+"/"..." buttons all in the *previous*
/// default, `.indigo`, which reads as blue -- clashing with the Assets
/// folder icon and net-income figure, which were already green via
/// `accountColor`/profit-sign coloring below). Added as a new case, not a
/// replacement, so anyone who already chose a different accent in Settings
/// keeps it; only the fallback for a device with no stored choice yet
/// changes.
enum AccentChoice: String, CaseIterable, Identifiable {
    case green
    case indigo
    case teal
    case orange
    case violet

    var id: String { rawValue }

    var name: String {
        switch self {
        case .green: "Green"
        case .indigo: "Indigo"
        case .teal: "Teal"
        case .orange: "Amber"
        case .violet: "Violet"
        }
    }

    var color: Color {
        switch self {
        case .green:
            Color(
                light: UIColor(red: 0x1d / 255, green: 0x7a / 255, blue: 0x5a / 255, alpha: 1),
                dark: UIColor(red: 0x4c / 255, green: 0xc7 / 255, blue: 0x9a / 255, alpha: 1)
            )
        case .indigo: Color(red: 0.30, green: 0.36, blue: 0.86)
        case .teal: Color(red: 0.00, green: 0.58, blue: 0.56)
        case .orange: Color(red: 0.90, green: 0.47, blue: 0.14)
        case .violet: Color(red: 0.52, green: 0.32, blue: 0.82)
        }
    }

    var gradient: LinearGradient {
        LinearGradient(
            colors: [color, color.opacity(0.68)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var name: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Account types keep the same colour everywhere: tree, pickers and reports.
func accountColor(_ type: String) -> Color {
    switch type {
    case "ASSET": .green
    case "BANK": .blue
    case "CASH": .teal
    case "CREDIT": .orange
    case "LIABILITY": .red
    case "INCOME": .mint
    case "EXPENSE": .purple
    case "EQUITY": .indigo
    case "RECEIVABLE": .cyan
    case "PAYABLE": .brown
    default: .secondary
    }
}

enum ThemeKeys {
    static let accent = "saldima.accent"
    static let appearance = "saldima.appearance"
    /// Overrides `AccountType.debitLabel`/`creditLabel`'s friendly,
    /// per-account-type words (e.g. "Deposit"/"Withdrawal" for a BANK
    /// account) with the literal "Debit"/"Credit" everywhere Reconcile's
    /// "Add transaction" direction control would otherwise use them.
    static let formalDebitCreditLabels = "saldima.formalDebitCreditLabels"
}
