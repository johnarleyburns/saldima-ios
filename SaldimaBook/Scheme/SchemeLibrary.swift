// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// The words with which a report file asks for the book. They are those that GnuCash's manual and its own list of
/// names give, and each does what the program answers when it is asked (Fixtures/scheme/book.scm). None can write.
struct SchemeLibrary {
    let desk: SchemeDesk
    let machine: SchemeMachine

    func add() throws {
        accounts()
        splits()
        entries()
        commodities()
        numbers()
        printing()
        dates()
        queries()
        trade()
        plans()
        SchemeOptions(desk: desk, machine: machine).add()
        SchemePages(desk: desk, machine: machine).add()
        SchemeMore(desk: desk, machine: machine).add()
        _ = try machine.run(SchemeReports.text)
        _ = try machine.run(SchemeMore.text)
    }

    // MARK: What a value has to be

    static func thing<Kind: SchemeThing>(_ value: SchemeValue, _ kind: Kind.Type, _ name: String) throws -> Kind {
        guard case .thing(let thing) = value, let found = thing as? Kind else { throw SchemeError.wrongType(name, value) }
        return found
    }

    /// Nothing is an empty list, as in the program.
    static func maybe(_ thing: SchemeThing?) -> SchemeValue { thing.map(SchemeValue.thing) ?? .null }
    static func maybe<Kind: SchemeThing>(_ value: SchemeValue, _ kind: Kind.Type) -> Kind? { if case .thing(let thing) = value { thing as? Kind } else { nil } }
    static func value(_ money: Money) -> SchemeValue { (try? SchemeNumbers.exact(Int128(money.num), Int128(max(money.denom, 1)))) ?? .int(0) }

    func ask<Kind: SchemeThing>(_ name: String, _ kind: Kind.Type, _ answer: @escaping (Kind) throws -> SchemeValue) {
        machine.define(name, 1, 1) { values, _ in try answer(Self.thing(values[0], kind, name)) }
    }

    /// The same about whatever is there, and `usual` about nothing.
    func ask<Kind: SchemeThing>(_ name: String, _ kind: Kind.Type, or usual: SchemeValue, _ answer: @escaping (Kind) throws -> SchemeValue) {
        machine.define(name, 1, 1) { values, _ in try Self.maybe(values[0], kind).map(answer) ?? usual }
    }

    // MARK: Accounts

    private func accounts() {
        let desk = desk
        machine.define("gnc-get-current-book", 0, 0) { _, _ in .thing(desk.wholeBook) }
        for name in ["gnc-get-current-root-account", "gnc-book-get-root-account"] { machine.define(name, 0, 1) { _, _ in .thing(desk.root) } }
        for (place, type) in SchemeDesk.types.enumerated() { machine.define("ACCT-TYPE-" + type, .int(place)) }
        for (name, place) in [("CHECKING", 0), ("SAVINGS", 0), ("MONEYMRKT", 0), ("CREDITLINE", 3), ("INVALID", -1), ("NONE", -1)] { machine.define("ACCT-TYPE-" + name, .int(place)) }
        func number(_ type: String) -> SchemeValue { .int(SchemeDesk.types.firstIndex(of: type) ?? -1) }
        func list(_ accounts: [SchemeAccount]) -> SchemeValue { .list(accounts.map(SchemeValue.thing)) }

        ask("xaccAccountGetName", SchemeAccount.self, or: .text("")) { .text($0.row.name) }
        ask("xaccAccountGetCode", SchemeAccount.self, or: .text("")) { .text($0.row.code) }
        ask("xaccAccountGetDescription", SchemeAccount.self, or: .text("")) { .text($0.row.description) }
        ask("xaccAccountGetNotes", SchemeAccount.self, or: .text("")) { .text($0.row.notes) }
        ask("xaccAccountGetColor", SchemeAccount.self, or: .text("")) { .text($0.row.color) }
        ask("xaccAccountGetType", SchemeAccount.self, or: .int(-1)) { number($0.row.type) }
        ask("xaccAccountGetPlaceholder", SchemeAccount.self) { .bool($0.row.isPlaceholder) }
        ask("xaccAccountGetHidden", SchemeAccount.self) { .bool($0.row.isHidden) }
        ask("xaccAccountIsHidden", SchemeAccount.self) { account in
            var one: SchemeAccount? = account
            while let now = one { if now.row.isHidden { return .bool(true) } else { one = now.parent } }
            return .bool(false)
        }
        ask("xaccAccountGetTaxRelated", SchemeAccount.self) { .bool($0.row.isTaxRelated) }
        ask("xaccAccountIsPriced", SchemeAccount.self) { .bool(["STOCK", "MUTUAL", "CURRENCY"].contains($0.row.type)) }
        ask("xaccAccountGetCommodity", SchemeAccount.self, or: .null) { $0.isRoot ? .null : .thing(desk.commodity($0.row.commodity)) }
        ask("xaccAccountGetCommoditySCU", SchemeAccount.self) { .int(desk.commodity($0.row.commodity).fraction) }
        ask("xaccAccountGetSplitList", SchemeAccount.self, or: .null) { .list($0.splits.map(SchemeValue.thing)) }
        ask("xaccAccountGetSplitsSize", SchemeAccount.self) { .int($0.splits.count) }
        ask("gncAccountGetGUID", SchemeAccount.self) { .text($0.row.guid.description) }
        ask("gnc-account-get-full-name", SchemeAccount.self, or: .text("")) { .text($0.fullName) }
        ask("gnc-account-get-parent", SchemeAccount.self, or: .null) { Self.maybe($0.parent) }
        ask("gnc-account-is-root", SchemeAccount.self) { .bool($0.isRoot) }
        machine.define("gnc-account-get-root", 1, 1) { _, _ in .thing(desk.root) }
        ask("gnc-account-n-children", SchemeAccount.self) { .int($0.children.count) }
        ask("gnc-account-n-descendants", SchemeAccount.self) { .int($0.descendants.count) }
        ask("gnc-account-get-current-depth", SchemeAccount.self) { .int($0.path.count) }
        ask("gnc-account-get-tree-depth", SchemeAccount.self) { account in
            func depth(_ one: SchemeAccount) -> Int { 1 + (one.children.map(depth).max() ?? 0) }
            return .int(depth(account))
        }
        let families: [(String, (SchemeAccount) -> [SchemeAccount])] = [("children", \.unsorted), ("children-sorted", \.children), ("descendants", \.unsortedDescendants), ("descendants-sorted", \.descendants)]
        for (name, family) in families { ask("gnc-account-get-" + name, SchemeAccount.self, or: .null) { list(family($0)) } }
        machine.define("gnc-account-nth-child", 2, 2) { values, _ in
            let children = try Self.thing(values[0], SchemeAccount.self, "gnc-account-nth-child").children, place = try SchemeBuiltins.int(values[1], "gnc-account-nth-child")
            return Self.maybe(children.indices.contains(place) ? children[place] : nil)
        }
        machine.define("gnc-account-has-ancestor", 2, 2) { values, _ in
            let account = try Self.thing(values[0], SchemeAccount.self, "gnc-account-has-ancestor"), other = try Self.thing(values[1], SchemeAccount.self, "gnc-account-has-ancestor")
            return .bool(account !== other && (account.path.contains { $0 === other } || other.isRoot))
        }
        let finders: [(String, (SchemeAccount, String) -> Bool)] = [
            ("gnc-account-lookup-by-name", { $0.row.name == $1 }), ("gnc-account-lookup-by-code", { $0.row.code == $1 }), ("gnc-account-lookup-by-full-name", { $0.fullName == $1 }),
        ]
        for (name, fits) in finders {
            machine.define(name, 2, 2) { values, _ in
                let text = try SchemeBuiltins.string(values[1], name).text
                return try Self.maybe(Self.thing(values[0], SchemeAccount.self, name).descendants.first { fits($0, text) })
            }
        }
        machine.define("xaccAccountLookup", 1, 2) { values, _ in
            try Self.maybe(Guid(SchemeBuiltins.string(values[0], "xaccAccountLookup").text).flatMap { desk.accounts[$0] })
        }
        machine.define("%account?", 1, 1) { values, _ in .bool(Self.maybe(values[0], SchemeAccount.self) != nil) }
        machine.define("gnc-get-account-separator-string", 0, 0) { _, _ in .text(SchemeDesk.separator) }
        machine.define("xaccAccountTypeEnumAsString", 1, 1) { values, _ in
            let place = try SchemeBuiltins.int(values[0], "xaccAccountTypeEnumAsString")
            return .text(SchemeDesk.types.indices.contains(place) ? SchemeDesk.types[place] : "")
        }
        let kinds = ["Bank", "Cash", "Asset", "Credit Card", "Liability", "Stock", "Mutual Fund", "Currency", "Income", "Expense", "Equity", "A/Receivable", "A/Payable", "Root", "Trading"]
        machine.define("xaccAccountGetTypeStr", 1, 1) { values, _ in
            let place = try SchemeBuiltins.int(values[0], "xaccAccountGetTypeStr")
            return .text(kinds.indices.contains(place) ? kinds[place] : "")
        }
        machine.define("xaccAccountIsAssetLiabType", 1, 1) { values, _ in .bool(try [0, 1, 2, 3, 4, 5, 6, 7, 11, 12].contains(SchemeBuiltins.int(values[0], "xaccAccountIsAssetLiabType"))) }
        machine.define("xaccAccountIsAPARType", 1, 1) { values, _ in .bool(try [11, 12].contains(SchemeBuiltins.int(values[0], "xaccAccountIsAPARType"))) }
        ask("gnc-reverse-balance", SchemeAccount.self) { .bool(["CREDIT", "LIABILITY", "EQUITY", "INCOME", "PAYABLE"].contains($0.row.type)) }

        ask("xaccAccountGetBalance", SchemeAccount.self) { $0.splits.last?.balance(.all) ?? .int(0) }
        ask("xaccAccountGetClearedBalance", SchemeAccount.self) { $0.splits.last?.balance(.cleared) ?? .int(0) }
        ask("xaccAccountGetReconciledBalance", SchemeAccount.self) { $0.splits.last?.balance(.reconciled) ?? .int(0) }
        let today = SchemeDates.end(desk.book.now)
        ask("xaccAccountGetPresentBalance", SchemeAccount.self) { Self.last($0, today)?.balance(.all) ?? .int(0) }
        machine.define("xaccAccountGetBalanceAsOfDate", 2, 2) { values, _ in
            try Self.last(Self.thing(values[0], SchemeAccount.self, "xaccAccountGetBalanceAsOfDate"), SchemeBuiltins.int(values[1], "xaccAccountGetBalanceAsOfDate"))?.balance(.all) ?? .int(0)
        }
        // Of its own currency only: another one would need a rate, and that is what the exchange functions are for.
        machine.define("%tree-balance", 2, 2) { values, _ in
            let account = try Self.thing(values[0], SchemeAccount.self, "balance"), time = try SchemeBuiltins.int(values[1], "balance")
            return try ([account] + account.descendants).filter { $0.row.commodity == account.row.commodity }
                .reduce(.int(0)) { try SchemeNumbers.work(.add, $0, Self.last($1, time)?.balance(.all) ?? .int(0), "balance") }
        }
        machine.define("gnc:string-locale<?", 2, 2) { values, _ in
            let (one, other) = try (SchemeBuiltins.string(values[0], "string-locale<?").text, SchemeBuiltins.string(values[1], "string-locale<?").text)
            return .bool(one.compare(other, options: [.caseInsensitive], locale: desk.locale) == .orderedAscending)
        }
        machine.define("gnc:string-locale>?", 2, 2) { values, _ in
            let (one, other) = try (SchemeBuiltins.string(values[0], "string-locale>?").text, SchemeBuiltins.string(values[1], "string-locale>?").text)
            return .bool(one.compare(other, options: [.caseInsensitive], locale: desk.locale) == .orderedDescending)
        }
    }

    /// The last split up to a moment.
    static func last(_ account: SchemeAccount, _ time: Int) -> SchemeSplit? {
        var low = 0, high = account.splits.count
        while low < high {
            let middle = (low + high) / 2
            if account.splits[middle].entry.posted <= time { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : account.splits[low - 1]
    }

    // MARK: Splits

    private func splits() {
        ask("xaccSplitGetAmount", SchemeSplit.self, or: .int(0)) { Self.value($0.amount) }
        ask("xaccSplitGetValue", SchemeSplit.self, or: .int(0)) { Self.value($0.row.value) }
        ask("xaccSplitGetSharePrice", SchemeSplit.self) { split in
            let amount = Self.value(split.amount), value = Self.value(split.row.value)
            if split.amount.num == 0 { return .int(split.row.value.num == 0 ? split.entry.row.voided ? 0 : 1 : 0) }
            return try SchemeNumbers.work(.divide, value, amount, "xaccSplitGetSharePrice")
        }
        ask("xaccSplitGetBalance", SchemeSplit.self) { $0.balance(.all) }
        ask("xaccSplitGetClearedBalance", SchemeSplit.self) { $0.balance(.cleared) }
        ask("xaccSplitGetReconciledBalance", SchemeSplit.self) { $0.balance(.reconciled) }
        ask("xaccSplitGetNoclosingBalance", SchemeSplit.self) { $0.balance(.withoutClosing) }
        ask("xaccSplitGetMemo", SchemeSplit.self, or: .text("")) { .text($0.row.memo) }
        ask("xaccSplitGetAction", SchemeSplit.self, or: .text("")) { .text($0.action) }
        ask("xaccSplitGetReconcile", SchemeSplit.self, or: .character(" ")) { .character($0.state.unicodeScalars.first ?? "n") }
        ask("xaccSplitGetDateReconciled", SchemeSplit.self) { .int($0.reconciledOn) }
        ask("xaccSplitGetAccount", SchemeSplit.self, or: .null) { .thing($0.account) }
        ask("xaccSplitGetParent", SchemeSplit.self, or: .null) { .thing($0.entry) }
        ask("gncSplitGetGUID", SchemeSplit.self) { .text($0.guid) }
        ask("xaccSplitGetOtherSplit", SchemeSplit.self, or: .null) { Self.maybe($0.other) }
        func across(_ split: SchemeSplit, _ text: (SchemeAccount) -> String, or many: String) -> SchemeValue { .text(split.other.map { text($0.account) } ?? many) }
        ask("xaccSplitGetCorrAccountName", SchemeSplit.self) { across($0, \.row.name, or: "-- Split Transaction --") }
        ask("xaccSplitGetCorrAccountFullName", SchemeSplit.self) { across($0, \.fullName, or: "-- Split Transaction --") }
        ask("xaccSplitGetCorrAccountCode", SchemeSplit.self) { across($0, \.row.code, or: "Split") }
        for (name, state) in [("CREC", "c"), ("FREC", "f"), ("NREC", "n"), ("VREC", "v"), ("YREC", "y")] { machine.define(name, .character(state.unicodeScalars.first ?? "n")) }
    }

    // MARK: Entries

    private func entries() {
        let desk = desk
        ask("xaccTransGetDate", SchemeEntry.self) { .int($0.posted) }
        ask("xaccTransRetDatePosted", SchemeEntry.self) { .int($0.posted) }
        ask("xaccTransGetDateEntered", SchemeEntry.self) { .int($0.entered) }
        ask("xaccTransRetDateEntered", SchemeEntry.self) { .int($0.entered) }
        ask("xaccTransGetNum", SchemeEntry.self, or: .text("")) { .text($0.row.number) }
        ask("xaccTransGetDescription", SchemeEntry.self, or: .text("")) { .text($0.row.description) }
        ask("xaccTransGetNotes", SchemeEntry.self, or: .text("")) { .text($0.row.notes) }
        ask("xaccTransGetDocLink", SchemeEntry.self, or: .text("")) { .text($0.row.docLink ?? "") }
        ask("xaccTransGetVoidStatus", SchemeEntry.self) { .bool($0.row.voided) }
        ask("xaccTransGetVoidReason", SchemeEntry.self) { .text($0.row.voidReason ?? "") }
        ask("xaccTransGetIsClosingTxn", SchemeEntry.self) { .bool($0.row.isClosing) }
        ask("xaccTransGetReadOnly", SchemeEntry.self) { _ in .text("") }
        ask("xaccTransGetTxnType", SchemeEntry.self) { .character($0.rest.kind.unicodeScalars.first ?? "\0") }
        for (name, letter) in [("NONE", "\0"), ("INVOICE", "I"), ("PAYMENT", "P"), ("LINK", "L")] { machine.define("TXN-TYPE-" + name, .character(letter.unicodeScalars.first ?? "\0")) }
        ask("xaccTransCountSplits", SchemeEntry.self) { .int($0.splits.count) }
        ask("xaccTransGetSplitList", SchemeEntry.self, or: .null) { .list($0.splits.map(SchemeValue.thing)) }
        ask("xaccTransGetCurrency", SchemeEntry.self) { .thing(desk.currency(of: $0)) }
        ask("gncTransGetGUID", SchemeEntry.self) { .text($0.row.guid.description) }
        ask("gnc:split-voided?", SchemeSplit.self) { .bool($0.entry.row.voided) }
        machine.define("xaccTransGetSplit", 2, 2) { values, _ in
            let splits = try Self.thing(values[0], SchemeEntry.self, "xaccTransGetSplit").splits, place = try SchemeBuiltins.int(values[1], "xaccTransGetSplit")
            return Self.maybe(splits.indices.contains(place) ? splits[place] : nil)
        }
        // Whether the action of a split takes the place of the number is a choice of the book that the app always leaves off.
        machine.define("gnc-get-num-action", 2, 2) { values, _ in
            .text(Self.maybe(values[0], SchemeEntry.self)?.row.number ?? Self.maybe(values[1], SchemeSplit.self)?.action ?? "")
        }
        machine.define("gnc-get-action-num", 2, 2) { values, _ in
            .text(Self.maybe(values[1], SchemeSplit.self)?.action ?? Self.maybe(values[0], SchemeEntry.self)?.row.number ?? "")
        }
    }

    // MARK: Currencies and prices

    private func commodities() {
        let desk = desk
        ask("gnc-commodity-get-mnemonic", SchemeCommodity.self, or: .text("")) { .text($0.ref.id) }
        ask("gnc-commodity-get-namespace", SchemeCommodity.self, or: .text("")) { .text($0.ref.space) }
        ask("gnc-commodity-get-fullname", SchemeCommodity.self, or: .text("")) { .text($0.fullName) }
        ask("gnc-commodity-get-printname", SchemeCommodity.self, or: .text("")) { .text("\($0.ref.id) (\($0.fullName))") }
        ask("gnc-commodity-get-unique-name", SchemeCommodity.self, or: .text("")) { .text("\($0.ref.space)::\($0.ref.id)") }
        ask("gnc-commodity-get-fraction", SchemeCommodity.self) { .int($0.fraction) }
        ask("gnc-commodity-get-cusip", SchemeCommodity.self) { .text($0.number) }
        ask("gnc-commodity-get-nice-symbol", SchemeCommodity.self) { .text($0.shown) }
        ask("gnc-commodity-get-user-symbol", SchemeCommodity.self) { .text($0.symbol) }
        ask("gnc-commodity-get-default-symbol", SchemeCommodity.self) { .text(SchemeCommodity.symbols[$0.ref.id] ?? "") }
        ask("gnc-commodity-is-currency", SchemeCommodity.self, or: .bool(false)) { .bool($0.isCurrency) }
        ask("gnc-commodity-is-iso", SchemeCommodity.self, or: .bool(false)) { .bool($0.isCurrency) }
        for name in ["gnc-commodity-equiv", "gnc-commodity-equal"] {
            machine.define(name, 2, 2) { values, _ in .bool(Self.maybe(values[0], SchemeCommodity.self)?.ref == Self.maybe(values[1], SchemeCommodity.self)?.ref) }
        }
        for name in ["gnc-default-currency", "gnc-default-report-currency", "gnc-locale-default-currency", "gnc-account-or-default-currency"] {
            machine.define(name, 0, 2) { _, _ in .thing(desk.currency) }
        }
        machine.define("gnc-commodity-table-get-table", 1, 1) { _, _ in .thing(desk.commodities) }
        machine.define("gnc-commodity-table-lookup", 3, 3) { values, _ in
            try Self.maybe(desk.find(SchemeBuiltins.string(values[1], "gnc-commodity-table-lookup").text, SchemeBuiltins.string(values[2], "gnc-commodity-table-lookup").text))
        }
        machine.define("GNC-COMMODITY-NS-CURRENCY", .text("CURRENCY"))

        machine.define("gnc-pricedb-get-db", 1, 1) { _, _ in .thing(desk.pricesSource) }
        ask("gnc-price-get-value", SchemePrice.self, or: .int(0)) { Self.value($0.row.value) }
        ask("gnc-price-get-time64", SchemePrice.self) { .int($0.row.time) }
        ask("gnc-price-get-commodity", SchemePrice.self) { .thing(desk.commodity($0.row.commodity)) }
        ask("gnc-price-get-currency", SchemePrice.self) { .thing(desk.commodity($0.row.currency)) }
        for name in ["gnc-price-unref", "gnc-price-list-destroy", "gnc-price-ref"] { machine.define(name, 1, 1) { _, _ in .unspecified } }
        /// Those of one in the other.
        func prices(_ one: SchemeValue, _ other: SchemeValue, _ name: String) throws -> [SchemePrice] {
            let one = try Self.thing(one, SchemeCommodity.self, name).ref, other = try Self.thing(other, SchemeCommodity.self, name).ref
            return desk.prices.filter { ($0.row.commodity, $0.row.currency) == (one, other) || ($0.row.commodity, $0.row.currency) == (other, one) }
        }
        machine.define("gnc-pricedb-lookup-latest", 3, 3) { values, _ in try Self.maybe(prices(values[1], values[2], "gnc-pricedb-lookup-latest").last) }
        machine.define("gnc-pricedb-get-prices", 3, 3) { values, _ in
            let one = try Self.thing(values[1], SchemeCommodity.self, "gnc-pricedb-get-prices").ref
            return try .list(prices(values[1], values[2], "gnc-pricedb-get-prices").reversed().filter { $0.row.commodity == one }.map(SchemeValue.thing))
        }
        func nearest(_ found: [SchemePrice], _ time: Int) -> SchemePrice? { found.min { abs($0.row.time - time) < abs($1.row.time - time) } }
        for name in ["gnc-pricedb-lookup-nearest-in-time64", "gnc-pricedb-lookup-nearest-in-time-any-currency-t64"] {
            machine.define(name, 4, 4) { values, _ in try Self.maybe(nearest(prices(values[1], values[2], name), SchemeBuiltins.int(values[3], name))) }
        }
        for name in ["gnc-pricedb-lookup-latest-before-t64", "gnc-pricedb-lookup-nearest-before-t64"] {
            machine.define(name, 4, 4) { values, _ in
                let time = try SchemeBuiltins.int(values[3], name)
                return try Self.maybe(prices(values[1], values[2], name).last { $0.row.time <= time })
            }
        }
        /// How much of the other one of it is worth, also through a third.
        func rate(_ one: CommodityRef, _ other: CommodityRef, _ choose: ([SchemePrice]) -> SchemePrice?, _ mayGoAround: Bool = true) throws -> SchemeValue? {
            if one == other { return .int(1) }
            if let price = choose(desk.prices.filter { ($0.row.commodity, $0.row.currency) == (one, other) || ($0.row.commodity, $0.row.currency) == (other, one) }), price.row.value.num != 0 {
                let value = Self.value(price.row.value)
                return price.row.commodity == one ? value : try SchemeNumbers.work(.divide, .int(1), value, "rate")
            }
            guard mayGoAround else { return nil }
            for third in Set(desk.prices.flatMap { [$0.row.commodity, $0.row.currency] }).sorted(by: { ($0.space, $0.id) < ($1.space, $1.id) }) where third != one && third != other {
                if let first = try rate(one, third, choose, false), let second = try rate(third, other, choose, false) { return try SchemeNumbers.work(.multiply, first, second, "rate") }
            }
            return nil
        }
        /// (%rate one other time), and the latest when there is no time. #f when nothing is known.
        machine.define("%rate", 3, 3) { values, _ in
            let one = try Self.thing(values[0], SchemeCommodity.self, "rate").ref, other = try Self.thing(values[1], SchemeCommodity.self, "rate").ref
            if case .bool(false) = values[2] { return try rate(one, other, \.last) ?? .bool(false) }
            let time = try SchemeBuiltins.int(values[2], "rate")
            return try rate(one, other, { nearest($0, time) }) ?? .bool(false)
        }
        /// What was paid for all of one, in the other: (value . amount) of each split up to a time.
        machine.define("%trades", 3, 3) { values, _ in
            let one = try Self.thing(values[0], SchemeCommodity.self, "trades").ref, other = try Self.thing(values[1], SchemeCommodity.self, "trades").ref
            let time = values[2].isTrue ? try SchemeBuiltins.int(values[2], "trades") : Int.max
            return .list(desk.splits.filter {
                $0.account.row.commodity == one && desk.currency(of: $0.entry).ref == other && $0.entry.posted <= time && $0.account.row.type != "TRADING"
            }.map { .pair(SchemePair(Self.value($0.row.value), Self.value($0.amount))) })
        }
    }

    // MARK: Numbers

    /// How a fraction is brought to a denominator.
    static func convert(_ value: SchemeValue, to denominator: Int, how: Int) throws -> SchemeValue {
        guard denominator != 0 || how & 0xF0 == 0x50 else { return value }
        let modes: [Int: SchemeNumbers.Rounding] = [1: .down, 2: .up, 3: .toZero, 7: .nearest]
        var parts = Int128(denominator)
        if how & 0xF0 == 0x50 {
            // So many digits that count.
            let digits = how >> 8, size = abs(try SchemeNumbers.real(value, "gnc-numeric-convert"))
            guard size > 0, digits > 0 else { return .int(0) }
            let places = digits - 1 - Int(log10(size).rounded(.down))
            guard places > 0 else { return value }
            parts = (0..<min(places, 18)).reduce(1) { sum, _ in sum * 10 }
        }
        let scale = try SchemeNumbers.exact(parts), wide = try SchemeNumbers.work(.multiply, SchemeNumbers.toExact(value), scale, "gnc-numeric-convert")
        if let mode = modes[how & 0xF] { return try SchemeNumbers.work(.divide, SchemeNumbers.round(wide, mode, "gnc-numeric-convert"), scale, "gnc-numeric-convert") }
        // Half away from zero, or towards it.
        let half = try SchemeNumbers.exact(1, 2), isMinus = try SchemeNumbers.compare(wide, .int(0), "convert") == -1, size = isMinus ? try SchemeNumbers.work(.subtract, .int(0), wide, "convert") : wide
        let whole = how & 0xF == 5
            ? try SchemeNumbers.round(SchemeNumbers.work(.subtract, size, half, "convert"), .up, "convert") : try SchemeNumbers.round(SchemeNumbers.work(.add, size, half, "convert"), .down, "convert")
        return try SchemeNumbers.work(.divide, isMinus ? SchemeNumbers.work(.subtract, .int(0), whole, "convert") : whole, scale, "convert")
    }

    private func numbers() {
        let constants = [
            "GNC-RND-FLOOR": 1, "GNC-RND-CEIL": 2, "GNC-RND-TRUNC": 3, "GNC-RND-PROMOTE": 4, "GNC-RND-ROUND-HALF-DOWN": 5, "GNC-RND-ROUND-HALF-UP": 6, "GNC-RND-ROUND": 7, "GNC-RND-NEVER": 8,
        ]
        for (name, value) in constants {
            machine.define(name, .int(value))
            machine.define(name.replacing("GNC-RND", with: "GNC-HOW-RND"), .int(value))
        }
        for (name, value) in ["AUTO": 0, "REDUCE": 32, "LCD": 48, "FIXED": 64, "EXACT": 16] {
            machine.define("GNC-DENOM-" + name, .int(value))
            if value != 0 { machine.define("GNC-HOW-DENOM-" + name, .int(value)) }
        }
        machine.define("GNC-DENOM-SIGFIGS", 1, 1) { values, _ in .int(try SchemeBuiltins.int(values[0], "GNC-DENOM-SIGFIGS") << 8 | 0x50) }
        for (name, operation) in [("add", SchemeNumbers.Operation.add), ("sub", .subtract), ("mul", .multiply), ("div", .divide)] {
            machine.define("gnc-numeric-" + name, 4, 4) { values, _ in
                try Self.convert(
                    SchemeNumbers.work(operation, values[0], values[1], "gnc-numeric-" + name), to: SchemeBuiltins.int(values[2], name), how: SchemeBuiltins.int(values[3], name))
            }
            if operation != .divide, operation != .multiply {
                machine.define("gnc-numeric-\(name)-fixed", 2, 2) { values, _ in try SchemeNumbers.work(operation, values[0], values[1], name) }
            }
        }
        machine.define("gnc-numeric-convert", 3, 3) { values, _ in try Self.convert(values[0], to: SchemeBuiltins.int(values[1], "convert"), how: SchemeBuiltins.int(values[2], "convert")) }
        machine.define("double-to-gnc-numeric", 3, 3) { values, _ in try Self.convert(values[0], to: SchemeBuiltins.int(values[1], "convert"), how: SchemeBuiltins.int(values[2], "convert")) }
        machine.define("gnc-numeric-to-double", 1, 1) { values, _ in .real(try SchemeNumbers.real(values[0], "gnc-numeric-to-double")) }
        machine.define("gnc-numeric-num", 1, 1) { values, _ in
            guard let parts = SchemeNumbers.parts(values[0]) else { throw SchemeError.wrongType("gnc-numeric-num", values[0]) }
            return try SchemeNumbers.exact(parts.num)
        }
        machine.define("gnc-numeric-denom", 1, 1) { values, _ in
            guard let parts = SchemeNumbers.parts(values[0]) else { throw SchemeError.wrongType("gnc-numeric-denom", values[0]) }
            return try SchemeNumbers.exact(parts.denom)
        }
    }

    // MARK: Amounts as text

    /// Without a sign, "1,234.50". A fraction that no decimals can say stays one, unless it is rounded.
    static func digits(_ value: SchemeValue, places: Int, least: Int? = nil, isFixed: Bool = false) throws -> (isMinus: Bool, text: String) {
        guard var parts = SchemeNumbers.parts(try SchemeNumbers.toExact(value)) else { throw SchemeError.wrongType("xaccPrintAmount", value) }
        let isMinus = parts.num < 0
        func power(_ places: Int) -> UInt128 { (0..<places).reduce(1) { sum, _ in sum * 10 } }
        if isFixed, let rounded = SchemeNumbers.parts(try convert(.exact(parts), to: Int(power(min(places, 18))), how: 7)) { parts = rounded }
        var rest = parts.denom, twos = 0, fives = 0
        while rest % 2 == 0 { (rest, twos) = (rest / 2, twos + 1) }
        while rest % 5 == 0 { (rest, fives) = (rest / 5, fives + 1) }
        let size = parts.num.magnitude, all = parts.denom.magnitude
        var grouped = ""
        let whole = String(size / all)
        for (place, digit) in whole.enumerated() {
            if place > 0, (whole.count - place).isMultiple(of: 3) { grouped += "," }
            grouped.append(digit)
        }
        if rest != 1 || max(twos, fives) > 18 {
            return (isMinus, size < all ? "\(size)/\(all)" : "\(grouped) \(isMinus ? "-" : "+") \(size % all)/\(all)")
        }
        let used = max(least ?? places, twos, fives)
        guard used > 0 else { return (isMinus && size != 0, grouped) }
        let after = String(size % all * (power(used) / all))
        return (isMinus && size != 0, grouped + "." + String(repeating: "0", count: used - after.count) + after)
    }

    static func places(_ commodity: SchemeCommodity?) -> Int {
        guard let commodity, commodity.fraction > 0 else { return 2 }
        return Int(log10(Double(commodity.fraction)).rounded(.up))
    }

    /// As a page shows it: rounded, "-$5.00".
    static func text(_ amount: SchemeValue, _ commodity: SchemeCommodity?, isFixed: Bool) throws -> String {
        let (isMinus, text) = try digits(amount, places: places(commodity), least: commodity?.isCurrency == false ? 0 : nil, isFixed: isFixed)
        guard let commodity else { return (isMinus ? "-" : "") + text }
        return commodity.isCurrency ? (isMinus ? "-" : "") + commodity.mark + text : (isMinus ? "-" : "") + text + " " + commodity.shown
    }

    private func printing() {
        let desk = desk
        machine.define("gnc-default-print-info", 1, 1) { values, _ in .thing(SchemePrintInfo(desk.currency, Self.places(desk.currency), values[0].isTrue)) }
        machine.define("gnc-commodity-print-info", 2, 2) { values, _ in
            let commodity = Self.maybe(values[0], SchemeCommodity.self)
            return .thing(SchemePrintInfo(commodity, Self.places(commodity), values[1].isTrue))
        }
        machine.define("gnc-account-print-info", 2, 2) { values, _ in
            let commodity = Self.maybe(values[0], SchemeAccount.self).map { desk.commodity($0.row.commodity) }
            return .thing(SchemePrintInfo(commodity, Self.places(commodity), values[1].isTrue))
        }
        machine.define("gnc-split-amount-print-info", 2, 2) { values, _ in
            let commodity = Self.maybe(values[0], SchemeSplit.self).map { desk.commodity($0.account.row.commodity) }
            return .thing(SchemePrintInfo(commodity, Self.places(commodity), values[1].isTrue))
        }
        machine.define("gnc-share-print-info-places", 1, 1) { values, _ in .thing(SchemePrintInfo(nil, try SchemeBuiltins.int(values[0], "places"), false)) }
        machine.define("gnc-price-print-info", 2, 2) { values, _ in .thing(SchemePrintInfo(Self.maybe(values[0], SchemeCommodity.self), 4, values[1].isTrue)) }
        machine.define("xaccPrintAmount", 2, 2) { values, _ in
            let info = try Self.thing(values[1], SchemePrintInfo.self, "xaccPrintAmount")
            // Shares have as many decimals as they need, and those with a number of places have that many.
            let (isMinus, text) = try Self.digits(values[0], places: info.places, least: info.commodity?.isCurrency == false ? 0 : nil, isFixed: info.commodity == nil)
            guard info.showsSymbol, let commodity = info.commodity else { return .text((isMinus ? "-" : "") + text) }
            return .text((isMinus ? "-" : "") + (commodity.isCurrency ? commodity.mark + text : text + " " + commodity.shown))
        }
        /// (%amount commodity amount fixed?)
        machine.define("%amount", 3, 3) { values, _ in .text(try Self.text(values[1], Self.maybe(values[0], SchemeCommodity.self), isFixed: values[2].isTrue)) }
        for (name, key) in [
            ("gnc:*company-name*", OwnBusinessPart.name), ("gnc:*company-addy*", .address), ("gnc:*company-contact*", .contact), ("gnc:*company-phone*", .phone), ("gnc:*company-fax*", .fax),
            ("gnc:*company-email*", .email), ("gnc:*company-url*", .website), ("gnc:*company-id*", .taxNumber),
        ] { machine.define(name, .text(key.rawValue)) }
        machine.define("gnc:*business-label*", .text("Business"))
        machine.define("gnc:*tax-label*", .text("Tax"))
        machine.define("gnc:*tax-nr-label*", .text("Tax Number"))
        machine.define("gnc:company-info", 2, 2) { values, _ in
            try OwnBusinessPart(rawValue: SchemeBuiltins.string(values[1], "gnc:company-info").text).flatMap { desk.book.business[$0] }.map(SchemeValue.text) ?? .bool(false)
        }
    }

    // MARK: Days

    private func dates() {
        let desk = desk, now = desk.book.now
        typealias Dates = SchemeDates
        func time(_ name: String, _ work: @escaping (Int) -> SchemeValue) { machine.define(name, 1, 1) { values, _ in work(try SchemeBuiltins.int(values[0], name)) } }
        for name in ["current-time", "gnc:get-today"] { machine.define(name, 0, 0) { _, _ in .int(now) } }
        for name in ["gnc:time64-start-day-time", "gnc-time64-get-day-start"] { time(name) { .int(Dates.start($0)) } }
        for name in ["gnc:time64-end-day-time", "gnc-time64-get-day-end"] { time(name) { .int(Dates.end($0)) } }
        time("time64CanonicalDayTime") { .int(Dates.start($0) + 43_200) }
        time("gnc:time64-previous-day") { .int($0 - Dates.day) }
        time("gnc:time64-next-day") { .int($0 + Dates.day) }
        time("gnc:time64-get-year") { .int(Dates.parts($0).year) }
        time("gnc:time64-get-quarter") { .int((Dates.parts($0).month - 1) / 3 + 1) }
        time("gnc:time64-get-month") { .int(Dates.parts($0).month) }
        time("gnc:time64-get-month-day") { .int(Dates.parts($0).day) }
        time("gnc:time64-get-week-day") { .int(Dates.weekday($0) + 1) }
        time("gnc:time64-get-year-day") { .int(Dates.dayOfYear($0) + 1) }
        // Whole weeks since the first Sunday of 1970.
        time("gnc:time64-get-week") { .int((Dates.start($0) - 3 * Dates.day - Dates.weekday($0) * Dates.day) / Dates.day / 7) }
        for (name, work) in [("gnc-dmy2time64", { $0 }), ("gnc-dmy2time64-end", Dates.end), ("gnc-dmy2time64-neutral", Dates.neutral)] as [(String, (Int) -> Int)] {
            machine.define(name, 3, 3) { values, _ in
                try .int(work(Dates.days(SchemeBuiltins.int(values[2], name), SchemeBuiltins.int(values[1], name), SchemeBuiltins.int(values[0], name)) * Dates.day))
            }
        }
        for name in ["qof-print-date", "gnc:print-time64-default"] { time(name) { .text(Dates.text($0, "%x", desk.locale)) } }
        machine.define("gnc-print-time64", 2, 2) { values, _ in
            .text(try Dates.text(SchemeBuiltins.int(values[0], "gnc-print-time64"), SchemeBuiltins.string(values[1], "gnc-print-time64").text, desk.locale))
        }
        for name in ["qof-date-format-get-string", "qof-date-format-get"] { machine.define(name, 1, 1) { _, _ in .text("%x") } }

        func moment(_ time: Int) -> SchemeValue {
            let parts = Dates.parts(time)
            let numbers = [parts.second, parts.minute, parts.hour, parts.day, parts.month - 1, parts.year - 1_900, Dates.weekday(time), Dates.dayOfYear(time), 0, 0]
            return .vector(SchemeVector(numbers.map(SchemeValue.int) + [.text("UTC")]))
        }
        func time(of value: SchemeValue, _ name: String) throws -> Int {
            guard case .vector(let vector) = value, vector.items.count > 5 else { throw SchemeError.wrongType(name, value) }
            let one = try vector.items.prefix(6).map { try SchemeBuiltins.int($0, name) }
            return Dates.time(.init(year: one[5] + 1_900, month: one[4] + 1, day: one[3], hour: one[2], minute: one[1], second: one[0]))
        }
        for name in ["gnc-localtime", "localtime", "gmtime", "gnc-gmtime"] { machine.define(name, 1, 2) { values, _ in moment(try SchemeBuiltins.int(values[0], name)) } }
        machine.define("gnc-mktime", 1, 1) { values, _ in .int(try time(of: values[0], "gnc-mktime")) }
        machine.define("mktime", 1, 2) { values, _ in
            let time = try time(of: values[0], "mktime")
            return .pair(SchemePair(.int(time), moment(time)))
        }
        for name in ["strftime", "gnc-strftime"] {
            machine.define(name, 2, 2) { values, _ in .text(try Dates.text(time(of: values[1], name), SchemeBuiltins.string(values[0], name).text, desk.locale)) }
        }
        for (place, name) in ["sec", "min", "hour", "mday", "mon", "year", "wday", "yday", "isdst", "gmtoff", "zone"].enumerated() {
            machine.define("tm:" + name, 1, 1) { values, _ in
                guard case .vector(let vector) = values[0], vector.items.indices.contains(place) else { throw SchemeError.wrongType("tm:" + name, values[0]) }
                return vector.items[place]
            }
            machine.define("set-tm:" + name, 2, 2) { values, _ in
                guard case .vector(let vector) = values[0], vector.items.indices.contains(place) else { throw SchemeError.wrongType("set-tm:" + name, values[0]) }
                vector.items[place] = values[1]
                return .unspecified
            }
        }
        /// (%named-time symbol), #f when it is unknown.
        machine.define("%named-time", 1, 1) { values, _ in Dates.named(try SchemeBuiltins.symbol(values[0], "date").name, now: now).map(SchemeValue.int) ?? .bool(false) }
        /// (%step time delta times): months first, then days, always from the first one, so that the 31st comes back.
        machine.define("%step", 3, 3) { values, _ in
            let start = try SchemeBuiltins.int(values[0], "incdate"), times = try SchemeBuiltins.int(values[2], "incdate")
            guard case .vector(let delta) = values[1], delta.items.count > 5 else { throw SchemeError.wrongType("incdate", values[1]) }
            let parts = try delta.items.prefix(6).map { try SchemeBuiltins.int($0, "incdate") }
            return .int(Dates.moved(start, months: (parts[4] + 12 * parts[5]) * times) + times * (parts[3] * Dates.day + parts[2] * 3_600 + parts[1] * 60 + parts[0]))
        }
        machine.define("gnc:days-in-month", 2, 2) { values, _ in .int(Dates.length(try SchemeBuiltins.int(values[0], "gnc:days-in-month"), try SchemeBuiltins.int(values[1], "gnc:days-in-month"))) }
        machine.define("gnc-accounting-period-fiscal-start", 0, 0) { _, _ in .int(Dates.named("start-accounting-period", now: now) ?? now) }
        machine.define("gnc-accounting-period-fiscal-end", 0, 0) { _, _ in .int(Dates.named("end-accounting-period", now: now) ?? now) }
    }
}
