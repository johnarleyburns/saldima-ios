// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook

/// Files with reports are written in Scheme. Guile 3 says what each line is worth (scripts/scheme-answers.py).
@Suite("The language of report files")
struct SchemeTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    @Test("each line is worth what Guile says")
    func answers() throws {
        let answers = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/scheme.json")))
        #expect(answers.count > 250)
        let lines = answers.keys.sorted()
        let found = try DeepStack.run {
            let machine = try SchemeMachine()
            return try lines.map { line in
                do { return try machine.run(line).written } catch let error as SchemeError { return "error: \(error.key)" }
            }
        }
        for (line, found) in zip(lines, found) { #expect(found == answers[line], "\(line)") }
    }

    private func trouble(_ text: String, limit: Int? = nil) throws -> Trouble? {
        try DeepStack.run {
            let machine = try SchemeMachine()
            if let limit { machine.limit = machine.steps + limit }
            do { _ = try machine.run(text) } catch let error as SchemeError { return Trouble(key: error.key, message: error.message) }
            return nil
        }
    }

    private struct Trouble: Sendable {
        let key: String
        let message: String
    }

    @Test("what is deeply nested does not end the app")
    func deep() throws {
        // As many as the compiler takes, on a thread that any report runs on.
        let text = String(repeating: "(+ 1 ", count: 500) + "1" + String(repeating: ")", count: 500)
        #expect(try trouble(text)?.key == nil)
        #expect(try trouble(String(repeating: "(+ 1 ", count: 900) + "1" + String(repeating: ")", count: 900))?.key == "syntax-error")
    }

    @Test("one that never ends is stopped, whatever it catches")
    func endless() throws {
        #expect(try trouble("(let loop () (loop))", limit: 100_000)?.key == "too-long")
        #expect(try trouble("(let loop () (catch #t (lambda () (let again () (again))) (lambda x 1)) (loop))", limit: 100_000)?.key == "too-long")
        #expect(try trouble("(define (deep n) (+ 1 (deep n))) (deep 1)")?.key == "stack-overflow")
    }

    @Test("mistakes are told in words")
    func mistakes() throws {
        #expect(try trouble("(+ 1 (car 5))")?.message == "car: wrong kind of value: 5")
        #expect(try trouble("(display \"a\")\n\n(car")?.message.hasPrefix("line 3:") == true)
        #expect(try trouble("(nobody 1)")?.message == "Unbound variable: nobody")
        #expect(try trouble("(error \"No such account:\" 'bank)")?.message == "No such account: bank")
        #expect(try trouble("(if)")?.key == "syntax-error")
        #expect(try trouble("(* 100000000000000000000 100000000000000000000)")?.key == "numerical-overflow")
        #expect(try trouble("(define x 5) (x)")?.message == "Wrong type to apply: 5")
    }

    @Test("what was made is let go of")
    func memory() throws {
        let (was, isGone) = try DeepStack.run {
            weak var kept: SchemePlace?
            var was = false
            do {
                let machine = try SchemeMachine()
                if case .closure(let closure) = try machine.run("(let () (define (a) (b)) (define (b) a) a)") { kept = closure.place }
                was = kept != nil
            }
            return (was, kept == nil)
        }
        #expect(was)
        #expect(isGone)
    }
}
