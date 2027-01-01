// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Tries report files that other people published. They are never in this repository: only run when a folder is named.
@Suite("Report files of other people", .enabled(if: ProcessInfo.processInfo.environment["SCM_DIR"] != nil))
struct RealReportFilesTests {
    @Test("each opens and draws, or says what it lacks")
    func all() async throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SCM_DIR"] ?? "/nowhere")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let locale = Locale(identifier: "en_US"), fileManager = FileManager.default
        let paths = (fileManager.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".scm") }.sorted()
        /// All files of one collection, by their names.
        var collections: [String: [String: String]] = [:]
        for path in paths {
            let parts = path.split(separator: "/").map(String.init)
            if let data = fileManager.contents(atPath: folder.appendingPathComponent(path).path) { collections[parts[0], default: [:]][parts.last ?? ""] = String(decoding: data, as: UTF8.self) }
        }
        for name in ["reports-desktop", "party-desktop", "budget-desktop", "portfolio-desktop"] {
            let store = try BookStore(url: root.appendingPathComponent("Fixtures/books/\(name).gnucash"))
            let book = try await store.schemeBook(now: SchemeDates.neutral(SchemeDates.time("2026-12-31") ?? 0))
            if name == "budget-desktop", let names = try? String(contentsOf: root.appendingPathComponent("names.txt"), encoding: .utf8) {
                let machine = try ReportFile(text: "").machine(book, locale, limit: 60_000_000).0
                for name in names.split(separator: "\n").map(String.init) where machine.value(of: name) == nil && (try? machine.run(name)) == nil { print("SCM|LACKS|\(name)") }
            }
            for path in paths {
                guard let data = fileManager.contents(atPath: folder.appendingPathComponent(path).path) else { continue }
                var text = String(decoding: data, as: UTF8.self), missing: [String] = []
                guard text.contains("gnc:define-report") else { continue }
                /// Goes on with something in place of what is missing, to learn of the next thing.
                func trying<Value>(_ work: (ReportFile) throws -> Value) -> Value? {
                    while true {
                        do { return try work(ReportFile(text: text, others: collections[String(path.prefix { $0 != "/" })] ?? [:])) } catch let error as ReportFile.Trouble {
                            let words = error.message.split(separator: " ").map(String.init)
                            if missing.count < 60, error.message.hasPrefix("Unbound variable"), let last = words.dropFirst(2).first, !missing.contains(last) {
                                missing.append(last)
                                text = "(define (\(last) . ignored) #f)\n" + text
                                continue
                            }
                            print("SCM|\(name)|\(path)|TROUBLE|\(error.isEndless)|\(String(error.message.prefix(300)).replacing("\n", with: " "))")
                            return nil
                        } catch {
                            print("SCM|\(name)|\(path)|OTHER|\(error)")
                            return nil
                        }
                    }
                }
                let reports = trying { try $0.reports(book, locale, limit: 60_000_000) } ?? []
                for report in reports {
                    let page = trying { try $0.page(report.id, [:], book, locale, limit: 60_000_000) }
                    if let page { print("SCM|\(name)|\(path)|DRAWN|\(report.name)|\(report.choices.count) choices|\(page.html.utf8.count) bytes|\(page.html.components(separatedBy: "<tr").count - 1) rows") }
                }
                if !missing.isEmpty { print("SCM|\(name)|\(path)|MISSING|\(missing.joined(separator: " "))") }
            }
        }
    }
}
