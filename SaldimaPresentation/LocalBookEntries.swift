// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Entries made, changed and removed by hand.
extension LocalBook {
    func createEntry(_ call: CreateEntry) async throws -> CreateEntry.Reply {
        let store = try opened().store
        if try await store.transactions().contains(where: { $0.guid == call.id }) { return .init(transactionId: call.id) }
        try await checkIsOpen(call.date.rawValue, in: store)
        let description = Self.tidy(call.description)
        guard !description.isEmpty else { throw Self.invalid(say("Add a description.")) }
        let own = try await currency(of: store), code = call.currency ?? own
        let splits = try await checked(call.sides, in: store, as: code), prices = try await prices(of: splits, on: call.date, in: store, as: code)
        try await saving {
            _ = try await store.post(
                date: call.date.rawValue, description: description, splits: splits, number: Self.tidy(call.number),
                notes: Self.tidy(call.notes), as: call.id, currency: code == own ? nil : code, prices: prices, ids: ids)
        }
        return .init(transactionId: call.id)
    }

    /// The sides of something new, if they are fit for the book.
    /// Without a currency, all of it has to be in the book's own.
    func checked(_ sides: [EntrySide], in store: BookStore, as code: String? = nil) async throws -> [StoredSplit] {
        guard sides.count >= 2, Set(sides.map(\.accountId)).count >= 2 else { throw Self.invalid(say("Choose two different accounts.")) }
        let units = try await check(sides.map(\.accountId), in: store, anyCurrency: code != nil)
        let own = try await currency(of: store)
        let splits = try sides.map { side in
            let value = try Self.money(side.amount, code ?? own)
            return StoredSplit(
                accountGuid: side.accountId, value: value, memo: Self.tidy(side.memo),
                quantity: try code.flatMap { try Self.quantity(of: side, value, in: units[side.accountId], as: $0) })
        }
        guard splits.allSatisfy({ $0.value.num != 0 }) else { throw Self.invalid(say("The amount must be more than zero.")) }
        guard try splits.reduce(Money.zero, { try Self.sum($0, $1.value) }).num == 0 else { throw Self.unequal }
        return splits
    }

    /// What the account gets. Nil when that is the value.
    private static func quantity(of side: EntrySide, _ value: Money, in unit: String?, as code: String) throws -> Money? {
        guard let unit, unit != code else { return nil }
        guard let typed = side.quantity, let own = try? money(typed, unit), own.num.signum() == value.num.signum() else {
            throw invalid(say("Enter the amount in \(unit) too."))
        }
        return own
    }

    /// As many as were typed, to the smallest part that the account knows. They go the same way as the money.
    private static func shares(of side: EntrySide, _ value: Money, parts: Int64) throws -> Money {
        guard let typed = side.quantity, let count = try? Money.parseExact(typed.rawValue), let rounded = try? count.rounded(toFraction: parts), rounded.normalized() == count.normalized(),
              value.num == 0 || count.num.signum() == value.num.signum() else { throw invalid(say("Enter how many shares it is.")) }
        return rounded
    }

    /// What was paid for another currency says what it was worth that day.
    private func prices(of splits: [StoredSplit], on day: Day, in store: BookStore, as code: String) async throws -> [PriceDraft] {
        let own = try await currency(of: store), foreign = try await store.foreignAccounts()
        var sums: [String: (value: Money, quantity: Money)] = [:], found: [PriceDraft] = []
        for split in splits {
            guard let quantity = split.quantity else { continue }
            if foreign[split.accountGuid]?.isCurrency == false {
                // What one share cost, to a millionth.
                if split.value.num != 0, quantity.num != 0, let security = try await store.security(of: split.accountGuid), let price = Self.price(split.value, quantity) {
                    found.append(PriceDraft(commodity: .init(space: security.market, id: security.code), currency: .init(space: "CURRENCY", id: code), date: day.rawValue, type: "transaction", value: price))
                }
                continue
            }
            let there = foreign[split.accountGuid]?.code ?? own, before = sums[there] ?? (.zero, .zero)
            guard there != code else { continue }
            sums[there] = (try Self.sum(before.value, split.value), try Self.sum(before.quantity, quantity))
        }
        func unit(_ code: String) -> CommodityRef { .init(space: "CURRENCY", id: code) }
        for (there, sum) in sums.sorted(by: { $0.key < $1.key }) {
            // So much of the book's own currency for one of the other.
            let isOwn = there == own, (paid, got) = isOwn ? (sum.quantity, sum.value) : (sum.value, sum.quantity)
            let (top, isTooHigh) = paid.num.magnitude.multipliedReportingOverflow(by: got.denom.magnitude)
            let (bottom, isTooLow) = got.num.magnitude.multipliedReportingOverflow(by: paid.denom.magnitude)
            guard !isTooHigh, !isTooLow, bottom > 0, let num = Int64(exactly: top), let denom = Int64(exactly: bottom),
                  let value = try? Money(num: num, denom: denom).normalized(), value.num > 0 else { continue }
            found.append(PriceDraft(commodity: unit(isOwn ? code : there), currency: unit(isOwn ? there : code), date: day.rawValue, type: "transaction", value: value))
        }
        return found
    }

    private static func price(_ value: Money, _ count: Money) -> Money? {
        let top = Int128(value.num.magnitude) * Int128(count.denom.magnitude) * 1_000_000, bottom = Int128(value.denom.magnitude) * Int128(count.num.magnitude)
        guard let num = Int64(exactly: (top * 2 + bottom) / (bottom * 2)), num > 0 else { return nil }
        return try? Money(num: num, denom: 1_000_000).normalized()
    }

    func changeEntry(_ call: ChangeEntry) async throws -> ChangeEntry.Reply {
        let store = try opened().store
        let found = try await stored(call.transactionId, in: store)
        try await checkIsFree(found, in: store)
        try await checkIsOpen(call.date.rawValue, in: store)
        // It counts on the day that it was paid.
        if call.date.rawValue != found.date.prefix(10), try await store.isCashBasis() == true { try await checkPaysNothing(found, in: store) }
        let description = Self.tidy(call.description)
        guard !description.isEmpty || found.description.isEmpty else { throw Self.invalid(say("Add a description.")) }

        var changes: [SplitChange] = [], removed: Set<Guid> = [], added: [StoredSplit] = [], traded: [StoredSplit] = []
        let own = try await currency(of: store), was = try await store.currency(of: found.guid) ?? own, code = call.currency ?? was
        if let sides = call.sides {
            guard sides.count >= 2 else { throw Self.invalid(say("A transaction needs two sides.")) }
            // Its amount belongs to an invoice, which would no longer add up.
            guard found.lots.isEmpty || !Self.differ(sides, found, code) else {
                throw Self.invalid(say("This paid an invoice or a bill. Open that, take the payment back, and record it again."))
            }
            let shares = Set(try await store.foreignAccounts().filter { !$0.value.isCurrency }.keys)
            let units = try await units(in: store)
            let kept = Set(sides.compactMap(\.splitId))
            removed = Set(found.splits.compactMap(\.guid)).subtracting(kept)
            var accounts: [Guid] = [], total = Money.zero
            for side in sides {
                let value = try Self.money(side.amount, code), memo = Self.tidy(side.memo)
                let old = found.splits.first { $0.guid == side.splitId && side.splitId != nil }
                let isKept = old?.accountGuid == side.accountId && old?.value.normalized() == value.normalized() && code == was && side.quantity == nil
                let quantity: Money?
                if isKept { quantity = old?.quantity } else if shares.contains(side.accountId) {
                    quantity = try Self.shares(of: side, value, parts: try await store.shareParts(of: side.accountId))
                } else {
                    quantity = try Self.quantity(of: side, value, in: units[side.accountId], as: code)
                }
                total = try Self.sum(total, value)
                guard let id = side.splitId else {
                    guard value.num != 0 else { throw Self.invalid(say("The amount must be more than zero.")) }
                    added.append(StoredSplit(accountGuid: side.accountId, value: value, guid: ids.guid(), memo: memo, quantity: quantity))
                    traded.append(added[added.count - 1])
                    accounts.append(side.accountId)
                    continue
                }
                guard let split = found.splits.first(where: { $0.guid == id }) else {
                    throw ToolFailure(code: .conflict, message: say("This transaction has changed. Open it again."), retryable: false)
                }
                let isMoved = side.accountId != split.accountGuid, isOther = value.normalized() != split.value.normalized()
                    || (quantity ?? value).normalized() != (split.quantity ?? split.value).normalized() || code != was
                if isMoved { accounts.append(side.accountId) }
                if isMoved || isOther {
                    traded.append(StoredSplit(accountGuid: side.accountId, value: value, quantity: quantity))
                }
                if isMoved || isOther || memo != split.memo {
                    changes.append(SplitChange(guid: id, accountGuid: side.accountId, value: isOther ? value : split.value, memo: memo, quantity: quantity ?? (isOther ? value : split.value)))
                }
            }
            guard total.num == 0 else { throw Self.unequal }
            _ = try await check(accounts, in: store, anyCurrency: true, shares: true)
        }
        let (number, notes) = (call.number.map(Self.tidy), call.notes.map(Self.tidy))
        let (final, gone, new) = (changes, removed, added), prices = try await prices(of: traded, on: call.date, in: store, as: code), ids = ids
        try await saving {
            try await store.changeTransaction(
                found.guid, date: call.date.rawValue, description: description, splits: final, removing: gone, adding: new,
                number: number, notes: notes, currency: code == was ? nil : code, prices: prices, ids: ids)
        }
        return .init(transactionId: found.guid)
    }

    func voidEntry(_ call: VoidEntry) async throws -> VoidEntry.Reply {
        let store = try opened().store
        let found = try await stored(call.transactionId, in: store)
        try await checkIsFree(found, in: store)
        try await checkPaysNothing(found, in: store)
        let reason = Self.tidy(call.reason)
        guard !reason.isEmpty else { throw Self.invalid(say("Say why it is voided.")) }
        // "2027-06-16 09:30:00 +0000", as GnuCash writes a moment.
        let now = clock.now().formatted(.iso8601).replacing("T", with: " ").replacing("Z", with: " +0000")
        try await saving { try await store.voidTransaction(call.transactionId, reason: reason, voidTime: now) }
        return .init(transactionId: call.transactionId)
    }

    /// Also of one that is too old to be changed: that is what it is for.
    func reverseEntry(_ call: ReverseEntry) async throws -> ReverseEntry.Reply {
        let store = try opened().store, found = try await stored(call.transactionId, in: store)
        guard !found.voided, try await store.readOnlyReason(of: found.guid) == nil else {
            throw ToolFailure(code: .conflict, message: say("GnuCash has locked this transaction, so it cannot be changed."), retryable: false)
        }
        try await checkPaysNothing(found, in: store)
        guard try await store.reversal(of: found.guid) == nil else { throw Self.invalid(say("There is an entry already that reverses this one.")) }
        try await checkIsOpen(call.date.rawValue, in: store)
        let ids = ids
        let new = try await saving { try await store.reverse(found.guid, on: call.date.rawValue, ids: ids) }
        return .init(transactionId: new)
    }

    func setLink(_ call: SetLink) async throws -> SetLink.Reply {
        let store = try opened().store, found = try await stored(call.transactionId, in: store)
        try await checkIsFree(found, in: store)
        guard !PhoneBooks.isReceiptPath(found.docLink ?? "") else { throw Self.invalid(say("This entry has a photo of its receipt.")) }
        let link = try Self.webLink(call.link)
        try await saving { try await store.attachReceipt(link, to: found.guid) }
        return .init()
    }

    /// As typed, with or without "https://". Nil for nothing.
    static func webLink(_ typed: String) throws -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let link = text.contains("://") ? text : "https://" + text
        guard BookTransaction.page(link) != nil else { throw invalid(say("That is not the address of a web page.")) }
        return link
    }

    func unvoidEntry(_ id: Guid) async throws -> UnvoidEntry.Reply {
        let store = try opened().store
        let found = try await stored(id, in: store)
        guard found.voided else { throw Self.invalid(say("This transaction is not voided.")) }
        try await checkIsOpen(found.date, in: store)
        try await saving { try await store.unvoidTransaction(id) }
        return .init(transactionId: id)
    }

    func deleteEntry(_ id: Guid) async throws -> DeleteEntry.Reply {
        let store = try opened().store
        let found = try await stored(id, in: store)
        try await checkIsFree(found, in: store)
        try await checkPaysNothing(found, in: store)
        try await saving { try await store.deleteTransaction(id) }
        return .init(transactionId: id)
    }

    /// Without its payment, an invoice would say something else than the accounts.
    private func checkPaysNothing(_ found: StoredTransaction, in store: BookStore) async throws {
        guard !found.lots.isEmpty else { return }
        let all = try await store.documents()
        guard let paid = all.first(where: { $0.payments.contains { $0.id == found.guid } }) else { return }
        let whole = all.first { BookStore.isPart(paid, of: $0) } ?? paid
        throw Self.invalid(whole.kind.pick(
            say("This paid invoice \(whole.number). Open that and take the payment back."),
            say("This paid bill \(whole.number). Open that and take the payment back."),
            say("This paid expense voucher \(whole.number). Open that and take the payment back.")))
    }

    private static func differ(_ sides: [EntrySide], _ found: StoredTransaction, _ code: String) -> Bool {
        guard sides.count == found.splits.count else { return true }
        for side in sides {
            guard let split = found.splits.first(where: { $0.guid == side.splitId }), split.accountGuid == side.accountId,
                  let value = try? money(side.amount, code), value.normalized() == split.value.normalized() else { return true }
        }
        return false
    }

    /// To the smallest coin of its currency.
    private static func money(_ amount: Amount, _ code: String) throws -> Money {
        try Money.parseHalfUp(amount.rawValue, fraction: Money.coins(of: code))
    }
    static var unequal: ToolFailure { invalid(say("The two sides are not the same amount.")) }

    private static func tidy(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
    }

    func checkIsFree(_ found: StoredTransaction, in store: BookStore) async throws {
        guard !found.voided, try await store.readOnlyReason(of: found.guid) == nil else {
            throw ToolFailure(
                code: .conflict, message: say("GnuCash has locked this transaction, so it cannot be changed."), retryable: false)
        }
        try await checkIsOpen(found.date, in: store)
    }

    /// What each account is kept in.
    private func units(in store: BookStore) async throws -> [Guid: String] {
        let own = try await currency(of: store), foreign = try await store.foreignAccounts()
        return Dictionary(uniqueKeysWithValues: Self.flat(try await store.accounts()).map { ($0.account.guid, foreign[$0.account.guid]?.code ?? own) })
    }

    /// Every one can hold a transaction in the book's currency, or at least in one that is money. Says what they are kept in.
    @discardableResult
    func check(_ accounts: [Guid], in store: BookStore, anyCurrency: Bool = false, shares: Bool = false) async throws -> [Guid: String] {
        let foreign = try await store.foreignAccounts()
        for id in accounts {
            guard let account = try await store.account(id), account.accountType != "ROOT" else {
                throw ToolFailure(code: .notFound, message: say("That account is no longer in your book."), retryable: false)
            }
            guard !account.placeholder else {
                throw Self.invalid(say("\"\(account.name)\" only groups other accounts. Choose one inside it."))
            }
            guard foreign[id] == nil || anyCurrency && foreign[id]?.isCurrency == true || shares && foreign[id]?.isCurrency == false else {
                throw Self.invalid(say("\"\(account.name)\" is in another currency. That is not possible here yet."))
            }
        }
        return anyCurrency ? try await units(in: store) : [:]
    }
}
