// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Sending money through a German bank: one transfer at a time, seen in full first, and always confirmed at the bank.
extension LocalBook {
    private static let mostKept = 200

    func listTransfers() async throws -> ListTransfers.Reply {
        let (book, store) = try opened()
        let record = try record(of: book)
        let names = Dictionary(uniqueKeysWithValues: Self.flat(try await store.accounts()).map { ($0.account.guid, $0.account.name) })
        var sources: [ListTransfers.Source] = []
        for link in record.links {
            guard let name = names[link.account], let address = try? await keys.address(for: link.connection), GermanBank.isOne(address) else { continue }
            sources.append(.init(id: link.id, accountId: link.account, accountName: name, bankAccountName: link.name))
        }
        return .init(sources: sources, sent: try (record.payments ?? []).reversed().compactMap { one in
            guard let amount = Amount(one.amount) else { return nil }
            return .init(
                id: one.id, accountId: one.account, at: try instant(one.at), payee: one.payee, iban: one.iban, amount: amount, text: one.text, categoryId: one.category, isCertain: one.isCertain)
        })
    }

    func forgetTransfer(_ id: Guid) async throws -> ListTransfers.Reply {
        try change(try opened().id) { $0.payments?.removeAll { $0.id == id } }
        return try await listTransfers()
    }

    func sendTransfer(_ call: SendTransfer) async throws -> SendTransfer.Reply {
        let (book, store) = try opened()
        guard let iban = Iban(call.iban) else { throw Self.invalid(say("This account number (IBAN) is not right. Please check it.")) }
        guard let money = try? Money.parseExact(call.amount.rawValue).rounded(toFraction: 100), money.num > 0, try money.written() == Money.parseExact(call.amount.rawValue).written(),
              let transfer = FinTSTransfer(payee: call.payee, iban: iban, cents: money.num, text: call.text, number: "SAL" + call.id.rawValue)
        else { throw Self.invalid(say("The amount must be more than zero.")) }
        let record = try record(of: book)
        guard let link = record.links.first(where: { $0.id == call.linkId }), let address = try? await keys.address(for: link.connection), let bank = GermanBank(address) else {
            throw Self.invalid(say("That bank account is no longer linked."))
        }
        guard record.payments?.contains(where: { $0.id == call.id }) != true else { throw Self.invalid(TransferModel.unsure) }
        // What cannot go into the book is said before the money is gone.
        let entry = try await entry(for: call, transfer, from: link.account, in: store)

        let visit: GermanVisit
        switch await self.visit(bank, link.connection) {
        case .success(let found): visit = found
        case .failure(let trouble): throw Self.invalid(trouble.message)
        }
        do {
            guard let account = visit.accounts[link.bankAccount] else { throw FinTSTrouble.refused(say("The bank does not show this account any more.")) }
            let payment = BankRecord.Payment(
                id: call.id, account: link.account, at: clock.now(), payee: transfer.payee, iban: iban.text, amount: try money.written(), text: transfer.text, category: call.categoryId, isCertain: false)
            try change(book) { $0.payments = Array((($0.payments ?? []) + [payment]).suffix(Self.mostKept)) }
            try await send(transfer, from: account, visit)
            await visit.dialog.end()
        } catch {
            await visit.dialog.end()
            // It stays on the list.
            if error as? FinTSTrouble == .uncertain { return .init(isCertain: false, transactionId: nil) }
            try change(book) { $0.payments?.removeAll { $0.id == call.id } }
            switch error {
            case let trouble as FinTSTrouble: throw Self.invalid(Self.words(for: trouble, bank.name))
            case is CancellationError: throw Self.invalid(say("It was not confirmed, so nothing was sent."))
            default: throw error
            }
        }
        try change(book) { record in
            if let index = record.payments?.firstIndex(where: { $0.id == call.id }) { record.payments?[index].isCertain = true }
        }
        // The money is on its way, whatever becomes of this.
        guard let entry, (try? await createEntry(entry)) != nil else { return .init(isCertain: true, transactionId: nil) }
        return .init(isCertain: true, transactionId: entry.id)
    }

    private func entry(for call: SendTransfer, _ transfer: FinTSTransfer, from account: Guid, in store: BookStore) async throws -> CreateEntry? {
        guard let category = call.categoryId else { return nil }
        guard let out = Amount("-" + call.amount.rawValue) else { throw Self.invalid(say("The amount must be more than zero.")) }
        let isOwn = try await currency(of: store) == "EUR", today = when.dayOf(clock.now())
        let entry = CreateEntry(
            id: ids.guid(), date: today, description: transfer.payee, notes: transfer.text, currency: isOwn ? nil : "EUR",
            sides: [.init(accountId: account, amount: out), .init(accountId: category, amount: call.amount)])
        _ = try await checked(entry.sides, in: store, as: isOwn ? "EUR" : entry.currency)
        try await checkIsOpen(today.rawValue, in: store)
        return entry
    }

    private func send(_ transfer: FinTSTransfer, from account: FinTSAccount, _ visit: GermanVisit) async throws {
        guard let asker else { throw CancellationError() }
        let (dialog, bank) = (visit.dialog, visit.bank.name)
        var next = try await dialog.pay(transfer, from: account, pause: wait)
        if case .check(let check) = next {
            _ = try await asker.ask(.payee(transfer.payee, check), of: bank)
            next = try await dialog.goOn()
        }
        guard case .confirm(let challenge, let check) = next else { return }
        let text = [
            check?.result == .match ? say("The name belongs to this account.") : "", check?.result == .match ? check?.notice ?? "" : "",
            say("Compare the amount and the account number with what your bank shows before you confirm."), challenge.text,
        ].filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard challenge.isDecoupled else {
            let tan = try await asker.ask(.tan(text: text, picture: challenge.picture), of: bank)
            return try await dialog.release(tan: tan, pause: wait)
        }
        await asker.startWaiting(text, for: bank)
        do {
            try await dialog.release { [wait] seconds in
                try await wait(seconds)
                try await asker.checkWaiting()
            }
            await asker.stopWaiting()
        } catch {
            await asker.stopWaiting()
            throw error
        }
    }
}
