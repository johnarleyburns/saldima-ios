// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// What is kept in the Keychain for a bank that is asked over FinTS, in the place where others have an address.
struct GermanBank: Codable, Equatable, Sendable {
    var access: FinTSAccess
    /// Only when the person wants it kept.
    var pin: String?
    var name: String

    private static let mark = "fints:"

    init(access: FinTSAccess, pin: String?, name: String) { (self.access, self.pin, self.name) = (access, pin, name) }

    init?(_ kept: String) {
        guard kept.hasPrefix(Self.mark), let found = try? JSONDecoder().decode(Self.self, from: Data(kept.dropFirst(Self.mark.count).utf8)) else { return nil }
        self = found
    }

    var kept: String { get throws { Self.mark + String(decoding: try JSONEncoder().encode(self), as: UTF8.self) } }

    static func isOne(_ kept: String) -> Bool { kept.hasPrefix(mark) }
}

struct GermanTrouble: Error, Equatable, Sendable { let message: String }

/// Signed in, for as long as it takes to look at every account.
struct GermanVisit: Sendable {
    let dialog: FinTSDialog
    let bank: GermanBank
    let accounts: [String: FinTSAccount]
}

extension LocalBook {
    // MARK: Linking

    func connectGerman(_ call: ConnectGermanBank) async throws -> ClaimSimplefinToken.Reply {
        let (book, store) = try opened()
        let number = call.bank.filter(\.isNumber), user = call.user.trimmingCharacters(in: .whitespacesAndNewlines)
        guard number.count == 8 else { throw Self.invalid(say("A German bank number has eight digits.")) }
        var text = call.address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let address = URL(string: text), address.scheme == "https", address.host()?.contains(".") == true else {
            throw Self.invalid(say("Enter the FinTS address of your bank. It starts with https:// and stands on the bank's help pages."))
        }
        guard !user.isEmpty, !call.pin.isEmpty else { throw Self.invalid(say("Enter your user name and PIN for online banking.")) }
        guard let asker else { throw Self.invalid(Self.words(for: .noRegistration, "")) }
        let eligible = try await postable(in: store).filter { Self.linkable.contains($0.account.accountType) }
        let access = FinTSAccess(bank: number, address: address, user: user, customer: call.customer.trimmingCharacters(in: .whitespacesAndNewlines))
        let dialog = FinTSDialog(access, pin: call.pin, product: registration, transport: transport, clock: clock)
        do {
            let methods = try await dialog.methods(), given = await dialog.name, name = given.isEmpty ? say("Bank \(number)") : given
            var method = methods[0]
            if methods.count > 1, let place = Int(try await asker.ask(.method(methods.map(\.name)), of: name)), methods.indices.contains(place) { method = methods[place] }
            await dialog.choose(method, medium: nil)
            if method.needsMedium {
                let media = try await dialog.media()
                var medium = media.first
                if media.count > 1, let place = Int(try await asker.ask(.device(media), of: name)), media.indices.contains(place) { medium = media[place] }
                await dialog.choose(method, medium: medium)
            }
            try await signIn(dialog, name)
            let found = await dialog.accounts
            await dialog.end()
            guard !found.isEmpty else { throw FinTSTrouble.refused(say("Your bank did not name any accounts.")) }
            let connection = ids.guid(), bank = GermanBank(access: await dialog.access, pin: call.keepsPin ? call.pin : nil, name: name)
            do {
                try await keys.keep(try bank.kept, for: connection)
            } catch {
                throw ToolFailure(code: .internal, message: say("This iPhone could not keep the connection safely. Does it have a passcode?"), retryable: false)
            }
            return try await remember(connection, found.map { ($0.id, Self.name($0, name)) }, in: book, eligible: eligible)
        } catch {
            await dialog.end()
            switch error {
            case let trouble as FinTSTrouble: throw ToolFailure(code: trouble == .unreachable ? .bankUnreachable : .invalidArgument, message: Self.words(for: trouble, say("Your bank")), retryable: trouble == .unreachable)
            case is CancellationError: throw Self.invalid(say("It was not confirmed, so nothing was linked."))
            default: throw error
            }
        }
    }

    private static func name(_ account: FinTSAccount, _ bank: String) -> String {
        [bank, account.name.isEmpty ? account.owner : account.name, account.iban.isEmpty ? account.number : "\u{2026}" + account.iban.suffix(4)].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func signIn(_ dialog: FinTSDialog, _ bank: String) async throws {
        if case .confirm(let challenge) = try await dialog.open() { _ = try await settle(challenge, dialog, bank) }
    }

    private func settle(_ challenge: FinTSChallenge, _ dialog: FinTSDialog, _ bank: String) async throws -> FinTSDialog.Found? {
        guard let asker else { throw CancellationError() }
        guard challenge.isDecoupled else {
            let tan = try await asker.ask(.tan(text: challenge.text, picture: challenge.picture), of: bank)
            return try await dialog.confirm(challenge, tan: tan) { _ in }
        }
        await asker.startWaiting(challenge.text, for: bank)
        do {
            let found = try await dialog.confirm(challenge) { [wait] seconds in
                try await wait(seconds)
                try await asker.checkWaiting()
            }
            await asker.stopWaiting()
            return found
        } catch {
            await asker.stopWaiting()
            throw error
        }
    }

    // MARK: Refreshing

    func fetch(
        _ link: BankRecord.Link, from bank: GermanBank, of book: String, start: Int, now: Date, _ visits: inout [Guid: Result<GermanVisit, GermanTrouble>]
    ) async -> SyncBankLinks.Reply.Result {
        let visit: Result<GermanVisit, GermanTrouble>
        if let known = visits[link.connection] { visit = known } else {
            visit = await self.visit(bank, link.connection)
            visits[link.connection] = visit
        }
        do {
            let visit = try visit.get()
            guard let account = visit.accounts[link.bankAccount] else { throw FinTSTrouble.refused(say("The bank does not show this account any more.")) }
            // Longer ago than this, many banks answer nothing, or only once.
            let short = Int(now.timeIntervalSince1970) - 89 * 86_400
            var from = start, statement: FinTSDialog.Statement
            do {
                statement = try await entries(of: account, visit, from: from)
            } catch FinTSTrouble.refused where start < short {
                from = short
                statement = try await entries(of: account, visit, from: from)
            }
            let rows = try rows(statement, for: link), since = Date(timeIntervalSince1970: TimeInterval(from))
            let new = try change(book) { record in
                guard let index = record.links.firstIndex(where: { $0.id == link.id }) else { return 0 }
                record.links[index].since = min(record.links[index].since ?? since, since)
                record.links[index].checkedAt = now
                if !rows.isEmpty { record.links[index].foundAt = now }
                return record.add(rows)
            }
            let before = try record(of: book).pending(link.id)
            try await settle(book)
            return .init(linkId: link.id, status: .synced, new: max(0, new - (before - (try record(of: book).pending(link.id)))))
        } catch {
            return .init(linkId: link.id, status: .failed, new: 0, message: Self.message(error, bank.name))
        }
    }

    func visit(_ bank: GermanBank, _ connection: Guid) async -> Result<GermanVisit, GermanTrouble> {
        var dialog: FinTSDialog?
        do {
            guard let asker else { throw FinTSTrouble.noRegistration }
            let pin = if let kept = bank.pin { kept } else { try await asker.ask(.pin, of: bank.name) }
            let new = FinTSDialog(bank.access, pin: pin, product: registration, transport: transport, clock: clock)
            dialog = new
            try await signIn(new, bank.name)
            let accounts = Dictionary(await new.accounts.map { ($0.id, $0) }, uniquingKeysWith: { one, _ in one })
            return .success(.init(dialog: new, bank: bank, accounts: accounts))
        } catch {
            await dialog?.end()
            // Three wrong ones lock the person out of the bank, so a wrong one is never sent again by itself.
            if error as? FinTSTrouble == .wrongPin, bank.pin != nil {
                var changed = bank
                changed.pin = nil
                if let kept = try? changed.kept { try? await keys.keep(kept, for: connection) }
            }
            return .failure(GermanTrouble(message: Self.message(error, bank.name)))
        }
    }

    private func entries(of account: FinTSAccount, _ visit: GermanVisit, from start: Int) async throws -> FinTSDialog.Statement {
        var found = try await visit.dialog.entries(of: account, from: Date(timeIntervalSince1970: TimeInterval(start)).formatted(.iso8601.year().month().day()))
        for _ in 0..<5 {
            switch found {
            case .statement(let statement): return statement
            case .confirm(let challenge):
                guard let next = try await settle(challenge, visit.dialog, visit.bank.name) else { throw FinTSTrouble.broken }
                found = next
            }
        }
        throw FinTSTrouble.broken
    }

    private func rows(_ statement: FinTSDialog.Statement, for link: BankRecord.Link) throws -> [BankRecord.Row] {
        let files: [Data] = switch statement {
        case .mt940(let data): [data]
        case .camt(let documents): documents
        }
        var alike: [String: Int] = [:]
        return try files.flatMap { file -> [StatementFile.Row] in
            // Without any entries there is nothing to read, and that is not a mistake.
            let text = String(decoding: file, as: UTF8.self)
            guard text.contains(":61:") || text.contains("Ntry>") else { return [] }
            do { return try StatementFile(file, named: "FinTS", dayFirst: true).rows } catch { throw FinTSTrouble.broken }
        }.map { row in
            let amount = try row.amount.written(), contents = "fints:\(row.date):\(amount):\(row.text)"
            // The bank gives no numbers of its own. Two coffees on one day are two purchases.
            alike[contents, default: 0] += 1
            return .init(
                id: ids.guid(), link: link.id, bankId: Self.digest(Data(contents.utf8)) + "#\(alike[contents, default: 1])", date: row.date, amount: amount,
                payee: String(row.text.prefix(500)), status: .pending)
        }
    }

    private static func message(_ error: any Error, _ bank: String) -> String {
        switch error {
        case let trouble as GermanTrouble: trouble.message
        case let trouble as FinTSTrouble: words(for: trouble, bank)
        case is CancellationError: say("It was not confirmed, so nothing was fetched.")
        default: say("That was not saved. Please try again.")
        }
    }

    static func words(for trouble: FinTSTrouble, _ bank: String) -> String {
        switch trouble {
        case .noRegistration: say("This copy of Saldima was built without a registration for German banks. Statements from your bank can still be imported.")
        case .unreachable: say("\(bank) didn't answer. Try again shortly.")
        case .broken: say("The bank sent something that could not be read. Try again later.")
        case .wrongPin: say("The bank does not accept this user name or PIN. Please check it: after three wrong tries, banks lock the access.")
        case .blocked: say("The bank has locked this access. Unlock it in your online banking first.")
        case .unknownProduct: say("This bank does not know Saldima yet. German banks take new apps in one after the other, which can take some weeks. Please try again later.")
        case .wrongTan: say("The bank did not accept that TAN. Please try again.")
        case .tooLate: say("It was not confirmed in time. Please try again.")
        case .uncertain: TransferModel.unsure
        case .refused(let words): say("The bank says: \(words)")
        }
    }
}
