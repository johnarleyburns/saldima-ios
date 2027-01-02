// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// Gives the answers one after the other, and keeps the questions.
private final class Person: BankAsker {
    private let state: Mutex<(answers: [String], questions: [BankQuestion], waited: Int)>

    init(_ answers: String...) { state = Mutex((answers, [], 0)) }

    var questions: [BankQuestion] { state.withLock { $0.questions } }
    var waited: Int { state.withLock { $0.waited } }

    func ask(_ question: BankQuestion, of _: String) async throws -> String {
        try state.withLock { state in
            state.questions.append(question)
            guard !state.answers.isEmpty else { throw CancellationError() }
            return state.answers.removeFirst()
        }
    }

    func startWaiting(_ text: String, for _: String) async { state.withLock { $0.questions.append(.app(text: text)) } }
    func checkWaiting() async throws { state.withLock { $0.waited += 1 } }
    func stopWaiting() async {}
}

/// It is June 16, 2027.
@Suite("Linking German banks")
struct GermanBankTests {
    private let phone = Phone()
    private let bank = FakeGermanBank()

    private func book(_ person: Person, registration: String = FakeGermanBank.product) -> LocalBook {
        LocalBook(
            books: phone.books, transport: bank.transport, keys: phone.keys, clock: phone.clock, ids: phone.ids, when: phone.when,
            asker: person, registration: registration)
    }

    private func call(pin: String = FakeGermanBank.pin, keeps: Bool = true, address: String = "bank.example/fints") -> ConnectGermanBank {
        ConnectGermanBank(bank: "123 456 78", address: address, user: "user", customer: "", pin: pin, keepsPin: keeps)
    }

    private static let entries = """
        :20:START\r
        :25:12345678/1234567\r
        :60F:C270601EUR100,00\r
        :61:2706030603D3,00NMSCNONREF\r
        :86:106?00KARTE?20Kaffee?32CAFE AM FLUSS\r
        :61:2706030603D3,00NMSCNONREF\r
        :86:106?00KARTE?20Kaffee?32CAFE AM FLUSS\r
        :61:2706100610C250,50NMSCNONREF\r
        :86:166?00GUTSCHRIFT?20Rechnung 7?32ERIKA MUSTER\r
        :62F:C270610EUR344,50\r
        -\r

        """

    @Test("linked with a TAN, refreshed with another, and nothing comes twice")
    func wholeWay() async throws {
        try await phone.addBook()
        bank.state.withLock { $0.pages = [Self.entries, ""] }
        // smsTAN, the first phone, and two TANs: one for signing in, and for a refresh one for that and one for the entries.
        let person = Person("1", "0", "123456", "123456", "123456"), tools = book(person)
        let found = try await tools.call(call())
        #expect(found.bankAccounts.map(\.id) == ["DE02123456780001234567"] && found.bankAccounts[0].name.hasSuffix("Girokonto \u{2026}4567"))
        #expect(person.questions == [
            .method(["Freigabe in der App", "smsTAN", "photoTAN"]), .device(["Mein Telefon", "Altes Telefon"]), .tan(text: "TAN an 0171 *** 12", picture: nil),
        ])
        let kept = try #require(await phone.keys.address(for: found.connectionId))
        let open = try #require(phone.books.open)
        let record = String(decoding: try phone.books.bank(of: open.id) ?? Data(), as: UTF8.self)
        #expect(kept.hasPrefix("fints:") && !record.contains("fints"))
        let account = try #require(found.eligibleAccounts.first?.accountId)
        _ = try await tools.call(CreateBankLink(connectionId: found.connectionId, simplefinAccountId: found.bankAccounts[0].id, accountId: account))

        let first = try await tools.call(SyncBankLinks())
        #expect(first.results.map(\.status) == [.synced] && first.results[0].new == 3 && first.results[0].message == nil)
        let waiting = try await tools.call(ListPendingBankTransactions(limit: 10)).items
        #expect(waiting.map(\.amount.rawValue).sorted() == ["-3.00", "-3.00", "250.50"] && waiting.allSatisfy { $0.accountId == account })
        #expect(bank.state.withLock { $0.complaints } == [])

        // Two days on, the same entries again.
        try phone.clock.advance(by: 2 * 86_400)
        let again = book(Person("123456", "123456"))
        #expect(try await again.call(SyncBankLinks()).results.map(\.new) == [0])
        #expect(try await again.call(ListPendingBankTransactions(limit: 10)).total == 3)
    }

    @Test("confirmed in the bank's app")
    func app() async throws {
        try await phone.addBook()
        let person = Person("0"), found = try await book(person).call(call(keeps: false))
        #expect(person.questions.last == .app(text: "Bitte in der App SecureGo\nfreigeben.") && person.waited == 3)
        let kept = try #require(await phone.keys.address(for: found.connectionId))
        #expect(!kept.contains("g?h") && GermanBank(kept)?.pin == nil && GermanBank(kept)?.access.system == "SYSTEM4711")
    }

    @Test("whoever gives up, or types something else, links nothing")
    func trouble() async throws {
        try await phone.addBook()
        await #expect { try await book(Person("1", "0")).call(call()) } throws: { ($0 as? ToolFailure)?.message == "It was not confirmed, so nothing was linked." }
        await #expect { try await book(Person()).call(call(pin: "1234")) } throws: { ($0 as? ToolFailure)?.message.contains("three wrong tries") == true }
        await #expect { try await book(Person(), registration: "").call(call()) } throws: { ($0 as? ToolFailure)?.message.contains("without a registration") == true }
        await #expect { try await book(Person()).call(call(address: "http://bank.example")) } throws: { ($0 as? ToolFailure)?.message.contains("https://") == true }
        #expect(await phone.keys.addresses.isEmpty)
    }

    @Test("a wrong PIN that was kept is forgotten, so that it does not lock anybody out")
    func wrongPin() async throws {
        try await phone.addBook()
        let tools = book(Person("1", "0", "123456")), found = try await tools.call(call())
        let account = try #require(found.eligibleAccounts.first?.accountId)
        _ = try await tools.call(CreateBankLink(connectionId: found.connectionId, simplefinAccountId: found.bankAccounts[0].id, accountId: account))
        let address = try #require(await phone.keys.address(for: found.connectionId))
        var kept = try #require(GermanBank(address))
        kept.pin = "old"
        try await phone.keys.keep(kept.kept, for: found.connectionId)
        let reply = try await tools.call(SyncBankLinks())
        #expect(reply.results[0].status == .failed && reply.results[0].message?.contains("three wrong tries") == true)
        let left = try #require(await phone.keys.address(for: found.connectionId))
        #expect(GermanBank(left) != nil && GermanBank(left)?.pin == nil)
    }

    @MainActor
    @Test("with the list, the number of a bank is enough")
    func list() async throws {
        let text = "https://one.example/fints\nhttps://two.example/hbci\n\n12345678\t1\tFlussbank M\u{FC}nster\n87654321\t0\tBergbank\n11111111\t9\tNowhere"
        let banks = GermanBankList(Data(text.utf8))
        #expect(banks["123 456 78"] == .init(name: "Flussbank M\u{FC}nster", address: "https://two.example/hbci") && banks["11111111"] == nil && banks["1234567"] == nil)
        #expect(GermanBankList(Data("nothing".utf8)).isEmpty)
        let id = try #require(Guid(String(repeating: "c", count: 32)))
        let tools = FakeTools { _ in ClaimSimplefinToken.Reply(connectionId: id, bankAccounts: [], eligibleAccounts: []) }
        let model = ConnectBankModel(tools: tools, germanBanks: banks) {}
        (model.german.bank, model.german.user, model.german.pin) = ("12345678", "erika", "12345")
        #expect(model.canConnectGerman)
        await model.connectGerman()
        #expect((tools.calls.first as? ConnectGermanBank)?.address == "https://two.example/hbci")
        #expect(model.german == .init() && model.step == .choosing)
        (model.german.bank, model.german.user, model.german.pin) = ("99999999", "erika", "12345")
        #expect(!model.canConnectGerman && model.germanBank == nil)
    }

    @MainActor
    @Test("a question waits for its answer, and giving up ends it")
    func talk() async throws {
        let talk = BankTalkModel()
        async let answer = talk.ask(.pin, of: "Flussbank")
        while talk.question == nil { await Task.yield() }
        #expect(talk.bank == "Flussbank")
        talk.reply("1234")
        let given = try await answer
        #expect(given == "1234" && talk.question == nil)
        talk.startWaiting("Bitte", for: "Flussbank")
        try talk.checkWaiting()
        talk.giveUp()
        #expect(throws: CancellationError.self) { try talk.checkWaiting() }
        #expect(talk.question == nil)
    }

    // MARK: Transfers

    private func linked(_ tools: LocalBook) async throws -> (link: Guid, account: Guid, category: Guid) {
        try await phone.addBook(currency: .eur)
        let found = try await tools.call(call()), account = try #require(found.eligibleAccounts.first?.accountId)
        let link = try await tools.call(CreateBankLink(connectionId: found.connectionId, simplefinAccountId: found.bankAccounts[0].id, accountId: account)).linkId
        let accounts = try await tools.call(GetOverview()).accounts
        return (link, account, try #require(accounts.first { $0.type == "EXPENSE" && !accounts.map(\.parentId).contains($0.id) }).id)
    }

    private func transfer(_ link: Guid, _ category: Guid? = nil, id: String = "a", iban: String = "DE89370400440532013000") throws -> SendTransfer {
        SendTransfer(
            id: try #require(Guid(String(repeating: id, count: 32))), linkId: link, payee: "Erika Muster", iban: iban, amount: try #require(Amount("12.50")), text: "Rechnung 7", categoryId: category)
    }

    private var paid: Int { bank.state.withLock { $0.paid.count } }

    @Test("a transfer is confirmed, goes once, and is in the book")
    func transferred() async throws {
        let person = Person("1", "0", "123456", "123456", "123456"), tools = book(person), (link, account, category) = try await linked(tools)
        let first = try await tools.call(ListTransfers())
        #expect(first.sources.map(\.id) == [link] && first.sources[0].accountId == account && first.sent.isEmpty)
        let reply = try await tools.call(transfer(link, category))
        #expect(reply.isCertain && paid == 1 && bank.state.withLock { $0.complaints } == [])
        guard case .tan(let text, _) = person.questions.last else { return #expect(Bool(false), "no TAN") }
        #expect(text.hasPrefix("The name belongs to this account.") && text.hasSuffix("Zahlung freigeben"))
        let entry = try await tools.call(GetTransaction(transactionId: try #require(reply.transactionId)))
        #expect(entry.transaction.description == "Erika Muster" && Set(entry.transaction.splits.map(\.accountGuid)) == [account, category])
        // The same one is never sent again, and nobody has to answer for that.
        await #expect(throws: ToolFailure.self) { _ = try await tools.call(transfer(link, category)) }
        #expect(paid == 1)
        let sent = try await tools.call(ListTransfers()).sent
        #expect(sent.map(\.payee) == ["Erika Muster"] && sent[0].isCertain && sent[0].categoryId == category)
        #expect(try await tools.call(ForgetTransfer(id: sent[0].id)).sent.isEmpty)
    }

    @Test("another name asks first, and whoever does not want it sends nothing")
    func name() async throws {
        let tools = book(Person("1", "0", "123456")), (link, _, category) = try await linked(tools)
        bank.state.withLock { $0.payee = .close }
        let unsure = Person("123456")
        await #expect { _ = try await book(unsure).call(transfer(link, category)) } throws: { ($0 as? ToolFailure)?.message == "It was not confirmed, so nothing was sent." }
        #expect(unsure.questions.last == .payee("Erika Muster", .init(result: .close("Erika Musterfrau"), notice: "Bitte pr\u{FC}fen.\nDas Geld kann weg sein.")))
        #expect(paid == 0)
        #expect(try await tools.call(ListTransfers()).sent.isEmpty)
        let sure = book(Person("123456", "yes", "123456"))
        #expect(try await sure.call(transfer(link)).isCertain && paid == 1)
        await #expect { _ = try await sure.call(transfer(link, iban: "DE88370400440532013000")) } throws: { ($0 as? ToolFailure)?.message.contains("IBAN") == true }
    }

    @Test("when nobody knows how it ended, it says so, and the list survives a copy of the book")
    func uncertain() async throws {
        let tools = book(Person("1", "0", "123456", "123456", "123456")), (link, _, category) = try await linked(tools)
        bank.state.withLock { $0.losesAnswer = true }
        let reply = try await tools.call(transfer(link, category))
        #expect(!reply.isCertain && reply.transactionId == nil && paid == 1)
        #expect(try await tools.call(ListTransfers()).sent.map(\.isCertain) == [false])
        let open = try #require(phone.books.open), copy = try phone.books.archive(open.id, clock: phone.clock)
        let other = try await phone.books.add(copy, named: "Copy.zip", clock: phone.clock, ids: phone.ids)
        let record = try BankRecord.load(from: phone.books, other.id)
        #expect(record.payments?.map(\.payee) == ["Erika Muster"] && record.payments?[0].isCertain == false)
    }

    @MainActor
    @Test("written, looked at, sent, and warned about the second time")
    func model() async throws {
        let tools = book(Person("1", "0", "123456", "123456", "123456")), (link, _, _) = try await linked(tools)
        let overview = OverviewModel(
            tools: tools, cache: SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32)), clock: phone.clock, when: phone.when)
        await overview.refresh()
        let changes = Mutex(0), model = TransferModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when) { changes.withLock { $0 += 1 } }
        await model.load()
        #expect(model.source == link && !model.canLook && model.canFile && model.past.isEmpty)
        (model.payee, model.iban, model.amount, model.text) = ("Erika Muster", "DE89 3704 0044 0532 0130 01", "12.50", "Rechnung 7")
        #expect(model.ibanProblem != nil && !model.canLook)
        model.iban = "de89 3704 0044 0532 0130 00"
        #expect(model.ibanProblem == nil && model.canLook)
        model.choose(model.choices(search: "").sections.last?.rows.first?.id)
        model.look()
        #expect(model.step == .looking && model.ibanText == "DE89 3704 0044 0532 0130 00" && model.warning == nil && model.categoryName != nil)
        await model.send()
        #expect(model.step == .sent(isInBook: true) && model.problem == nil && paid == 1 && changes.withLock { $0 } == 1)
        // Again does nothing by itself.
        await model.send()
        #expect(paid == 1)
        model.startAgain()
        model.use(try #require(model.past.first).id)
        model.look()
        #expect(model.warning?.hasPrefix("You sent the same amount to this account on ") == true)
        // Nobody answers this time.
        await model.send()
        #expect(model.step == .looking && model.problem?.contains("nothing was") == true && paid == 1)
        await model.forget(try #require(model.past.first).id)
        #expect(model.past.isEmpty)
    }
}
