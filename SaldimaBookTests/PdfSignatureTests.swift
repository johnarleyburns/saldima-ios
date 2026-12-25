// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

@Suite("PDF magic-byte detection")
struct PdfSignatureTests {
    @Test("recognizes real PDF magic bytes, with trailing content")
    func recognizesSignature() {
        let data = Data("%PDF-1.5\n%\u{E2}\u{E3}\u{CF}\u{D3}\nmore bytes after the header".utf8)
        #expect(isPdfData(data))
    }

    @Test("recognizes the minimal signature with nothing after it")
    func recognizesBareSignature() {
        #expect(isPdfData(Data("%PDF-".utf8)))
    }

    @Test("rejects plain text that never starts with the signature")
    func rejectsPlainText() {
        #expect(!isPdfData(Data("Date,Amount\n2024-01-01,5.00".utf8)))
    }

    @Test("rejects text that merely mentions PDF without the magic bytes")
    func rejectsMentionOfPdf() {
        #expect(!isPdfData(Data("This is a PDF statement, not really".utf8)))
    }

    @Test("rejects empty data")
    func rejectsEmpty() {
        #expect(!isPdfData(Data()))
    }

    @Test("rejects data shorter than the signature")
    func rejectsTooShort() {
        #expect(!isPdfData(Data("%PDF".utf8)))
    }
}
