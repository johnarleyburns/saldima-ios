// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Numbers the accounts inside another, or gives them all the same settings.
@MainActor
@Observable
public final class AccountsInsideModel {
    public enum Choice: CaseIterable, Sendable {
        case asIs, yes, no

        public var title: String {
            switch self {
            case .asIs: say("Leave as it is")
            case .yes: say("Yes")
            case .no: say("No")
            }
        }

        fileprivate var value: Bool? { self == .asIs ? nil : self == .yes }
    }

    public enum ColorChoice: CaseIterable, Sendable {
        case asIs, given, removed

        public var title: String {
            switch self {
            case .asIs: say("Leave as it is")
            case .given: say("Choose a color")
            case .removed: say("No color")
            }
        }
    }

    public var prefix: String
    public var interval = 10
    public var digits = 3
    public var colorChoice = ColorChoice.asIs
    public var color: AccountColor
    public var replacesColors = false
    public var isGroup = Choice.asIs
    public var isHidden = Choice.asIs

    public private(set) var problem: String?
    public private(set) var isWorking = false
    public private(set) var isDone = false

    /// Right inside it, not further down.
    public let count: Int
    private let account: Guid
    private let tools: any ToolCaller
    private let changed: @MainActor () async -> Void

    init(_ account: Guid, card: AccountCard, count: Int, tools: any ToolCaller, changed: @escaping @MainActor () async -> Void) {
        (self.account, self.count, self.tools, self.changed) = (account, count, tools, changed)
        (prefix, color) = (card.code, card.color ?? .usual)
    }

    private var numbering: AccountNumbering {
        AccountNumbering(prefix: prefix.filter { !$0.isNewline }.trimmed, interval: interval, digits: digits, count: count)
    }

    /// Enough for the last number.
    public var allowedDigits: ClosedRange<Int> {
        let most = AccountNumbering.widths.upperBound
        return min(AccountNumbering(prefix: "", interval: interval, digits: 1, count: count).digits, most)...most
    }
    public var shownDigits: Int {
        get { numbering.digits }
        set { digits = newValue }
    }

    /// The first number and the last one.
    public var examples: [String] { count > 1 ? [numbering.number(0), numbering.number(count - 1)] : [numbering.number(0)] }
    public var canNumber: Bool { !isWorking && count > 0 && AccountNumbering.intervals.contains(interval) }
    public var canPassOn: Bool { !isWorking && (colorChoice != .asIs || isGroup != .asIs || isHidden != .asIs) }

    public func number() async {
        guard canNumber else { return }
        let numbers = numbering
        await run { [self] in _ = try await tools.call(NumberAccounts(inside: account, prefix: numbers.prefix, interval: numbers.interval, digits: numbers.digits)) }
    }

    public func passOn() async {
        guard canPassOn else { return }
        let call = PassOnToAccounts(
            from: account, changesColor: colorChoice != .asIs, color: colorChoice == .given ? color : nil, replacesColors: replacesColors, isGroup: isGroup.value,
            isHidden: isHidden.value)
        await run { [self] in _ = try await tools.call(call) }
    }

    private func run(_ work: @MainActor () async throws -> Void) async {
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        do { try await work() } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
            return
        }
        await changed()
        isDone = true
    }
}

extension String {
    fileprivate var trimmed: String { String(drop(while: \.isWhitespace).reversed().drop(while: \.isWhitespace).reversed()) }
}
