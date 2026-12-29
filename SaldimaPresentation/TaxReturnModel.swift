// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Who files the American tax return, and on which line each account goes.
@MainActor
@Observable
public final class TaxReturnModel {
    public struct Form: Equatable, Identifiable, Sendable {
        public let title: String
        public let lines: [TaxLine]
        public var id: String { title }
    }

    public private(set) var trouble: LoadTrouble?
    public var problem: String?
    public private(set) var isWorking = false
    /// As it is typed.
    public var filer = ""
    private var reply: GetTaxReturn.Reply?
    private let tools: any ToolCaller
    private let changed: @MainActor () async -> Void

    public init(tools: any ToolCaller, changed: @escaping @MainActor () async -> Void) { (self.tools, self.changed) = (tools, changed) }

    public var isKnown: Bool { reply != nil }
    public var kind: TaxFilerKind { reply?.kind ?? .person }
    public func accounts(ofIncome isIncome: Bool) -> [GetTaxReturn.Account] { reply?.accounts.filter { $0.isIncome == isIncome } ?? [] }
    public func account(_ id: Guid) -> GetTaxReturn.Account? { reply?.accounts.first { $0.id == id } }

    public func load() async {
        do {
            let new = try await tools.call(GetTaxReturn())
            if filer.isEmpty || filer == reply?.filer { filer = new.filer }
            (reply, trouble) = (new, nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: Words

    public static func name(of kind: TaxFilerKind) -> String {
        switch kind {
        case .person: say("A person (Form 1040)")
        case .partnership: say("A partnership (Form 1065)")
        case .corporation: say("A corporation (Form 1120)")
        case .smallCorporation: say("An S corporation (Form 1120-S)")
        case .nobody: say("No return", about: "who files taxes")
        }
    }

    /// Where the account goes, as in "Schedule C: Advertising".
    public func words(_ account: GetTaxReturn.Account) -> String {
        guard let place = account.place else { return "" }
        guard !place.code.isEmpty else { return say("On the return, but without a line") }
        guard !kind.isBusiness, let line = Int(place.code).flatMap(TaxLine.of) else { return ReportModel.title(ofTax: place.code, isKnown: false) }
        return line.form + (place.copy > 1 ? " (\(place.copy))" : "") + ": " + line.name
    }

    /// The lines that an account can go on, form by form. A word finds a name, a form or a number.
    public func forms(for account: GetTaxReturn.Account, matching word: String = "") -> [Form] {
        let word = word.trimmingCharacters(in: .whitespaces)
        var forms: [Form] = []
        for line in TaxLine.all where account.isIncome ? line.takesIncome : line.takesExpenses {
            guard word.isEmpty || "\(line.form) \(line.name) \(line.code)".localizedStandardContains(word) else { continue }
            if let last = forms.last, last.title == line.form {
                forms[forms.count - 1] = Form(title: last.title, lines: last.lines + [line])
            } else {
                forms.append(Form(title: line.form, lines: [line]))
            }
        }
        return forms
    }

    // MARK: Changes

    public func saveFiler(kind: TaxFilerKind? = nil) async {
        let kind = kind ?? self.kind
        guard let reply, filer != reply.filer || kind != reply.kind else { return }
        await save { try await self.tools.call(SaveTaxFiler(self.filer, kind: kind)) }
    }

    public func place(_ place: TaxPlace?, for account: Guid) async {
        guard self.account(account)?.place != place else { return }
        await save { try await self.tools.call(SaveTaxPlace(account, place: place)) }
    }

    private func save<Reply>(_ work: () async throws -> Reply) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await work()
            problem = nil
            await load()
            await changed()
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
        }
    }
}
