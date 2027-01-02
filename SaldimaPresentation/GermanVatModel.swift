// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Which accounts count on the German return for value added tax.
@MainActor
@Observable
public final class GermanVatModel {
    public struct Section: Equatable, Identifiable, Sendable {
        /// The letter and words of the form.
        public let title: String
        public let lines: [VatLine]
        public var id: String { title }
    }

    public private(set) var trouble: LoadTrouble?
    public private(set) var problem: String?
    public private(set) var isWorking = false
    public private(set) var accounts: [GetVatPlaces.Account]?
    private let tools: any ToolCaller
    private let changed: @MainActor () async -> Void

    public init(tools: any ToolCaller, changed: @escaping @MainActor () async -> Void) { (self.tools, self.changed) = (tools, changed) }

    public func accounts(on side: GetTaxReturn.Account.Side) -> [GetVatPlaces.Account] { accounts?.filter { $0.side == side } ?? [] }
    public func account(_ id: Guid) -> GetVatPlaces.Account? { accounts?.first { $0.id == id } }

    public func load() async {
        do {
            (accounts, trouble) = (try await tools.call(GetVatPlaces()).accounts, nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    public static func words(_ line: VatLine) -> String { "\(line.id)  \(line.name)" }
    public static func words(of number: Int) -> String { VatLine.of(number).map(words) ?? String(number) }

    /// A word finds a name or a number.
    public func sections(matching word: String = "") -> [Section] {
        let word = word.trimmingCharacters(in: .whitespaces)
        return VatLine.sections.compactMap { letter, name in
            let lines = VatLine.all.filter { $0.section == letter && (word.isEmpty || Self.words($0).localizedStandardContains(word)) }
            return lines.isEmpty ? nil : Section(title: "\(letter). \(name)", lines: lines)
        }
    }

    public func place(_ number: Int?, for account: Guid) async {
        guard !isWorking, self.account(account)?.number != number else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await tools.call(SaveVatPlace(account, number: number))
            problem = nil
            await load()
            await changed()
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
        }
    }
}
