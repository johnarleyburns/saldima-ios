// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Customers, vendors, invoices and bills.
extension LocalBook {
    func business(_ kind: BusinessKind) async throws -> ListBusiness.Reply {
        let store = try opened().store
        let currency = try await currency(of: store)
        let partners = try await store.partners(kind)
        let documents = try await store.documents().filter { $0.kind == kind }
        guard !partners.isEmpty || !documents.isEmpty else { return .init(currency: currency, documents: [], partners: []) }
        let names = Dictionary(uniqueKeysWithValues: partners.map { ($0.id, $0.fields.name) })
        let accounts = Dictionary(uniqueKeysWithValues: Self.flat(try await store.accounts()).map { ($0.account.guid, $0.account.name) })
        return .init(
            currency: currency,
            documents: try documents.compactMap { found in
                // One in another currency would be shown with the wrong sign for its money.
                guard found.currency == currency, let opened = Day(found.opened) else { return nil }
                let sign: Int64 = found.isCreditNote ? -1 : 1
                return .init(
                    id: found.id, number: found.number, partnerId: found.partner, partnerName: names[found.partner] ?? "",
                    opened: opened, posted: found.posted.flatMap(Day.init), due: found.due.flatMap(Day.init),
                    reference: found.reference, notes: found.notes, isCreditNote: found.isCreditNote,
                    total: try found.total.map { try Self.cents(sign < 0 ? $0.negated() : $0) }, open: try Self.cents(found.open),
                    lines: try found.lines.map { line in
                        let count = sign < 0 ? line.quantity.negated() : line.quantity
                        return .init(
                            id: line.guid, date: Day(line.day) ?? opened, text: line.text, quantity: Self.plain(count) ?? "?",
                            price: Self.plain(line.price) ?? "?", amount: try Self.cents(sign < 0 ? line.amount().negated() : line.amount()),
                            accountId: line.account)
                    },
                    payments: try found.payments.compactMap { payment in
                        guard let day = Day(payment.day) else { return nil }
                        return .init(
                            id: payment.id, date: day, amount: try Self.cents(payment.amount),
                            account: payment.account.flatMap { accounts[$0] } ?? "")
                    },
                    canEdit: found.posted == nil && !found.isCreditNote
                        && found.lines.allSatisfy { !$0.hasTaxOrDiscount && Self.plain($0.quantity) != nil && Self.plain($0.price) != nil })
            },
            partners: partners.map { .init(id: $0.id, number: $0.number, card: Self.card($0.fields), isActive: $0.fields.isActive) })
    }

    func saveDocument(_ call: SaveDocument) async throws -> BusinessDone {
        let store = try opened().store
        let fields = try await fields(call, in: store)
        try await checked {
            var fields = fields
            if case .new(let card, let number) = call.partner {
                // Trying again, or typing a name that is there already, adds no second one.
                let name = Self.short(card.name).lowercased()
                let known = try await store.partners(call.kind).first { $0.fields.name.lowercased() == name }?.id
                if let known {
                    fields.partner = known
                } else {
                    fields.partner = try await store.addPartner(call.kind, Self.fields(card), number: Self.short(number), ids: self.ids)
                }
            }
            try await store.saveDraft(call.kind, fields, as: call.id, ids: self.ids)
        }
        return .init(id: call.id)
    }

    private func fields(_ call: SaveDocument, in store: BookStore) async throws -> BookStore.DocumentFields {
        let old = try await store.documents()
        let known = old.first { $0.id == call.id }
        // One that was left empty keeps what it was given.
        let number = Self.short(call.number).isEmpty ? known?.number ?? "" : Self.short(call.number)
        guard number.isEmpty || !old.contains(where: { $0.kind == call.kind && $0.number == number && $0.id != call.id }) else {
            throw Self.invalid("There is another \(call.kind.rawValue) with the number \(number).")
        }
        var partner = call.id, terms = known?.terms
        switch call.partner {
        case .known(let id):
            guard let found = try await store.partners(call.kind).first(where: { $0.id == id }) else { throw Self.gone(call.kind) }
            partner = id
            if known == nil { terms = found.terms }
        case .new(let card, _):
            guard !Self.short(card.name).isEmpty else { throw Self.nameless(call.kind) }
        }
        let lines = try call.lines.map { line in
            guard let quantity = InvoiceNumber.money(line.quantity), let price = InvoiceNumber.money(line.price) else {
                throw Self.invalid("\"\(line.text)\" needs a quantity and a price.")
            }
            let before = known?.lines.first { $0.guid != nil && $0.guid == line.id }
            return DocumentLine(
                guid: line.id, day: line.date.rawValue, text: Self.short(line.text), action: before?.action ?? Self.short(line.action),
                quantity: quantity, price: price, account: line.accountId)
        }
        return .init(
            partner: partner, number: number, opened: call.opened.rawValue, reference: Self.short(call.reference),
            notes: Self.short(call.notes), terms: terms, lines: lines)
    }

    func moveDocument(_ call: MoveDocument) async throws -> BusinessDone {
        let store = try opened().store
        switch call.step {
        case .post(let day, let due):
            let kind = try await find(call.id, in: store).kind
            try await checked {
                let account = try await self.holder(kind, in: store)
                try await store.post(document: call.id, on: day.rawValue, due: due.rawValue, account: account, ids: self.ids)
            }
        case .unpost: try await checked { try await store.unpost(document: call.id) }
        case .delete: try await checked { try await store.deleteDraft(call.id) }
        }
        return .init(id: call.id)
    }

    func pay(_ call: PayDocument) async throws -> BusinessDone {
        let store = try opened().store
        let amount = try Money.parseHalfUp(call.amount.rawValue, fraction: 100)
        try await checked {
            try await store.pay(
                document: call.id, amount, on: call.date.rawValue, account: call.accountId, number: Self.short(call.number),
                memo: Self.short(call.memo), as: call.paymentId, ids: self.ids)
        }
        return .init(id: call.paymentId)
    }

    func savePartner(_ call: SavePartner) async throws -> BusinessDone {
        let store = try opened().store
        var known: Partner?
        for kind in BusinessKind.allCases where known == nil { known = try await store.partners(kind).first { $0.id == call.id } }
        guard let known else { throw Self.gone(.invoice) }
        try await checked {
            guard let card = call.card else { return try await store.deletePartner(call.id) }
            var fields = Self.fields(card)
            fields.isActive = known.fields.isActive
            try await store.changePartner(call.id, fields)
        }
        return .init(id: call.id)
    }

    func importDocuments(_ call: ImportDocuments) async throws -> ImportDocuments.Reply {
        let store = try opened().store
        var new: [BookStore.NewDocument] = []
        let drafts = Set(try await store.documents().filter { $0.posted == nil }.map(\.id))
        for item in call.items {
            let fields = try await fields(item.document, in: store)
            let owner: BookStore.NewDocument.Owner = switch item.document.partner {
            case .known(let id): .known(id)
            case .new(let card, let number): .new(Self.fields(card), number: Self.short(number))
            }
            new.append(.init(
                owner: owner, fields: fields, replaces: drafts.contains(item.document.id) ? item.document.id : nil,
                posting: item.posting.map { ($0.on.rawValue, $0.due.rawValue) }))
        }
        let all = new
        try await checked {
            let account = all.contains { $0.posting != nil } ? try await self.holder(call.kind, in: store) : nil
            try await store.add(all, call.kind, account: account, ids: self.ids)
        }
        return .init(count: all.count)
    }

    // MARK: Helpers

    /// "Accounts Receivable" or "Accounts Payable": the one used last, any other, or a new one.
    private func holder(_ kind: BusinessKind, in store: BookStore) async throws -> Guid {
        let foreign = try await store.foreignAccounts()
        let all = Self.flat(try await store.accounts()).map(\.account)
        let usable = Set(all.filter { $0.accountType == kind.accountType && !$0.placeholder && foreign[$0.guid] == nil }.map(\.guid))
        let used = try await store.documents().filter { $0.kind == kind && $0.posted != nil }.max { ($0.posted ?? "") < ($1.posted ?? "") }
        if let account = used?.account, usable.contains(account) { return account }
        if let account = all.first(where: { usable.contains($0.guid) }) { return account.guid }
        let top = all.first { $0.accountType == (kind == .invoice ? "ASSET" : "LIABILITY") }
        return try await store.createAccount(
            .init(
                name: kind == .invoice ? "Accounts Receivable" : "Accounts Payable",
                type: kind == .invoice ? .receivable : .payable, parentGuid: top?.guid), ids: ids)
    }

    private func find(_ id: Guid, in store: BookStore) async throws -> BusinessDocument {
        guard let found = try await store.documents().first(where: { $0.id == id }) else {
            throw ToolFailure(code: .notFound, message: "It is no longer in your book.", retryable: false)
        }
        return found
    }

    /// Says what the book refuses, in words.
    private func checked(_ work: () async throws -> Void) async throws {
        let refusal: BusinessError? = try await saving {
            do {
                try await work()
                return nil
            } catch let error as BusinessError {
                return error
            }
        }
        guard let refusal else { return }
        throw switch refusal {
        case .unknownDocument, .unknownPartner:
            ToolFailure(code: .notFound, message: "It is no longer in your book.", retryable: false)
        case .nameMissing: Self.invalid("Enter a name.")
        case .partnerInUse: Self.invalid("There are invoices or bills with this name, so it cannot be deleted.")
        case .posted: Self.invalid("It is posted. Take that back first.")
        case .notPosted: Self.invalid("It is a draft. Post it first.")
        case .noLines: Self.invalid("Add a line first.")
        case .lineWithoutAccount: Self.invalid("Every line needs a category.")
        case .taxOrDiscount: Self.invalid("It has sales tax or a discount, so only desktop GnuCash can post it for now.")
        case .otherCurrency: Self.invalid("It is in another currency. That is not possible here yet.")
        case .hasPayments: Self.invalid("It has payments. Delete those first.")
        case .tooMuch: Self.invalid("That is more than what is open.")
        case .nothingToPay: Self.invalid("There is nothing left to pay.")
        case .wrongAccount: Self.invalid("Choose a bank account, a card or cash.")
        }
    }

    private static func gone(_ kind: BusinessKind) -> ToolFailure {
        ToolFailure(
            code: .notFound, message: "That \(kind == .invoice ? "customer" : "vendor") is no longer in your book.", retryable: false)
    }

    private static func nameless(_ kind: BusinessKind) -> ToolFailure {
        invalid(kind == .invoice ? "Choose a customer." : "Choose a vendor.")
    }

    private static func short(_ text: String) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000)) }

    private static func fields(_ card: PartnerCard) -> PartnerFields {
        PartnerFields(
            name: short(card.name), contact: short(card.contact), address: card.address.prefix(4).map(short), phone: short(card.phone),
            email: short(card.email), notes: short(card.notes))
    }

    private static func card(_ fields: PartnerFields) -> PartnerCard {
        var address = fields.address
        while address.last?.isEmpty == true { address.removeLast() }
        return PartnerCard(
            name: fields.name, contact: fields.contact, address: address, phone: fields.phone, email: fields.email, notes: fields.notes)
    }

    /// "1.5". Nil for a third, say, which no decimal can write.
    private static func plain(_ money: Money) -> String? {
        let value = money.normalized()
        for fraction in [Int64(1), 10, 100, 1_000, 10_000, 100_000, 1_000_000] where fraction % value.denom == 0 {
            return try? value.formatted(fraction: fraction)
        }
        return nil
    }
}

/// How quantities and prices are typed: "1.5", "1,234.50".
enum InvoiceNumber {
    static func money(_ text: String) -> Money? { InvoiceFile.number(text) }
}
