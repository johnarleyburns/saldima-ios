// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

private func guid(_ letter: Character) -> Guid { Guid(String(repeating: letter, count: 32))! }

@MainActor
@Suite("Connecting a bank")
struct ConnectBankModelTests {
    @MainActor private final class Seen { var linked = 0 }
    private let seen = Seen()
    private let tools = FakeTools { _ in throw ClientError.badReply }

    private func model() -> ConnectBankModel {
        ConnectBankModel(
            tools: tools, onLinked: { [seen] in seen.linked += 1 })
    }

    private nonisolated static func claimed(_ banks: Int, _ accounts: [Character]) -> ClaimSimplefinToken.Reply {
        .init(
            connectionId: guid("c"),
            bankAccounts: (0..<banks).map { .init(simplefinAccountId: "bank-\($0)", name: "Bank \($0)", linked: false) },
            eligibleAccounts: accounts.map { .init(accountId: guid($0), path: "Assets:Bank:\($0)") })
    }

    private var sent: [String] { tools.calls.compactMap { ($0 as? ClaimSimplefinToken)?.setupToken } }

    @Test("one at the bank and one in the book need no choosing")
    func simple() async {
        tools.answer { call in
            call is ClaimSimplefinToken
                ? Self.claimed(1, ["a"]) as any Sendable : CreateBankLink.Reply(linkId: guid("d"))
        }
        let model = model()
        await model.paste("  token-1234\n")
        #expect(sent == ["token-1234"])
        #expect(model.step == .choosing)
        #expect(model.options(for: "bank-0").map(\.name) == ["Bank \u{203A} a"])
        #expect(model.canLink)
        await model.link()
        #expect(model.step == .done)
        #expect(seen.linked == 1)
        #expect(tools.calls.last as? CreateBankLink
            == CreateBankLink(connectionId: guid("c"), simplefinAccountId: "bank-0", accountId: guid("a")))
    }

    @Test("something else on the clipboard is not sent anywhere", arguments: ["", "short", "dear bank, hello there"])
    func notAToken(text: String) async {
        let model = model()
        await model.paste(text)
        #expect(tools.calls.isEmpty)
        #expect(model.problem != nil)
        #expect(!model.canTryAgain)
    }

    @Test("while the bank does not answer, the same token can be sent again", arguments: [
        ClientError.unreachable as any Error, ClientError.unavailable(status: 503),
        ToolFailure(code: .bankUnreachable, message: "SimpleFIN didn't answer.", retryable: true),
    ])
    func again(error: any Error) async {
        tools.answer { _ in throw error }
        let model = model()
        await model.paste("token-1234")
        #expect(model.step == .token)
        #expect(model.canTryAgain)
        tools.answer { _ in Self.claimed(1, ["a"]) }
        await model.tryAgain()
        #expect(sent == ["token-1234", "token-1234"])
        #expect(model.step == .choosing)
        #expect(!model.canTryAgain)
    }

    @Test("a token that was used up is let go")
    func used() async {
        tools.answer { _ in throw ToolFailure(code: .bankTokenUsed, message: "Already used.", retryable: false) }
        let model = model()
        await model.paste("token-1234")
        #expect(model.problem == "Already used.")
        #expect(!model.canTryAgain)
    }

    @Test("an account in the book goes to one at the bank, and a failure can be put right")
    func several() async {
        tools.answer { call in
            guard let link = call as? CreateBankLink else { return Self.claimed(3, ["a", "b"]) }
            if link.simplefinAccountId == "bank-1" {
                throw ToolFailure(code: .conflict, message: "Already linked.", retryable: false)
            }
            return CreateBankLink.Reply(linkId: guid("d"))
        }
        let model = model()
        await model.paste("token-1234")
        #expect(!model.canLink)
        model.choose(.account(guid("a")), for: "bank-0")
        #expect(model.options(for: "bank-1").map(\.id) == [guid("b")])
        #expect(model.options(for: "bank-0").count == 2)
        model.choose(.account(guid("b")), for: "bank-1")
        await model.link()
        #expect(model.step == .choosing)
        #expect(model.rows.map(\.isLinked) == [true, false, false])
        #expect(model.rows.map(\.problem) == [nil, "Already linked.", nil])
        #expect(seen.linked == 1)
        tools.answer { _ in CreateBankLink.Reply(linkId: guid("e")) }
        model.choose(.account(guid("b")), for: "bank-1")
        #expect(model.rows[1].problem == nil)
        let before = tools.calls.count
        await model.link()
        // Only the one that was missing.
        #expect(tools.calls.count == before + 1)
        #expect(model.step == .done)
    }

    @Test("an account that the book does not have is made once, also when linking fails at first")
    func newAccounts() async {
        tools.answer { call in
            switch call {
            case let call as AddBankAccount: AddBankAccount.Reply(accountId: guid(call.isCard ? "e" : "f"))
            case is CreateBankLink: throw ClientError.unreachable
            default: Self.claimed(2, [])
            }
        }
        let model = model()
        await model.paste("token-1234")
        #expect(model.step == .choosing && !model.canLink)
        model.choose(.newBank, for: "bank-0")
        model.choose(.newCard, for: "bank-1")
        await model.link()
        #expect(model.step == .choosing)
        tools.answer { _ in CreateBankLink.Reply(linkId: guid("d")) }
        await model.link()
        #expect(model.step == .done)
        #expect(tools.calls.compactMap { $0 as? AddBankAccount } == [
            .init(name: "Bank 0", isCard: false), .init(name: "Bank 1", isCard: true),
        ])
        #expect(tools.calls.suffix(2).compactMap { ($0 as? CreateBankLink)?.accountId } == [guid("f"), guid("e")])
    }

    @Test("names a service for the country, the usual one first", arguments: [
        ("US", "SimpleFIN"), ("CA", "SimpleFIN"), ("GB", "Synci"), ("DE", "Synci"), ("NZ", "Synci"), ("AU", "Redbark"),
        ("BR", "Lunch Flow"), ("SG", "Lunch Flow"), ("ZW", nil),
    ] as [(String, String?)])
    func countries(country: String, first: String?) {
        #expect(BankService.serving(country).first?.name == first)
        #expect(BankService.countries.contains(country) == (first != nil))
    }

    @Test("knows a service by its address, and no look-alike")
    func hosts() {
        #expect(BankService.name(of: "https://u:p@beta-bridge.simplefin.org/simplefin") == "SimpleFIN")
        #expect(BankService.name(of: "https://api.synci.io/simplefin") == "Synci")
        #expect(BankService.name(of: "https://notsynci.io/simplefin") == "The bank service")
        #expect(BankService.name(of: "nothing") == "The bank service")
    }
}
