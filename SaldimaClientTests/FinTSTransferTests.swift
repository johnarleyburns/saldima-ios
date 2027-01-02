// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

@testable import SaldimaClient
import SaldimaCore
import SaldimaTestKit

/// It is June 16, 2027.
@Suite("Transfers over FinTS")
struct FinTSTransferTests {
    private let bank = FakeGermanBank()
    private let clock = ManualClock(Date(timeIntervalSince1970: 1_813_104_000))

    private func signedIn(_ payee: FakeGermanBank.Payee, method: Int = 2) async throws -> (FinTSDialog, FinTSAccount) {
        bank.state.withLock { $0.payee = payee }
        let access = FinTSAccess(bank: "12345678", address: try #require(URL(string: "https://bank.example/fints")), user: "user")
        let dialog = FinTSDialog(access, pin: FakeGermanBank.pin, product: FakeGermanBank.product, transport: bank.transport, clock: clock)
        let methods = try await dialog.methods()
        await dialog.choose(methods[method], medium: nil)
        if case .confirm(let challenge) = try await dialog.open() { _ = try await dialog.confirm(challenge) { _ in } }
        return (dialog, try #require(await dialog.accounts.first))
    }

    private func transfer() throws -> FinTSTransfer {
        let iban = try #require(Iban("de89 3704 0044 0532 0130 00"))
        return try #require(FinTSTransfer(payee: "Erika & S\u{F8}n", iban: iban, cents: 12_05, text: "Rechnung 7 \u{2013} M\u{E4}rz", number: "SAL1"))
    }

    private var paid: [String] { bank.state.withLock { $0.paid } }
    private var complaints: [String] { bank.state.withLock { $0.complaints } }

    @Test("an account number is checked before anything is sent")
    func iban() {
        #expect(Iban("DE89 3704 0044 0532 0130 00")?.grouped == "DE89 3704 0044 0532 0130 00")
        #expect(Iban("gb82 west 1234 5698 7654 32") != nil && Iban("NL91ABNA0417164300") != nil && Iban("MT84MALT011000012345MTLCAST001S") != nil)
        for wrong in ["DE88370400440532013000", "DE8937040044053201300", "US89370400440532013000", "", "DE", "DE89 3704 0044 0532 0130 0\u{661}"] { #expect(Iban(wrong) == nil) }
    }

    @Test("what a bank gets is plain, and nothing is left of what it does not take")
    func document() throws {
        let one = try transfer()
        #expect(one.payee == "Erika & Son")
        #expect(one.text == "Rechnung 7 - M\u{E4}rz")
        let new = String(decoding: one.document("pain.001.001.09", from: "DE02123456780001234567", bic: "FLUSDE33XXX", owner: "Erika Muster", at: "2027-06-16T08:00:00"), as: UTF8.self)
        #expect(new.contains("<InstdAmt Ccy=\"EUR\">12.05</InstdAmt>") && new.contains("<ReqdExctnDt><Dt>1999-01-01</Dt></ReqdExctnDt>") && new.contains("<BICFI>FLUSDE33XXX</BICFI>"))
        #expect(new.contains("Erika &amp; S") && new.contains("<CtrlSum>12.05</CtrlSum>") && new.contains("xsd:pain.001.001.09\""))
        let old = String(decoding: one.document("pain.001.001.03", from: "DE02123456780001234567", bic: "", owner: "", at: "2027-06-16T08:00:00"), as: UTF8.self)
        #expect(old.contains("<ReqdExctnDt>1999-01-01</ReqdExctnDt>") && old.contains("<Othr><Id>NOTPROVIDED</Id></Othr>") && !old.contains("BICFI"))
        let iban = one.iban
        #expect(FinTSTransfer(payee: " ", iban: iban, cents: 1, text: "", number: "1") == nil && FinTSTransfer(payee: "A", iban: iban, cents: 0, text: "", number: "1") == nil)
        #expect(FinTSTransfer(payee: "A", iban: iban, cents: 100_000_000_000, text: "", number: "1") == nil)
    }

    @Test("the name is right: one TAN, and it is carried out once", arguments: [FakeGermanBank.Payee.match, .named, .unchecked])
    func match(_ payee: FakeGermanBank.Payee) async throws {
        let (dialog, account) = try await signedIn(payee)
        guard case .confirm(let challenge, let check) = try await dialog.pay(transfer(), from: account, pause: { _ in }) else { return #expect(Bool(false), "nothing to confirm") }
        #expect(challenge.text == "Zahlung freigeben" && check?.result == (payee == .unchecked ? nil : .match) && paid.isEmpty)
        try await dialog.release(tan: "123 456") { _ in }
        #expect(paid.count == 1 && paid[0].contains("DE89370400440532013000") && complaints == [])
        // It cannot be released twice.
        await #expect(throws: FinTSTrouble.broken) { try await dialog.release(tan: "123456") { _ in } }
        #expect(paid.count == 1)
    }

    @Test(
        "another name, or none that anybody knows, goes only when the person says so",
        arguments: [
            (FakeGermanBank.Payee.close, PayeeCheck(result: .close("Erika Musterfrau"), notice: "Bitte pr\u{FC}fen.\nDas Geld kann weg sein.")),
            (.noMatch, PayeeCheck(result: .noMatch, notice: "Falscher Name.")), (.notPossible, PayeeCheck(result: .notPossible("Keine Antwort"), notice: "")),
            (.later, PayeeCheck(result: .close("Muster & Sohn"), notice: "")),
        ])
    func other(_ payee: FakeGermanBank.Payee, _ expected: PayeeCheck) async throws {
        let (dialog, account) = try await signedIn(payee), waits = Mutex<[Int]>([])
        let first = try await dialog.pay(transfer(), from: account) { seconds in waits.withLock { $0.append(seconds) } }
        #expect(first == .check(expected) && waits.withLock { $0 } == (payee == .later ? [3, 1] : []))
        // Nothing can be confirmed before that.
        await #expect(throws: FinTSTrouble.broken) { try await dialog.release(tan: "123456") { _ in } }
        let again = try await dialog.pay(transfer(), from: account) { _ in }
        #expect(again == .check(expected))
        guard case .confirm = try await dialog.goOn() else { return #expect(Bool(false), "nothing to confirm") }
        #expect(paid.isEmpty)
        try await dialog.release(tan: "123456") { _ in }
        #expect(paid.count == 1 && complaints == [])
    }

    @Test("in the bank's app, and without anything to confirm")
    func others() async throws {
        let (dialog, account) = try await signedIn(.match, method: 0)
        guard case .confirm(let challenge, _) = try await dialog.pay(transfer(), from: account, pause: { _ in }) else { return #expect(Bool(false), "nothing to confirm") }
        #expect(challenge.isDecoupled)
        try await dialog.release { _ in }
        #expect(paid.count == 1)
        bank.state.withLock { $0.payee = .trusted }
        #expect(try await dialog.pay(transfer(), from: account, pause: { _ in }) == .done)
        #expect(paid.count == 2 && complaints == [])
    }

    @Test("a wrong TAN pays nothing, and where the answer gets lost nobody says that it was not paid")
    func lost() async throws {
        let (dialog, account) = try await signedIn(.match)
        _ = try await dialog.pay(transfer(), from: account) { _ in }
        await #expect(throws: FinTSTrouble.wrongTan) { try await dialog.release(tan: "1") { _ in } }
        #expect(paid.isEmpty)
        _ = try await dialog.pay(transfer(), from: account) { _ in }
        bank.state.withLock { $0.losesAnswer = true }
        await #expect(throws: FinTSTrouble.uncertain) { try await dialog.release(tan: "123456") { _ in } }
        #expect(paid.count == 1)
        // Whoever stops waiting for the app may have confirmed it there.
        bank.state.withLock { $0.losesAnswer = false }
        let (other, same) = try await signedIn(.match, method: 0)
        _ = try await other.pay(transfer(), from: same) { _ in }
        await #expect(throws: FinTSTrouble.uncertain) { try await other.release { _ in throw CancellationError() } }
        bank.state.withLock { $0.trouble = "HIRMG:3:2+9050::Teilweise fehlerhaft.'HIRMS:4:2:3+9390::Auftrag wegen Doppeleinreichung abgelehnt.'" }
        await #expect(throws: FinTSTrouble.uncertain) { _ = try await other.pay(transfer(), from: same) { _ in } }
        bank.state.withLock { $0.trouble = "HIRMG:3:2+9050::Teilweise fehlerhaft.'HIRMS:4:2:3+9210::Limit \u{FC}berschritten.'" }
        await #expect(throws: FinTSTrouble.refused("Limit \u{FC}berschritten.")) { _ = try await other.pay(transfer(), from: same) { _ in } }
        // An account that cannot pay.
        bank.state.withLock { $0.trouble = nil }
        let depot = FinTSAccount(iban: "", bic: "", number: "999", part: "", bank: "12345678", owner: "", name: "Depot", currency: "EUR", allowed: [])
        #expect(await !other.canPay(from: depot))
    }
}
