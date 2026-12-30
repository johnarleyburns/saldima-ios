// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization

import SaldimaClient
import SaldimaCore

/// A made-up German bank. It checks what it is sent the way a real one does, and has the number of no real registration.
public final class FakeGermanBank: Sendable {
    public static let product = "0123456789ABCDEF012345678"
    public static let pin = "g?h'e+i:m@1"

    public struct State {
        /// MT940, page by page. ASCII only.
        public var pages = ["eins\r\n", "zwei\r\n"]
        /// What a real bank would have complained about.
        public var complaints: [String] = []
        package var messages: [[FinTSSegment]] = []
        public var asked = 0
        public var trouble: String?
    }

    public let state = Mutex(State())

    public init() {}

    public var transport: FakeTransport { FakeTransport { [self] in try answer($0) } }

    private func answer(_ request: HTTPRequest) throws -> HTTPResponse {
        let data = Data(base64Encoded: request.body) ?? Data()
        let outer = try FinTSSegment.read(data)
        check(outer.map(\.type) == ["HNHBK", "HNVSK", "HNVSD", "HNHBS"], 1)
        check(Int(outer[0].text(0)) == data.count && outer[0].text(0).count == 12 && outer[0].text(1) == "300", 2)
        check(outer[1].number == 998 && outer[2].number == 999 && outer[1].text(1) == "998", 3)
        let inner = try FinTSSegment.read(outer.count > 2 ? outer[2][0, 0]?.bytes ?? Data() : Data())
        check(inner.first?.type == "HNSHK" && inner.last?.type == "HNSHA", 4)
        check(inner.map(\.number) == Array(2..<(inner.count + 2)) && outer[3].number == inner.count + 2, 5)
        check(inner[0].text(2) == inner[inner.count - 1].text(0), 6)
        let questions = Array(inner.dropFirst().dropLast()), names = questions.map(\.type), message = outer[0].text(3)
        // The number goes into this one place in full.
        for segment in questions where segment.type == "HKVVB" { check(segment.text(3) == Self.product, 7) }
        let signed = inner[inner.count - 1]
        guard signed.text(2, 0) == Self.pin else { return reply(message, "HIRMG:3:2+9050::Teilweise fehlerhaft.'HIRMS:4:2:3+9942::PIN ung\u{FC}ltig.'") }
        let (trouble, asked) = state.withLock { state in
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
            check(inner[0].text(1) == "999" && inner[0].text(0, 1) == "1", 8)
            return reply(message, good + "HIRMS:4:2:4+3920::Zugelassene Verfahren:912:913:946'" + about + "HISYN:28:4:5+SYSTEM4711'")
        }
        if names.contains("HKEND") { return reply(message, good) }
        if names.contains("HKTAB") { return reply(message, good + "HITAB:4:4:3+0+A:1:::::::::::Mein Telefon+A:1:::::::::::Altes Telefon'") }
        if names.contains("HKIDN") {
            check(questions[0].text(2) == "SYSTEM4711" && inner[0].text(0, 1) == "2", 9)
            let accounts = "HIUPD:30:6:4+1234567::280:12345678+DE02123456780001234567+user+1+EUR+Erika Muster++Girokonto++HKSAL:1+HKKAZ:1'HIUPD:31:6:4+999::280:12345678++user+30+EUR+Erika Muster++Depot'"
            switch (tan?.text(1), inner[0].text(1)) {
            case ("HKTAB", _): return reply(message, good + about + "HIRMS:5:2:5+3076::Keine starke Authentifizierung.'HITAN:6:6:5+4++noref+nochallenge'")
            case (_, "946"): return reply(message, good + about + "HIRMS:5:2:5+3955::Bitte in der App freigeben.'HITAN:6:7:5+4++REF?+1+Bitte in der App <b>SecureGo</b><br>freigeben.'")
            case (_, "912"):
                check(tan?.text(10) == "Mein Telefon", 10)
                return reply(message, good + about + "HIRMS:5:2:5+0030::Auftrag empfangen.'HITAN:6:6:5+4++REF2+TAN an 0171 *** 12'")
            default: return reply(message, good + about + accounts + "HITAN:6:6:5+4++noref+nochallenge'")
            }
        }
        if tan?.text(0) == "S", tan?.text(4) == "REF3" { return reply(message, good + "HIRMS:4:2:3+3040::Es liegen weitere Ums\u{E4}tze vor:SEITE2'HIKAZ:5:7:3+\(page(0))'") }
        if tan?.text(0) == "S" {
            check(tan?.text(4) == "REF+1" && tan?.text(1) == "" && tan?.text(5) == "N", 11)
            return asked < 3 ? reply(message, good + "HIRMS:4:2:3+3956::Noch nicht freigegeben.'")
                : reply(message, good + "HIUPD:30:6:4+1234567::280:12345678+DE02123456780001234567+user+1+EUR+Erika Muster++Girokonto++HKSAL:1+HKKAZ:1'")
        }
        if tan?.text(0) == "2" {
            guard signed.text(2, 1) == "123456" else { return reply(message, "HIRMG:3:2+9050::Teilweise fehlerhaft.'HIRMS:4:2:3+9941::TAN ung\u{FC}ltig.'") }
            return reply(message, good + (tan?.text(4) == "REF3" ? "HIRMS:4:2:3+3040::Es liegen weitere Ums\u{E4}tze vor:SEITE2'HIKAZ:5:7:3+\(page(0))'" : "HIUPD:30:6:4+1234567::280:12345678+DE02123456780001234567+user+1+EUR+Erika Muster++Girokonto++HKSAL:1+HKKAZ:1'"))
        }
        if names.contains("HKSAL") {
            check(questions[0].version == 7 && questions[0].text(0, 0) == "DE02123456780001234567", 12)
            return reply(message, good + "HISAL:4:7:3+DE02123456780001234567::1234567::280:12345678+Girokonto+EUR+D:1234,5:EUR:20270615'")
        }
        if names.contains("HKKAZ") {
            check(questions[0].text(2) .count == 8 && questions[0].text(3) == "20270616" && tan?.text(1) == "HKKAZ", 13)
            if questions[0].text(5) == "SEITE2" { return reply(message, good + "HITAN:4:6:4+4++noref+nochallenge'HIKAZ:5:7:3+\(page(1))'") }
            return reply(message, good + "HIRMS:4:2:4+0030::Auftrag empfangen.'HITAN:5:6:4+4++REF3+Bitte TAN eingeben'")
        }
        check(false, 0)
        return HTTPResponse(status: 500)
    }

    private func page(_ number: Int) -> String {
        let text = state.withLock { $0.pages.indices.contains(number) ? $0.pages[number] : "" }
        return "@\(text.utf8.count)@\(text)"
    }

    private func check(_ isRight: Bool, _ number: Int) {
        if !isRight { state.withLock { $0.complaints.append("check \(number)") } }
    }

    private func reply(_ message: String, _ inner: String) -> HTTPResponse {
        let bytes = inner.data(using: .isoLatin1) ?? Data()
        let whole = Data("HNHBK:1:3+000000000000+300+DIALOG1+\(message)+DIALOG1:\(message)'HNVSK:998:3+PIN:2+998+1+2::0+1+2:2:13:@8@00000000:5:1+280:12345678:user:V:0:0+0'HNVSD:999:1+@\(bytes.count)@".utf8)
            + bytes + Data("'HNHBS:9:1+\(message)'".utf8)
        return HTTPResponse(status: 200, body: whole.base64EncodedData(options: .lineLength76Characters))
    }
}
