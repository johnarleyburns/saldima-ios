// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Ported from the web track's `packages/importers/src/ofx.ts`. Reads both
/// OFX 1.x SGML (unclosed tags) and OFX 2.x XML statements.

private func clean(_ value: String) -> String {
    var withoutTags = ""
    var insideTag = false
    for character in value {
        if character == "<" {
            insideTag = true
            withoutTags.append(" ")
            continue
        }
        if character == ">" {
            insideTag = false
            continue
        }
        if !insideTag { withoutTags.append(character) }
    }
    // The ampersand comes last, or "&amp;lt;" would be read twice.
    for (code, plain) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&amp;", "&")] {
        withoutTags = withoutTags.replacingOccurrences(of: code, with: plain)
    }
    return withoutTags.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

func ofxField(_ block: String, _ name: String) -> String {
    let escapedName = NSRegularExpression.escapedPattern(for: name)
    if let regex = try? Regex("<\(escapedName)\\b[^>]*>([\\s\\S]*?)</\(escapedName)>").ignoresCase(),
       let match = block.firstMatch(of: regex),
       let captured = match.output[1].substring {
        return clean(String(captured))
    }
    if let regex = try? Regex("<\(escapedName)\\b[^>]*>([^<\\r\\n]*)").ignoresCase(),
       let match = block.firstMatch(of: regex),
       let captured = match.output[1].substring {
        return clean(String(captured))
    }
    return ""
}

private func statementBlocks(_ text: String) -> [String] {
    // Built locally, not as stored globals -- see the note in
    // `ImportDate.swift`'s `parseImportDate`.
    let stmtTrnMarker = try! Regex(#"<STMTTRN\b[^>]*>"#).ignoresCase()
    let stmtTrnCloser = try! Regex(#"</STMTTRN>"#).ignoresCase()

    var starts: [String.Index] = []
    var searchStart = text.startIndex
    while searchStart < text.endIndex, let match = text[searchStart...].firstMatch(of: stmtTrnMarker) {
        starts.append(match.range.upperBound)
        searchStart = match.range.upperBound
    }
    return starts.enumerated().map { index, start in
        let end = index + 1 < starts.count ? starts[index + 1] : text.endIndex
        let block = String(text[start..<end])
        return block.replacing(stmtTrnCloser, with: "")
    }
}

/// `OFXHEADER` (SGML) or an `<OFX` root element (XML) within the first
/// 4096 characters.
public func isOfx(_ text: String) -> Bool {
    let head = String(text.prefix(4096))
    let lowered = head.lowercased()
    if lowered.contains("ofxheader") { return true }
    var searchRange = lowered.startIndex..<lowered.endIndex
    while let range = lowered.range(of: "<ofx", range: searchRange) {
        if let next = lowered[range.upperBound...].first, next.isWhitespace || next == ">" {
            return true
        }
        searchRange = range.upperBound..<lowered.endIndex
    }
    return false
}

/// What was in the account when the bank wrote the file.
func ofxBalance(_ text: String, coins: Int64 = 100) -> StatementFile.Balance? {
    guard let start = text.range(of: "<LEDGERBAL>", options: .caseInsensitive) else { return nil }
    let block = String(text[start.upperBound...].prefix(400))
    guard let amount = parseImportAmount(ofxField(block, "BALAMT"), coins: coins), let date = parseImportDate(ofxField(block, "DTASOF"))
    else { return nil }
    return .init(date: date, amount: amount)
}

public func parseOfx(_ text: String, coins: Int64 = 100) throws -> ImportResult {
    let blocks = statementBlocks(text)
    guard !blocks.isEmpty else { throw ImportFormatError(say("No OFX transactions found.")) }

    var rows: [ImportRow] = []
    var warnings: [String] = []

    for (index, block) in blocks.enumerated() {
        guard let date = parseImportDate(ofxField(block, "DTPOSTED")) else {
            warnings.append(say("transaction \(count: index + 1): skipped (invalid date)"))
            continue
        }
        guard let amount = parseImportAmount(ofxField(block, "TRNAMT"), coins: coins) else {
            warnings.append(say("transaction \(count: index + 1): skipped (invalid amount)"))
            continue
        }
        if amount == Money.zero {
            warnings.append(say("transaction \(count: index + 1): skipped (zero amount)"))
            continue
        }
        let name = ofxField(block, "NAME")
        let fitid = ofxField(block, "FITID")
        rows.append(
            ImportRow(
                date: date,
                amount: amount,
                payee: name.isEmpty ? ofxField(block, "PAYEE") : name,
                memo: ofxField(block, "MEMO"),
                reference: fitid.isEmpty ? ofxField(block, "CHECKNUM") : fitid,
                category: ofxField(block, "CATEGORY")
            )
        )
    }

    guard !rows.isEmpty else { throw ImportFormatError(say("No usable OFX transactions found.")) }
    return ImportResult(source: .ofx, rows: rows, warnings: warnings)
}
