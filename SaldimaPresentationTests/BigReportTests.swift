// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

/// What was needed at most so far.
func checkMemory() {
    let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
    if let peak = status.split(separator: "\n").first(where: { $0.hasPrefix("VmHWM") })?
        .split(whereSeparator: { !$0.isNumber }).first.flatMap({ Int($0) }) {
        print("GOLD most memory: \(peak / 1024) MB")
        #expect(peak / 1024 < 800)
    }
}

/// Runs by itself (`swift test -c release --filter BigReport`), because what it needs at most would add to what the other needs.
@Suite("A report from a file on the largest book")
struct BigReportTests {
    @Test("it reads all of it, in time", .enabled(if: ProcessInfo.processInfo.environment["GOLD"] != nil))
    func reportFile() async throws {
        let phone = Phone()
        let book = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/gronewald-gl-full.gnucash")
        phone.clock.set(try Date("2024-12-31T12:00:00Z", strategy: .iso8601))
        _ = try await phone.books.add(Data(contentsOf: book), named: "Full", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools
        // It reads the whole book, one entry after the other.
        let text = """
            (gnc:define-report 'name "Sum" 'renderer
              (lambda (r)
                (let ((d (gnc:make-html-document)) (sum 0))
                  (for-each (lambda (a) (for-each (lambda (s) (set! sum (+ sum (xaccSplitGetValue s)))) (xaccAccountGetSplitList a)))
                    (gnc-account-get-descendants (gnc-get-current-root-account)))
                  (gnc:html-document-add-object! d (gnc:make-html-text (gnc:make-gnc-monetary (gnc-default-report-currency) sum)))
                  d)))
            """
        let clock = ContinuousClock(), start = clock.now
        let files = try await tools.call(AddReportFiles(files: [.init(name: "sum.scm", text: text)])).files
        let file = try #require(files.first)
        let added = clock.now, page = try await tools.call(GetFileReport(file: file.id, report: "Sum")).html
        let made = clock.now
        print("GOLD add a report file: \(start.duration(to: added)), and its page: \(added.duration(to: made))")
        #expect(start.duration(to: added) < .seconds(5) && added.duration(to: made) < .seconds(5))
        #expect(page.contains("0.00</body>"))
        checkMemory()
    }
}
