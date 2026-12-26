// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaCore

@Suite("Texts for people")
struct SayTests {
    @Test("are English without a translation, with what goes into them")
    func english() {
        let (name, pages) = ("River Bank", 3)
        #expect(say("Reading your book") == "Reading your book")
        #expect(say("Reading \(name), \(count: pages) pages") == "Reading River Bank, 3 pages")
        #expect(say("Open", about: "invoices") == "Open")
    }

    @Test("have the key that the catalog knows them by")
    func keys() {
        let (name, pages) = ("River Bank", 3)
        #expect(("Reading \(name), \(count: pages) pages" as Phrase).key == "Reading %@, %lld pages")
        #expect(("100% of \(name)" as Phrase).key == "100%% of %@")
        #expect(("100%" as Phrase).key == "100%")
    }

    @Test("may turn the values round in another language")
    func order() {
        let (one, other) = ("A", "B")
        let phrase: Phrase = "\(one) and \(other)"
        #expect(phrase.filled("%2$@ und %1$@") == "B und A")
        #expect(phrase.filled("%@, %@, 100%%") == "A, B, 100%")
        #expect(("\(count: 2) of \(count: 10)" as Phrase).filled("%2$lld-%1$lld") == "10-2")
    }

    @Test("a value that looks like a mark is left alone")
    func values() {
        let odd = "50%@ off"
        #expect(say("Reading \(odd)") == "Reading 50%@ off")
    }
}
