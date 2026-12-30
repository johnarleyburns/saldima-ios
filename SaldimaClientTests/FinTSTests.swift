// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

@testable import SaldimaClient
import SaldimaCore
import SaldimaTestKit

private final class Waits: Sendable {
    let all = Mutex<[Int]>([])
}

/// It is June 16, 2027.
@Suite("German banks over FinTS")
struct FinTSTests {
    private let bank = FakeGermanBank()
    private let clock = ManualClock(Date(timeIntervalSince1970: 1_813_104_000))

    private func dialog(pin: String = FakeGermanBank.pin, product: String = FakeGermanBank.product) throws -> FinTSDialog {
        let access = FinTSAccess(bank: "12345678", address: try #require(URL(string: "https://bank.example/fints")), user: "user")
        return FinTSDialog(access, pin: pin, product: product, transport: bank.transport, clock: clock)
    }

    @Test("segments are read and written with everything that is special in them")
    func syntax() throws {
        let segment = FinTSSegment("HKTST", 1, [["a+b", "c:d"], [""], ["?'@", .init(binary: Data("x'y+".utf8))], [""]], number: 3)
        #expect(String(decoding: segment.data, as: UTF8.self) == "HKTST:3:1+a?+b:c?:d++???'?@:@4@x'y+'")
        let read = try FinTSSegment.read(segment.data)
        #expect(read.count == 1 && read[0].text(0, 1) == "c:d" && read[0].text(2, 0) == "?'@" && read[0][2, 1]?.isBinary == true && read[0].text(9) == "")
        #expect(FinTSSegment.Element("\u{E4}").bytes == Data([0xE4]))
        for broken in ["HKTST:3:1+a", "HKTST:3:1+@9@abc'", "HKTST'", "HKTST:x:1'", "HKTST:3:1+?"] {
            #expect(throws: FinTSSegment.Broken.self) { try FinTSSegment.read(Data(broken.utf8)) }
        }
    }

    @Test("the first time, the bank gives a number and names its ways and phones")
    func firstTime() async throws {
        let dialog = try dialog()
        let methods = try await dialog.methods()
        #expect(methods.map(\.name) == ["Freigabe in der App", "smsTAN", "photoTAN"])
        #expect(methods.map(\.isDecoupled) == [true, false, false] && methods.map(\.needsMedium) == [false, true, false])
        #expect(methods[0].version == 7 && methods[0].firstWait == 2 && methods[0].nextWait == 1 && methods[0].mostQuestions == 3)
        #expect(await dialog.access.system == "SYSTEM4711")
        await dialog.choose(methods[1], medium: nil)
        #expect(try await dialog.media() == ["Mein Telefon", "Altes Telefon"])
        // Every visit is closed again.
        let sent = bank.state.withLock { $0.messages.flatMap { $0.map(\.type) } }
        #expect(bank.state.withLock { $0.complaints } == [])
        #expect(sent.count { $0 == "HKIDN" } == 2 && sent.count { $0 == "HKEND" } == 2)
    }

    @Test("what is confirmed in the bank's app is asked about until it is done")
    func decoupled() async throws {
        let dialog = try dialog(), methods = try await dialog.methods(), waits = Waits()
        await dialog.choose(methods[0], medium: nil)
        guard case .confirm(let challenge) = try await dialog.open() else { return #expect(Bool(false), "nothing to confirm") }
        #expect(challenge.isDecoupled && challenge.text == "Bitte in der App SecureGo\nfreigeben.")
        let nothing = try await dialog.confirm(challenge) { seconds in waits.all.withLock { $0.append(seconds) } }
        #expect(nothing == nil && waits.all.withLock { $0 } == [2, 1, 1])
        let accounts = await dialog.accounts
        #expect(accounts.map(\.iban) == ["DE02123456780001234567"] && accounts[0].name == "Girokonto" && accounts[0].owner == "Erika Muster")
    }

    @Test("with a TAN: the balance, and entries over two pages")
    func entries() async throws {
        let dialog = try dialog(), methods = try await dialog.methods()
        await dialog.choose(methods[1], medium: "Mein Telefon")
        guard case .confirm(let first) = try await dialog.open() else { return #expect(Bool(false), "nothing to confirm") }
        #expect(!first.isDecoupled)
        _ = try await dialog.confirm(first, tan: "123 456") { _ in }
        let account = try #require(await dialog.accounts.first)
        #expect(try await dialog.balance(of: account) == .init(amount: "-1234.5", currency: "EUR", day: "2027-06-15"))
        guard case .confirm(let second) = try await dialog.entries(of: account, from: "2027-05-01") else { return #expect(Bool(false), "nothing to confirm") }
        let found = try await dialog.confirm(second, tan: "123456") { _ in }
        #expect(found == .statement(.mt940(Data("eins\r\nzwei\r\n".utf8))))
        await dialog.end()
        #expect(bank.state.withLock { $0.complaints } == [])
    }

    @Test("a wrong PIN, a wrong TAN, an app that the bank does not know yet, and no answer are told apart")
    func trouble() async throws {
        let wrong = try dialog(pin: "0000")
        await #expect(throws: FinTSTrouble.wrongPin) { _ = try await wrong.methods() }
        let nameless = try dialog(product: "")
        await #expect(throws: FinTSTrouble.noRegistration) { _ = try await nameless.methods() }
        let dialog = try dialog(), methods = try await dialog.methods()
        await dialog.choose(methods[1], medium: "Mein Telefon")
        guard case .confirm(let challenge) = try await dialog.open() else { return #expect(Bool(false), "nothing to confirm") }
        await #expect(throws: FinTSTrouble.wrongTan) { _ = try await dialog.confirm(challenge, tan: "1") { _ in } }
        for (answer, expected) in [
            ("HIRMG:3:2+9800::Dialog abgebrochen.+9078::FinTS-Produkt ist nicht registriert.'", FinTSTrouble.unknownProduct),
            ("HIRMG:3:2+9050::Teilweise fehlerhaft.'HIRMS:4:2:3+9930::Der Zugang ist gesperrt.'", .blocked),
            ("HIRMG:3:2+9050::Teilweise fehlerhaft.'HIRMS:4:2:3+9210::Zeitraum zu lang.'", .refused("Zeitraum zu lang.")),
        ] {
            bank.state.withLock { $0.trouble = answer }
            await #expect(throws: expected) { _ = try await dialog.open() }
        }
        let gone = FinTSDialog(await dialog.access, pin: "1", product: "X", transport: FakeTransport { _ in throw URLError(.timedOut) }, clock: clock)
        await #expect(throws: FinTSTrouble.unreachable) { _ = try await gone.methods() }
    }

    @Test("the registration comes hidden from the build, and a build without one has none")
    func registration() {
        #expect(FinTSRegistration.number(from: "57434e5306667d747369297c767343462d272bc3cad382e6f1") == FakeGermanBank.product)
        #expect(FinTSRegistration.number(from: "") == "" && FinTSRegistration.number(from: String(repeating: "0", count: 50)) == "")
    }

    @Test("a picture to photograph is taken out of its wrapping")
    func picture() {
        let wrapped = Data([0, 9]) + Data("image/png".utf8) + Data([0, 3, 7, 8, 9])
        #expect(FinTSDialog.picture(wrapped) == Data([7, 8, 9]))
        #expect(FinTSDialog.picture(Data("nothing".utf8)) == nil)
    }
}
