// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaClient
import SaldimaCore

/// Connects a bank: a one-time token first, then which account is which.
@MainActor
@Observable
public final class ConnectBankModel: Identifiable {
    public enum Step: Equatable, Sendable {
        case token
        case choosing
        case done
    }

    public struct Row: Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public fileprivate(set) var isLinked: Bool
        public fileprivate(set) var problem: String?
    }

    /// Which account in the book it belongs to.
    public enum Choice: Hashable, Sendable {
        case account(Guid)
        /// One that is made when it is linked.
        case newBank, newCard
    }

    public struct Option: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let name: String
    }

    public private(set) var step = Step.token
    public private(set) var isWorking = false
    public private(set) var problem: String?
    public private(set) var rows: [Row] = []

    /// A secret, and good only once. It is held here while the bank has not
    /// answered, because the same one has to be sent again. It is never written down.
    private var token: String?
    private var connection: Guid?
    private var eligible: [Option] = []
    private var choices: [String: Choice] = [:]
    private let tools: any ToolCaller
    private let onLinked: @MainActor () async -> Void

    /// This build may ask German banks directly.
    public var hasGermanBanks: Bool { germanBanks != nil }
    private let germanBanks: GermanBankList?

    init(
        tools: any ToolCaller, germanBanks: GermanBankList? = nil, onLinked: @escaping @MainActor () async -> Void
    ) {
        self.tools = tools
        self.germanBanks = germanBanks
        self.onLinked = onLinked
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    public var canTryAgain: Bool { token != nil && !isWorking }
    public var canLink: Bool { !isWorking && rows.contains { !$0.isLinked && choices[$0.id] != nil } }

    public func paste(_ text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // They are one long word. Anything else was copied by mistake.
        guard (8...4096).contains(text.count), !text.contains(where: \.isWhitespace) else {
            problem = say("That is not a setup token. Copy it from your bank service and paste it here.")
            return
        }
        token = text
        await tryAgain()
    }

    public func tryAgain() async {
        guard let token, !isWorking else { return }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        do {
            let reply = try await tools.call(ClaimSimplefinToken(setupToken: token))
            self.token = nil
            take(reply)
        } catch {
            let isWorthRepeating = switch error {
            case ClientError.unreachable, ClientError.unavailable, is CancellationError: true
            case let failure as ToolFailure: failure.code == .bankUnreachable
            default: false
            }
            if !isWorthRepeating { self.token = nil }
            problem = Self.explanation(of: error)
        }
    }

    private func take(_ reply: ClaimSimplefinToken.Reply) {
        connection = reply.connectionId
        rows = reply.bankAccounts.map { Row(id: $0.id, name: $0.name, isLinked: $0.linked) }
        eligible = reply.eligibleAccounts.map {
            Option(id: $0.id, name: $0.path.split(separator: ":").suffix(2).joined(separator: " \u{203A} "))
        }
        let free = rows.filter { !$0.isLinked }
        if free.count == 1, eligible.count == 1 { choices[free[0].id] = .account(eligible[0].id) }
        step = .choosing
    }

    // MARK: German banks

    /// As typed. The PIN is let go of as soon as the bank has answered.
    public struct German: Equatable, Sendable {
        public var bank = ""
        public var address = ""
        public var user = ""
        public var customer = ""
        public var pin = ""
        public var keepsPin = false

        public init() {}

        public var isComplete: Bool { bank.count { $0.isNumber } == 8 && ![address, user, pin].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
    }

    public var german = German()

    /// The bank with the number that was typed, when the list has it. Then nobody has to know its address.
    public var germanBank: GermanBankList.Bank? { germanBanks?[german.bank] }

    public var canConnectGerman: Bool {
        var typed = german
        if let germanBank { typed.address = germanBank.address }
        return typed.isComplete && !isWorking
    }

    public func connectGerman() async {
        guard canConnectGerman else { return }
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        do {
            let reply = try await tools.call(ConnectGermanBank(
                bank: german.bank, address: germanBank?.address ?? german.address, user: german.user, customer: german.customer, pin: german.pin, keepsPin: german.keepsPin))
            german = German()
            take(reply)
        } catch {
            german.pin = ""
            problem = Self.explanation(of: error)
        }
    }

    public func choice(for id: String) -> Choice? { choices[id] }
    public func choose(_ choice: Choice?, for id: String) {
        choices[id] = choice
        if let index = rows.firstIndex(where: { $0.id == id }) { rows[index].problem = nil }
    }

    /// One account in the book for each at the bank, so nothing is counted twice.
    public func options(for id: String) -> [Option] {
        let taken = Set(choices.filter { $0.key != id }.values)
        return eligible.filter { !taken.contains(.account($0.id)) }
    }

    public func link() async {
        guard canLink, let connection else { return }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        var hasNew = false
        for index in rows.indices where !rows[index].isLinked {
            guard let choice = choices[rows[index].id] else { continue }
            do {
                let account = try await account(for: choice, named: rows[index].name)
                // Made once, also when the link itself has to be tried again.
                choices[rows[index].id] = .account(account)
                _ = try await tools.call(CreateBankLink(
                    connectionId: connection, simplefinAccountId: rows[index].id, accountId: account))
                rows[index].isLinked = true
                rows[index].problem = nil
                hasNew = true
            } catch {
                rows[index].problem = Self.explanation(of: error)
            }
        }
        if !rows.contains(where: { $0.problem != nil }) { step = .done }
        if hasNew { await onLinked() }
    }

    private func account(for choice: Choice, named name: String) async throws -> Guid {
        switch choice {
        case .account(let id): id
        case .newBank: try await tools.call(AddBankAccount(name: name, isCard: false)).accountId
        case .newCard: try await tools.call(AddBankAccount(name: name, isCard: true)).accountId
        }
    }

    private static func explanation(of error: any Error) -> String {
        switch LoadTrouble(error) {
        case .offline: say("No connection. Try again when you are online.")
        case .serverBusy: say("Saldima is not answering. Try again in a minute.")
        case .refused(let message): message
        default: say("That did not work. Please try again.")
        }
    }
}
