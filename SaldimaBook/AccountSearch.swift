// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// Pure substring match backing the Accounts tab's search box (the approved
/// mockup's `.search` field, `data-panel="accounts"` line 536): matches
/// against the account's own name or code, case-insensitively, with no
/// SwiftUI dependency so it is testable on Linux.
///
/// An empty (or all-whitespace) query matches everything, so the search box
/// can stay wired up unconditionally without a separate "is searching" flag
/// at the call site.
public func accountMatchesSearch(name: String, code: String, query: String) -> Bool {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return true }
    return name.lowercased().contains(trimmed.lowercased())
        || code.lowercased().contains(trimmed.lowercased())
}
