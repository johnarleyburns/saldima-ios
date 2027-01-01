// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// What is written off over the years.
extension LocalBook {
    /// The entry for the year, as long as it is in the book and counts.
    private func entry(of year: Int, _ notes: TaxNotes, in store: BookStore) async throws -> StoredTransaction? {
        guard let id = notes.depreciated?[String(year)] else { return nil }
        return try await store.transactions().first { $0.guid == id && !$0.voided }
    }

    func assets(_ year: Int) async throws -> ListAssets.Reply {
        let store = try opened().store, notes = try taxNotes(), all = notes.assets ?? []
        let found = try Depreciation(of: all, in: year)
        var total = Money.zero
        let cards = try all.sorted { ($0.since, $0.name) < ($1.since, $1.name) }.map { asset in
            let part = found.parts[asset.id], before = part?.before ?? .zero, now = part?.now ?? .zero
            total = try Money.add(total, now)
            return ListAssets.Card(asset: asset, before: try Self.cents(before), now: try Self.cents(now), sum: try Self.cents(Money.add(before, now)))
        }
        let entered = try await entry(of: year, notes, in: store).map { entry in
            try Self.cents(entry.splits.filter { $0.value.num > 0 }.reduce(Money.zero) { try Money.add($0, $1.value) })
        }
        return .init(currency: try await currency(of: store), assets: cards, total: try Self.cents(total), entered: entered, isMidQuarter: found.isMidQuarter)
    }

    func saveAsset(_ asset: DepreciatedAsset) async throws -> SaveAsset.Reply {
        let store = try opened().store, types = Dictionary(Self.flat(try await store.accounts()).map { ($0.account.guid, $0.account.accountType) }) { first, _ in first }
        var asset = asset
        asset.name = Self.short(asset.name)
        guard !asset.name.isEmpty else { throw Self.invalid(say("Enter a name.")) }
        guard asset.cost.num > 0, asset.atOnce.num >= 0 else { throw Self.invalid(say("The amount must be more than zero.")) }
        guard Day(asset.since) != nil, asset.until.map({ $0 >= asset.since && Day($0) != nil }) ?? true else { throw Self.invalid(say("The last day is before the first one.")) }
        guard types[asset.expense] == "EXPENSE", types[asset.writtenOff] == "ASSET" else { throw Self.invalid(say("Choose an account.")) }
        (asset.years, asset.allowance) = (min(max(asset.years, 1), 100), min(max(asset.allowance, 0), 100))
        // One that is too large for the sums says so now, and not each time the page opens.
        guard (try? Depreciation(of: [asset], in: 9_999)) != nil else { throw Self.invalid(say("The amounts are too large.")) }
        var notes = try taxNotes()
        notes.assets = (notes.assets ?? []).filter { $0.id != asset.id } + [asset]
        try await save(notes)
        return .init()
    }

    func deleteAsset(_ id: Guid) async throws -> DeleteAsset.Reply {
        var notes = try taxNotes()
        notes.assets?.removeAll { $0.id == id }
        try await save(notes)
        return .init()
    }

    func enterDepreciation(_ year: Int) async throws -> EnterDepreciation.Reply {
        let store = try opened().store, last = "\(year)-12-31"
        var notes = try taxNotes()
        let found = try Depreciation(of: notes.assets ?? [], in: year)
        try await checkIsOpen(last, in: store)
        var splits: [StoredSplit] = []
        for asset in (notes.assets ?? []).sorted(by: { ($0.since, $0.name) < ($1.since, $1.name) }) {
            guard let now = found.parts[asset.id]?.now, now.num > 0 else { continue }
            splits.append(StoredSplit(accountGuid: asset.expense, value: now, memo: asset.name))
            splits.append(StoredSplit(accountGuid: asset.writtenOff, value: now.negated(), memo: asset.name))
        }
        let known = Set(Self.flat(try await store.accounts()).map(\.account.guid))
        guard splits.allSatisfy({ known.contains($0.accountGuid) }) else { throw Self.invalid(say("This account is no longer in your book")) }
        if let old = try await entry(of: year, notes, in: store) { _ = try await deleteEntry(old.guid) }
        notes.depreciated = notes.depreciated ?? [:]
        notes.depreciated?[String(year)] = nil
        if !splits.isEmpty {
            notes.depreciated?[String(year)] = try await saving { [splits, ids] in
                try await store.post(date: last, description: say("Depreciation") + " \(year)", splits: splits, ids: ids)
            }
        }
        try await save(notes)
        return .init()
    }
}
