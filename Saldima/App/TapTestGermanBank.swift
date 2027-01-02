// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG
import Foundation

import SaldimaClient
import SaldimaCore
import SaldimaPresentation

/// Answers like a German bank would, as far as the tap tests go. The registration is made up.
enum TapTestGermanBank {
    static let registration = "0123456789ABCDEF012345678"
    static let host = "bank.example"

    /// The app of the tap tests is not signed, so it has no Keychain.
    actor Keys: BankKeys {
        private var addresses: [Guid: String] = [:]

        func keep(_ address: String, for connection: Guid) { addresses[connection] = address }
        func address(for connection: Guid) -> String? { addresses[connection] }
        func forget(_ connection: Guid) { addresses[connection] = nil }
    }

    static func answer(_ request: HTTPRequest) -> HTTPResponse {
        let sent = Data(base64Encoded: request.body).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let good = "HIRMG:3:2+0010::ok'"
        let about = "HIBPA:19:3:4+1+280:12345678+Flussbank'HIKAZS:23:7:4+1+1+0+360:J:N'HIPINS:25:1:4+1+1+0+5:20:6:Benutzer:Kunde:HKKAZ:N:HKCCS:J'"
            + "HISPAS:28:1:4+1+1+0+J:N:J:sepade?:xsd?:pain.001.001.09.xsd'HICCSS:29:1:4+1+1+0'HIVPPS:30:1:4+1+1+0+20:J:V:N:N:sepade.pain.002.001.10.xsd:HKCCS'"
            + "HITANS:26:6:4+1+1+0+J:N:0:912:2:SMS:mobileTAN::smsTAN:6:1:TAN:4:J:2:N:0:0:N:N:00:0:N:1'"
        let account = "HIUPD:30:6:4+1234567::280:12345678+DE02123456780001234567+user+1+EUR+Erika Muster++Girokonto++HKKAZ:1+HKCCS:1'"
        let day = String(WhenText().dayOf(TapTestBook.clock.now()).rawValue.filter(\.isNumber).dropFirst(2))
        let entry = ":20:START\r\n:25:12345678/1234567\r\n:60F:C\(day)EUR100,00\r\n:61:\(day)D12,50NMSCNONREF\r\n:86:106?00KARTE?20Kaffee und Kuchen?32CAFE AM FLUSS\r\n:62F:C\(day)EUR87,50\r\n-"
        let inner: String = if sent.contains("HKSYN:") {
            good + "HIRMS:4:2:4+3920::ok:912'" + about + "HISYN:28:4:5+SYSTEM1'"
        } else if sent.contains("HKCCS:") {
            good + "HIVPP:5:1:5+@5@CHECK+++++DE89370400440532013000::::RCVC'HIRMS:4:2:5+3091::ok'HITAN:6:6:5+4++PAY+\u{DC}berweisung 12,50 EUR an DE89 3704 0044 0532 0130 00'"
        } else if sent.contains("PAY") {
            good + "HIRMS:4:2:3+0020::ok'"
        } else if sent.contains("HKKAZ:") {
            good + "HIKAZ:5:7:3+@\(entry.utf8.count)@\(entry)'"
        } else if sent.contains("HKIDN:") {
            good + about + "HITAN:6:6:5+4++REF1+Die TAN wurde an 0171 *** 12 geschickt.'"
        } else {
            good + (sent.contains("HKTAN:") ? account : "")
        }
        let bytes = inner.data(using: .isoLatin1) ?? Data()
        let whole = Data("HNHBK:1:3+000000000000+300+DIALOG1+1'HNVSD:999:1+@\(bytes.count)@".utf8) + bytes + Data("'HNHBS:9:1+1'".utf8)
        return HTTPResponse(status: 200, body: whole.base64EncodedData())
    }
}
#endif
