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
        let machine = try SchemeMachine()
        for (line, wanted) in answers.sorted(by: { $0.key < $1.key }) {
            var found: String
            do { found = try machine.run(line).written } catch let error as SchemeError { found = "error: \(error.key)" }
            #expect(found == wanted, "\(line)")
        }
    }

    private func trouble(_ text: String, limit: Int? = nil) throws -> SchemeError? {
        let machine = try SchemeMachine()
        if let limit { machine.limit = machine.steps + limit }
        do {
            _ = try machine.run(text)
        } catch let error as SchemeError {
            return error
        }
        return nil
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
        weak var kept: SchemePlace?
        do {
            let machine = try SchemeMachine()
            guard case .closure(let closure) = try machine.run("(let () (define (a) (b)) (define (b) a) a)") else {
                Issue.record("no procedure")
                return
            }
            kept = closure.place
            #expect(kept != nil)
        }
        #expect(kept == nil)
    }
}
