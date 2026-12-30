// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaClient
import SaldimaCore
import SaldimaTestKit

/// A made-up German bank. It checks what it is sent the way a real one does, and has the number of no real registration.
private final class PretendGermanBank: Sendable {
    static let product = "0123456789ABCDEF012345678"
    static let pin = "g?h'e+i:m@1"

    struct State {
        var visits = 0
        var messages: [[FinTSSegment]] = []
        var asked = 0
        var trouble: String?
    }

    let state = Locked(State())

    var transport: FakeTransport { FakeTransport { [self] in try answer($0) } }

    private func answer(_ request: HTTPRequest) throws -> HTTPResponse {
        let data = try #require(Data(base64Encoded: request.body))
        let outer = try FinTSSegment.read(data)
        #expect(outer.map(\.type) == ["HNHBK", "HNVSK", "HNVSD", "HNHBS"])
        #expect(Int(outer[0].text(0)) == data.count && outer[0].text(0).count == 12 && outer[0].text(1) == "300")
        #expect(outer[1].number == 998 && outer[2].number == 999 && outer[1].text(1) == "998")
        let inner = try FinTSSegment.read(try #require(outer[2][0, 0]?.bytes))
        #expect(inner.first?.type == "HNSHK" && inner.last?.type == "HNSHA")
        #expect(inner.map(\.number) == Array(2..<(inner.count + 2)) && outer[3].number == inner.count + 2)
        #expect(inner[0].text(2) == inner[inner.count - 1].text(0))
        let questions = Array(inner.dropFirst().dropLast()), names = questions.map(\.type), message = outer[0].text(3)
        // The number goes into this one place in full.
        for segment in questions where segment.type == "HKVVB" { #expect(segment.text(3) == Self.product) }
        let signed = inner[inner.count - 1]
        guard signed.text(2, 0) == Self.pin else { return reply(message, "HIRMG:3:2+9050::Teilweise fehlerhaft.'HIRMS:4:2:3+9942::PIN ung\u{FC}ltig.'") }
        let (trouble, asked) = state.with { state in
            state.messages.append(questions)
            if names.contains("HKTAN"), questions.last?.text(0) == "S" { state.asked += 1 }
            return (state.trouble, state.asked)
        }
        if let trouble { return reply(message, trouble) }
        let tan = questions.first { $0.type == "HKTAN" }
        let good = "HIRMG:3:2+0010::Nachricht entgegengenommen.'"
        let about = "HISALS:20:5:4+1+1+0'HISALS:21:7:4+1+1+0'HIKAZS:22:5:4+1+1+0+360:J:N'HIKAZS:23:7:4+1+1+0+360:J:N'HITABS:24:4:4+1+1+0'"
            + "HIPINS:25:1:4+1+1+0+5:20:6:Benutzer:Kunde:HKKAZ:J:HKSAL:N:HKIDN:N'"
            + "HITANS:26:6:4+1+1+0+J:N:0:912:2:SMS:mobileTAN::smsTAN:6:1:TAN:4:J:2:N:0:0:N:N:00:2:N:2:913:2:QR:HHDUC::photoTAN:6:1:TAN:4:J:2:N:0:0:N:N:00:0:N:1'"
            + "HITANS:27:7:4+1+1+0+N:N:0:946:2:SecureGo:Decoupled::Freigabe in der App:::Text:2048:N:1:N:0:0:N:N:00:0:N:1:3:2:1:N:J'"
        if names.contains("HKSYN") {
            #expect(inner[0].text(1) == "999" && inner[0].text(0, 1) == "1")
            return reply(message, good + "HIRMS:4:2:4+3920::Zugelassene Verfahren:912:913:946'" + about + "HISYN:28:4:5+SYSTEM4711'")
        }
        if names.contains("HKEND") { return reply(message, good) }
        if names.contains("HKTAB") { return reply(message, good + "HITAB:4:4:3+0+A:1:::::::::::Mein Telefon+A:1:::::::::::Altes Telefon'") }
        if names.contains("HKIDN") {
            #expect(questions[0].text(2) == "SYSTEM4711" && inner[0].text(0, 1) == "2")
            let accounts = "HIUPD:30:6:4+1234567::280:12345678+DE02123456780001234567+user+1+EUR+Erika Muster++Girokonto++HKSAL:1+HKKAZ:1'HIUPD:31:6:4+999::280:12345678++user+30+EUR+Erika Muster++Depot'"
            switch (tan?.text(1), inner[0].text(1)) {
            case ("HKTAB", _): return reply(message, good + about + "HIRMS:5:2:5+3076::Keine starke Authentifizierung.'HITAN:6:6:5+4++noref+nochallenge'")
            case (_, "946"): return reply(message, good + about + "HIRMS:5:2:5+3955::Bitte in der App freigeben.'HITAN:6:7:5+4++REF?+1+Bitte in der App <b>SecureGo</b><br>freigeben.'")
            case (_, "912"):
                #expect(tan?.text(10) == "Mein Telefon")
                return reply(message, good + about + "HIRMS:5:2:5+0030::Auftrag empfangen.'HITAN:6:6:5+4++REF2+TAN an 0171 *** 12'")
            default: return reply(message, good + about + accounts + "HITAN:6:6:5+4++noref+nochallenge'")
            }
        }
        if tan?.text(0) == "S" {
            #expect(tan?.text(4) == "REF+1" && tan?.text(1) == "" && tan?.text(5) == "N")
            return asked < 3 ? reply(message, good + "HIRMS:4:2:3+3956::Noch nicht freigegeben.'")
                : reply(message, good + "HIUPD:30:6:4+1234567::280:12345678+DE02123456780001234567+user+1+EUR+Erika Muster++Girokonto++HKSAL:1+HKKAZ:1'")
        }
        if tan?.text(0) == "2" {
            guard signed.text(2, 1) == "123456" else { return reply(message, "HIRMG:3:2+9050::Teilweise fehlerhaft.'HIRMS:4:2:3+9941::TAN ung\u{FC}ltig.'") }
            return reply(message, good + (tan?.text(4) == "REF3" ? "HIRMS:4:2:3+3040::Es liegen weitere Ums\u{E4}tze vor:SEITE2'HIKAZ:5:7:3+@6@eins\r\n'" : "HIUPD:30:6:4+1234567::280:12345678+DE02123456780001234567+user+1+EUR+Erika Muster++Girokonto++HKSAL:1+HKKAZ:1'"))
        }
        if names.contains("HKSAL") {
            #expect(questions[0].version == 7 && questions[0].text(0, 0) == "DE02123456780001234567")
            return reply(message, good + "HISAL:4:7:3+DE02123456780001234567::1234567::280:12345678+Girokonto+EUR+D:1234,5:EUR:20270615'")
        }
        if names.contains("HKKAZ") {
            #expect(questions[0].text(2) == "20270501" && questions[0].text(3) == "20270616" && tan?.text(1) == "HKKAZ")
            if questions[0].text(5) == "SEITE2" { return reply(message, good + "HITAN:4:6:4+4++noref+nochallenge'HIKAZ:5:7:3+@6@zwei\r\n'") }
            return reply(message, good + "HIRMS:4:2:4+0030::Auftrag empfangen.'HITAN:5:6:4+4++REF3+Bitte TAN eingeben'")
        }
        Issue.record("nobody answers \(names)")
        return HTTPResponse(status: 500)
    }

    private func reply(_ message: String, _ inner: String) -> HTTPResponse {
        let bytes = inner.data(using: .isoLatin1) ?? Data()
        let whole = Data("HNHBK:1:3+000000000000+300+DIALOG1+\(message)+DIALOG1:\(message)'HNVSK:998:3+PIN:2+998+1+2::0+1+2:2:13:@8@00000000:5:1+280:12345678:user:V:0:0+0'HNVSD:999:1+@\(bytes.count)@".utf8)
            + bytes + Data("'HNHBS:9:1+\(message)'".utf8)
        return HTTPResponse(status: 200, body: whole.base64EncodedData(options: .lineLength76Characters))
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func with<Result>(_ work: (inout Value) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try work(&value)
    }
}

/// It is June 16, 2027.
@Suite("German banks over FinTS")
struct FinTSTests {
    private let bank = PretendGermanBank()
    private let clock = ManualClock(Date(timeIntervalSince1970: 1_813_104_000))

    private func dialog(pin: String = PretendGermanBank.pin, product: String = PretendGermanBank.product) throws -> FinTSDialog {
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
        let sent = bank.state.with { $0.messages.flatMap { $0.map(\.type) } }
        #expect(sent.count { $0 == "HKIDN" } == 2 && sent.count { $0 == "HKEND" } == 2)
    }

    @Test("what is confirmed in the bank's app is asked about until it is done")
    func decoupled() async throws {
        let dialog = try dialog(), methods = try await dialog.methods(), waits = Locked<[Int]>([])
        await dialog.choose(methods[0], medium: nil)
        guard case .confirm(let challenge) = try await dialog.open() else { return #expect(Bool(false), "nothing to confirm") }
        #expect(challenge.isDecoupled && challenge.text == "Bitte in der App SecureGo\nfreigeben.")
        let nothing = try await dialog.confirm(challenge) { seconds in waits.with { $0.append(seconds) } }
        #expect(nothing == nil && waits.with { $0 } == [2, 1, 1])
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
            bank.state.with { $0.trouble = answer }
            await #expect(throws: expected) { _ = try await dialog.open() }
        }
        let gone = FinTSDialog(await dialog.access, pin: "1", product: "X", transport: FakeTransport { _ in throw URLError(.timedOut) }, clock: clock)
        await #expect(throws: FinTSTrouble.unreachable) { _ = try await gone.methods() }
    }

    @Test("the registration comes hidden from the build, and a build without one has none")
    func registration() {
        #expect(FinTSRegistration.number(from: "57434e5306667d747369297c767343462d272bc3cad382e6f1") == PretendGermanBank.product)
        #expect(FinTSRegistration.number(from: "") == "" && FinTSRegistration.number(from: String(repeating: "0", count: 50)) == "")
    }

    @Test("a picture to photograph is taken out of its wrapping")
    func picture() {
        let wrapped = Data([0, 9]) + Data("image/png".utf8) + Data([0, 3, 7, 8, 9])
        #expect(FinTSDialog.picture(wrapped) == Data([7, 8, 9]))
        #expect(FinTSDialog.picture(Data("nothing".utf8)) == nil)
    }
}
