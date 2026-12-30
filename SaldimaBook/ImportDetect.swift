// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// Ported from the web track's `packages/importers/src/detect.ts`.

private func hasQifTypeMarker(_ text: String) -> Bool {
    text.split(separator: "\n", omittingEmptySubsequences: false).contains { line in
        line.drop(while: \.isWhitespace).lowercased().hasPrefix("!type:")
    }
}

private func hasQifTerminatorLine(_ text: String) -> Bool {
    text.split(separator: "\n", omittingEmptySubsequences: false).contains { line in
        var trimmed = line
        if trimmed.last == "\r" { trimmed = trimmed.dropLast() }
        return trimmed == "^"
    }
}

private func isDigit(_ character: Character) -> Bool {
    character.isASCII && character.isNumber
}

private func matchesQifDateLine(_ line: Substring) -> Bool {
    guard line.first == "D" else { return false }
    let rest = line.dropFirst().drop(while: \.isWhitespace)
    guard let first = rest.first else { return false }
    return isDigit(first)
}

private func matchesQifAmountLine(_ line: Substring) -> Bool {
    guard line.first == "T" else { return false }
    var rest = line.dropFirst().drop(while: \.isWhitespace)
    if let first = rest.first, first == "-" || first == "+" || first == "(" {
        rest = rest.dropFirst()
    }
    guard let first = rest.first else { return false }
    return isDigit(first)
}

private func hasQifDateOrAmountLine(_ text: String) -> Bool {
    text.split(separator: "\n", omittingEmptySubsequences: false).contains { line in
        matchesQifDateLine(line) || matchesQifAmountLine(line)
    }
}

public func detectImportSource(fileName: String, text: String) -> ImportSource {
    if isOfx(text) { return .ofx }
    if BankStatements.isCamt(text) { return .camt }
    if BankStatements.isMt940(text) { return .mt940 }
    if hasQifTypeMarker(text) { return .qif }
    if hasQifTerminatorLine(text) && hasQifDateOrAmountLine(text) { return .qif }
    let extension_ = fileName.lowercased().split(separator: ".").last.map(String.init) ?? ""
    if extension_ == "ofx" || extension_ == "qfx" { return .ofx }
    return .csv
}

/// Entry point for the text-based formats (QIF, OFX, CSV).
public func parseImportFile(fileName: String, text: String) throws -> ImportResult {
    let source = detectImportSource(fileName: fileName, text: text)
    switch source {
    case .qif: return try parseQif(text)
    case .ofx: return try parseOfx(text)
    case .csv: return try parseCsv(text)
    case .mt940, .camt:
        let found = source == .camt ? try BankStatements.camt(text, coins: 100) : try BankStatements.mt940(text, coins: 100)
        return ImportResult(source: source, rows: found.rows, warnings: found.warnings)
    case .liveSync:
        // `detectImportSource` never returns `.liveSync` either -- a
        // SimpleFIN sync is never decoded text, and is routed to
        // `mapSimplefinTransactions` by the caller instead.
        throw ImportFormatError("Live sync transactions must be mapped with mapSimplefinTransactions.")
    case .localAI:
        // Nor `.localAI` -- on-device-AI-extracted transactions are never
        // decoded text either, and are routed to
        // `mapExtractedStatementTransactions` by the caller instead.
        throw ImportFormatError("Locally-extracted transactions must be mapped with mapExtractedStatementTransactions.")
    }
}
