// SPDX-License-Identifier: AGPL-3.0-only
import CSQLite
import Foundation

import SaldimaCore

/// The other way round than `SQLiteBook`: a whole book written as the SQLite file that desktop GnuCash keeps, with everything that it
/// has a place for. Every row was compared with what GnuCash 5.5 wrote for the same books. Only put-off dates of schedules have no place there.
enum SQLiteExport {
    static func write(_ data: Data, to url: URL, ids: any IDGenerator) throws {
        let tree = try parseXMLTree(data, folding: false)
        guard let book = tree.children.first(where: { $0.name == "gnc-v2" })?.children.first(where: { $0.name == "gnc:book" }) else { throw BookFormatError.malformedXML }
        try? FileManager.default.removeItem(at: url)
        var opened: OpaquePointer?
        guard sqlite3_open(url.path, &opened) == SQLITE_OK, let opened else { throw BookWriterError.cannotCreate }
        defer { sqlite3_close(opened) }
        try BookWriter.execute(opened, "PRAGMA journal_mode = OFF; BEGIN;")
        try BookWriter.execute(opened, BookWriter.schema)
        try BookWriter.execute(
            opened,
            "CREATE INDEX tx_post_date_index ON transactions(post_date); CREATE INDEX splits_tx_guid_index ON splits(tx_guid); CREATE INDEX splits_account_guid_index ON splits(account_guid); CREATE INDEX slots_guid_index ON slots(obj_guid);")
        try BookWriter.insertVersions(opened)
        let filler = Filler(database: opened, ids: ids)
        defer { filler.close() }
        try filler.fill(book)
        try BookWriter.execute(opened, "COMMIT;")
    }
}

extension BookStore {
    /// The whole book as a file that desktop GnuCash opens as its SQLite format.
    public func sqlite(ids: any IDGenerator) throws -> Data {
        guard let document else { throw BookStoreError.cannotOpen }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sqlite-\(ids.guid().rawValue)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        SaldimaFileProtection.protect(folder)
        let url = folder.appendingPathComponent("book.gnucash")
        try SQLiteExport.write(document.serialize(), to: url, ids: ids)
        return try Data(contentsOf: url)
    }
}

private final class Filler {
    typealias Value = (any SQLiteValue)?

    private let database: OpaquePointer
    private let ids: any IDGenerator
    private var statements: [String: OpaquePointer] = [:]
    private var units: [CommodityRef: String] = [:]
    private static let never = "1970-01-01 00:00:00"

    init(database: OpaquePointer, ids: any IDGenerator) { (self.database, self.ids) = (database, ids) }

    func close() { statements.values.forEach { sqlite3_finalize($0) } }

    // MARK: Rows

    private func insert(_ table: String, _ columns: [(String, Value)]) throws {
        let key = table + "/" + columns.map(\.0).joined(separator: ",")
        var statement = statements[key]
        if statement == nil {
            let sql = "INSERT INTO \(table)(\(columns.map(\.0).joined(separator: ", "))) VALUES (\(columns.map { _ in "?" }.joined(separator: ", ")));"
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw problem }
            statements[key] = statement
        }
        sqlite3_reset(statement)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, column) in columns.enumerated() {
            let place = Int32(offset + 1)
            let status = switch column.1 {
            case let text as String: sqlite3_bind_text(statement, place, text, -1, transient)
            case let number as Int64: sqlite3_bind_int64(statement, place, number)
            case let number as Int: sqlite3_bind_int64(statement, place, Int64(number))
            default: sqlite3_bind_null(statement, place)
            }
            guard status == SQLITE_OK else { throw problem }
        }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw problem }
    }

    private var problem: BookWriterError { .sqlite(String(cString: sqlite3_errmsg(database))) }

    // MARK: What is in an element

    private func part(_ node: XNode?, _ name: String) -> XNode? { node?.children.first { $0.local == name } }
    private func known(_ node: XNode?, _ name: String) -> String? { part(node, name).map { decodeXmlEntities($0.text) } }
    private func words(_ node: XNode?, _ name: String) -> String { known(node, name) ?? "" }
    /// Nil for none.
    private func id(_ node: XNode?, _ name: String) -> String? { known(node, name).flatMap { $0.isEmpty ? nil : $0 } }
    private func number(_ node: XNode?, _ name: String) -> Int64 { Int64(words(node, name).trimmingCharacters(in: .whitespaces)) ?? 0 }
    private func yes(_ node: XNode?, _ name: String) -> Int { ["1", "y", "true", "yes"].contains(words(node, name).lowercased()) ? 1 : 0 }

    private func fraction(_ text: String?) -> (num: Int64, denom: Int64) {
        let parts = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/").compactMap { Int64($0) }
        return parts.count == 2 && parts[1] > 0 ? (parts[0], parts[1]) : parts.count == 1 ? (parts[0], 1) : (0, 1)
    }

    private func amount(_ column: String, _ node: XNode?, _ name: String) -> [(String, Value)] {
        let value = fraction(known(node, name))
        return [(column + "_num", value.num), (column + "_denom", value.denom)]
    }

    /// "2026-02-03 10:59:00 +0000", and other zones turned into Greenwich's.
    private func moment(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), text.count >= 19 else { return nil }
        let plain = String(text.prefix(19)), zone = text.dropFirst(19).filter { !$0.isWhitespace && $0 != ":" }
        guard zone.count == 5, zone != "+0000", zone != "-0000", let hours = Int(zone.dropFirst().prefix(2)), let minutes = Int(zone.suffix(2)),
              let date = try? Date(plain.replacing(" ", with: "T") + "Z", strategy: .iso8601) else { return plain }
        let shift = Double(hours * 3600 + minutes * 60) * (zone.hasPrefix("-") ? 1 : -1)
        return date.addingTimeInterval(shift).formatted(.iso8601).replacing("T", with: " ").replacing("Z", with: "")
    }

    private func date(_ node: XNode?, _ name: String) -> String? { moment(known(part(node, name), "date")) }
    private func day(_ node: XNode?, _ name: String) -> String? { known(part(node, name), "gdate").map { $0.replacing("-", with: "") } }

    private func unit(_ node: XNode?, _ name: String) throws -> String? {
        guard let node = part(node, name) else { return nil }
        var space = words(node, "space")
        if space == "ISO4217" { space = "CURRENCY" }
        return try unit(CommodityRef(space: space, id: words(node, "id")))
    }

    private func unit(_ ref: CommodityRef, _ node: XNode? = nil) throws -> String {
        if let known = units[ref] { return known }
        let guid = ids.guid().rawValue, isCurrency = ref.space == "CURRENCY", isQuoted = part(node, "get_quotes") != nil
        units[ref] = guid
        let source = known(node, "quote_source") ?? (isCurrency ? "currency" : nil)
        try insert("commodities", [
            ("guid", guid), ("namespace", ref.space), ("mnemonic", ref.id), ("fullname", isCurrency ? Locale(identifier: "en_US").localizedString(forCurrencyCode: ref.id) ?? ref.id : words(node, "name")),
            ("cusip", isCurrency ? "" : words(node, "xcode")), ("fraction", isCurrency ? Money.coins(of: ref.id) : max(number(node, "fraction"), 1)), ("quote_flag", isQuoted || isCurrency ? 1 : 0),
            ("quote_source", source), ("quote_tz", words(node, "quote_tz")),
        ])
        if let node { try slots(part(node, "slots"), of: guid) }
        return guid
    }

    // MARK: Slots

    private func slots(_ node: XNode?, of owner: String, _ prefix: String = "", without: Set<String> = []) throws {
        for slot in node?.children ?? [] where slot.local == "slot" {
            let name = prefix + words(slot, "key")
            guard let value = part(slot, "value"), !without.contains(name) else { continue }
            try self.slot(value, name, of: owner)
        }
    }

    private func slot(_ value: XNode, _ name: String, of owner: String) throws {
        let text = decodeXmlEntities(value.text), type = value.attributes["type"] ?? "string"
        func row(_ kind: Int, integer: Int64 = 0, words: String? = nil, moment: String = Filler.never, guid: String? = nil, number: (num: Int64, denom: Int64) = (0, 1), day: String? = nil) throws {
            try insert("slots", [
                ("obj_guid", owner), ("name", name), ("slot_type", kind), ("int64_val", integer), ("string_val", words), ("timespec_val", moment), ("guid_val", guid),
                ("numeric_val_num", number.num), ("numeric_val_denom", number.denom), ("gdate_val", day),
            ])
        }
        switch type {
        case "integer": try row(1, integer: Int64(text.trimmingCharacters(in: .whitespaces)) ?? 0)
        // Kept as it is written, which SQLite turns into a number.
        case "double": try insert("slots", [("obj_guid", owner), ("name", name), ("slot_type", 2), ("int64_val", 0), ("double_val", text), ("timespec_val", Self.never), ("numeric_val_num", 0), ("numeric_val_denom", 1)])
        case "numeric": try row(3, number: fraction(text))
        case "guid": try row(5, guid: text)
        case "timespec": try row(6, moment: moment(known(value, "date")) ?? Self.never)
        case "gdate": try row(10, day: words(value, "gdate").replacing("-", with: ""))
        case "list", "frame":
            let guid = ids.guid().rawValue
            try row(type == "list" ? 8 : 9, guid: guid)
            if type == "frame" { try slots(value, of: guid, name + "/") } else { for item in value.children where item.local == "value" { try slot(item, name, of: guid) } }
        default: try row(4, words: text)
        }
    }

    // MARK: The book

    func fill(_ book: XNode) throws {
        func all(_ name: String, in node: XNode) -> [XNode] { node.children.filter { $0.local == name } }
        let bookId = words(book, "id")
        for node in all("commodity", in: book) where words(node, "space") != "template" {
            _ = try unit(CommodityRef(space: words(node, "space") == "ISO4217" ? "CURRENCY" : words(node, "space"), id: words(node, "id")), node)
        }
        try slots(part(book, "slots"), of: bookId)
        for price in part(book, "pricedb").map({ all("price", in: $0) }) ?? [] {
            try insert("prices", [
                ("guid", words(price, "id")), ("commodity_guid", unit(price, "commodity")), ("currency_guid", unit(price, "currency")), ("date", date(price, "time") ?? Self.never),
                ("source", known(price, "source")), ("type", known(price, "type")),
            ] + amount("value", price, "value"))
        }
        let accounts = all("account", in: book), template = part(book, "template-transactions")
        for account in accounts { try fill(account: account) }
        for entry in all("transaction", in: book) { try fill(entry: entry) }

        // Schedules have accounts of their own, below a root that every book has.
        let theirs = template.map { all("account", in: $0) } ?? [], theirRoot = theirs.first { words($0, "type") == "ROOT" }.map { words($0, "id") } ?? ids.guid().rawValue
        for account in theirs { try fill(account: account) }
        if !theirs.contains(where: { words($0, "type") == "ROOT" }) {
            try insert("accounts", [
                ("guid", theirRoot), ("name", "Template Root"), ("account_type", "ROOT"), ("commodity_guid", nil), ("commodity_scu", 0), ("non_std_scu", 0), ("parent_guid", nil), ("code", ""),
                ("description", ""), ("hidden", 0), ("placeholder", 0),
            ])
        }
        for entry in template.map({ all("transaction", in: $0) }) ?? [] { try fill(entry: entry) }
        guard let root = accounts.first(where: { words($0, "type") == "ROOT" }) else { throw BookStoreError.missingSchema }
        try insert("books", [("guid", bookId), ("root_account_guid", words(root, "id")), ("root_template_guid", theirRoot)])

        for plan in all("schedxaction", in: book) { try fill(schedule: plan) }
        for budget in all("budget", in: book) { try fill(budget: budget) }
        try business(book)
    }

    private func flag(_ account: XNode, _ key: String) -> Int {
        let slot = part(account, "slots")?.children.first { words($0, "key") == key }
        return yes(slot, "value")
    }

    private func fill(account: XNode) throws {
        let guid = words(account, "id")
        try insert("accounts", [
            ("guid", guid), ("name", words(account, "name")), ("account_type", words(account, "type")), ("commodity_guid", unit(account, "commodity")), ("commodity_scu", number(account, "commodity-scu")),
            ("non_std_scu", part(account, "non-standard-scu") == nil ? 0 : 1), ("parent_guid", id(account, "parent")), ("code", words(account, "code")), ("description", words(account, "description")),
            ("hidden", flag(account, "hidden")), ("placeholder", flag(account, "placeholder")),
        ])
        try slots(part(account, "slots"), of: guid)
        for lot in part(account, "lots")?.children ?? [] where lot.local == "lot" {
            try insert("lots", [("guid", words(lot, "id")), ("account_guid", guid), ("is_closed", -1)])
            try slots(part(lot, "slots"), of: words(lot, "id"))
        }
    }

    private func fill(entry: XNode) throws {
        let guid = words(entry, "id")
        try insert("transactions", [
            ("guid", guid), ("currency_guid", unit(entry, "currency")), ("num", words(entry, "num")), ("post_date", date(entry, "date-posted")), ("enter_date", date(entry, "date-entered")),
            ("description", words(entry, "description")),
        ])
        try slots(part(entry, "slots"), of: guid)
        for side in part(entry, "splits")?.children ?? [] where side.local == "split" {
            try insert("splits", [
                ("guid", words(side, "id")), ("tx_guid", guid), ("account_guid", words(side, "account")), ("memo", words(side, "memo")), ("action", words(side, "action")),
                ("reconcile_state", known(side, "reconciled-state") ?? "n"), ("reconcile_date", date(side, "reconcile-date") ?? Self.never), ("lot_guid", id(side, "lot")),
            ] + amount("value", side, "value") + amount("quantity", side, "quantity"))
            try slots(part(side, "slots"), of: words(side, "id"))
        }
    }

    private func rule(_ node: XNode, of owner: String) throws {
        try insert("recurrences", [
            ("obj_guid", owner), ("recurrence_mult", max(number(node, "mult"), 1)), ("recurrence_period_type", words(node, "period_type")), ("recurrence_period_start", day(node, "start")),
            ("recurrence_weekend_adjust", id(node, "weekend_adj") ?? "none"),
        ])
    }

    private func fill(schedule: XNode) throws {
        let guid = words(schedule, "id")
        try insert("schedxactions", [
            ("guid", guid), ("name", words(schedule, "name")), ("enabled", known(schedule, "enabled") == nil ? 1 : yes(schedule, "enabled")), ("start_date", day(schedule, "start")),
            ("end_date", day(schedule, "end")), ("last_occur", day(schedule, "last")), ("num_occur", number(schedule, "num-occur")), ("rem_occur", number(schedule, "rem-occur")),
            ("auto_create", yes(schedule, "autoCreate")), ("auto_notify", yes(schedule, "autoCreateNotify")), ("adv_creation", number(schedule, "advanceCreateDays")),
            ("adv_notify", number(schedule, "advanceRemindDays")), ("instance_count", number(schedule, "instanceCount")), ("template_act_guid", words(schedule, "templ-acct")),
        ])
        for one in part(schedule, "schedule")?.children ?? [] where one.local == "recurrence" { try rule(one, of: guid) }
        try slots(part(schedule, "slots"), of: guid)
    }

    private func fill(budget: XNode) throws {
        let guid = words(budget, "id")
        try insert("budgets", [("guid", guid), ("name", words(budget, "name")), ("description", words(budget, "description")), ("num_periods", number(budget, "num-periods"))])
        if let one = part(budget, "recurrence") { try rule(one, of: guid) }
        try slots(part(budget, "slots"), of: guid)
        for frame in part(budget, "slots")?.children ?? [] where words(frame, "key") != "notes" {
            for slot in part(frame, "value")?.children ?? [] where part(slot, "value")?.attributes["type"] == "numeric" {
                try insert("budget_amounts", [("budget_guid", guid), ("account_guid", words(frame, "key")), ("period_num", number(slot, "key"))] + amount("amount", slot, "value"))
            }
        }
    }

    // MARK: Business

    private func owner(_ node: XNode?, _ name: String) -> (type: Int?, id: String?) {
        guard let owner = part(node, name), let type = ["gncCustomer": 2, "gncJob": 3, "gncVendor": 4, "gncEmployee": 5][words(owner, "type")] else { return (nil, nil) }
        return (type, id(owner, "id"))
    }

    private func address(_ node: XNode, _ name: String, _ prefix: String) -> [(String, Value)] {
        let there = part(node, name)
        return ["name", "addr1", "addr2", "addr3", "addr4", "phone", "fax", "email"].map { ("\(prefix)_\($0)", words(there, $0)) }
    }

    private func business(_ book: XNode) throws {
        func each(_ name: String, _ work: (XNode, String) throws -> Void) throws {
            for node in book.children where node.local == name {
                let guid = words(node, "guid")
                try work(node, guid)
                try slots(part(node, "slots"), of: guid)
            }
        }
        func taxed(_ node: XNode, _ name: String) -> String { ["YES", "NO"].contains(words(node, name)) ? words(node, name) : "USEGLOBAL" }
        try each("GncBillTerm") { node, guid in
            let days = part(node, "days"), other = part(node, "proximo"), how = days ?? other
            try insert("billterms", [
                ("guid", guid), ("name", words(node, "name")), ("description", words(node, "desc")), ("refcount", number(node, "refcount")), ("invisible", yes(node, "invisible")), ("parent", id(node, "parent")),
                ("type", days == nil && other != nil ? "GNC_TERM_TYPE_PROXIMO" : "GNC_TERM_TYPE_DAYS"), ("duedays", number(how, days == nil ? "due-day" : "due-days")),
                ("discountdays", number(how, days == nil ? "disc-day" : "disc-days")), ("cutoff", number(how, "cutoff-day")),
            ] + amount("discount", how, "discount"))
        }
        try each("GncTaxTable") { node, guid in
            try insert("taxtables", [("guid", guid), ("name", words(node, "name")), ("refcount", number(node, "refcount")), ("invisible", yes(node, "invisible")), ("parent", id(node, "parent"))])
            for one in part(node, "entries")?.children ?? [] {
                try insert("taxtable_entries", [("taxtable", guid), ("account", words(one, "acct")), ("type", words(one, "type") == "VALUE" ? 1 : 2)] + amount("amount", one, "amount"))
            }
        }
        try each("GncCustomer") { node, guid in
            let included: [String: Int] = ["YES": 1, "NO": 2]
            try insert("customers", [
                ("guid", guid), ("name", words(node, "name")), ("id", words(node, "id")), ("notes", words(node, "notes")), ("active", yes(node, "active")), ("currency", unit(node, "currency")),
                ("tax_override", yes(node, "use-tt")), ("terms", id(node, "terms")), ("tax_included", included[taxed(node, "taxincluded")] ?? 3), ("taxtable", id(node, "taxtable")),
            ] + amount("discount", node, "discount") + amount("credit", node, "credit") + address(node, "addr", "addr") + address(node, "shipaddr", "shipaddr"))
        }
        try each("GncVendor") { node, guid in
            try insert("vendors", [
                ("guid", guid), ("name", words(node, "name")), ("id", words(node, "id")), ("notes", words(node, "notes")), ("currency", unit(node, "currency")), ("active", yes(node, "active")),
                ("tax_override", yes(node, "use-tt")), ("terms", id(node, "terms")), ("tax_inc", taxed(node, "taxincluded")), ("tax_table", id(node, "taxtable")),
            ] + address(node, "addr", "addr"))
        }
        try each("GncEmployee") { node, guid in
            try insert("employees", [
                ("guid", guid), ("username", words(node, "username")), ("id", words(node, "id")), ("language", words(node, "language")), ("acl", words(node, "acl")), ("active", yes(node, "active")),
                ("currency", unit(node, "currency")), ("ccard_guid", id(node, "ccard")),
            ] + amount("workday", node, "workday") + amount("rate", node, "rate") + address(node, "addr", "addr"))
        }
        try each("GncJob") { node, guid in
            let owner = owner(node, "owner")
            try insert("jobs", [
                ("guid", guid), ("id", words(node, "id")), ("name", words(node, "name")), ("reference", words(node, "reference")), ("active", yes(node, "active")), ("owner_type", owner.type), ("owner_guid", owner.id),
            ])
        }
        try each("GncInvoice") { node, guid in
            let owner = owner(node, "owner"), payer = self.owner(node, "billto")
            try insert("invoices", [
                ("guid", guid), ("id", words(node, "id")), ("date_opened", date(node, "opened")), ("date_posted", date(node, "posted")), ("notes", words(node, "notes")), ("active", yes(node, "active")),
                ("currency", unit(node, "currency")), ("owner_type", owner.type), ("owner_guid", owner.id), ("terms", id(node, "terms")), ("billing_id", words(node, "billing_id")),
                ("post_txn", id(node, "posttxn")), ("post_lot", id(node, "postlot")), ("post_acc", id(node, "postacc")), ("billto_type", payer.type), ("billto_guid", payer.id),
            ] + amount("charge_amt", node, "charge-amt"))
        }
        try each("GncEntry") { node, guid in
            let payer = owner(node, "billto"), isBill = id(node, "bill") != nil
            var row: [(String, Value)] = [
                ("guid", guid), ("date", date(node, "date") ?? Self.never), ("date_entered", date(node, "entered") ?? Self.never), ("description", words(node, "description")), ("action", words(node, "action")),
                ("notes", words(node, "notes")), ("i_acct", id(node, "i-acct")), ("invoice", id(node, "invoice")), ("i_disc_type", id(node, "i-disc-type") ?? "PERCENT"),
                ("i_disc_how", id(node, "i-disc-how") ?? "PRETAX"), ("i_taxable", known(node, "i-taxable") == nil ? 1 : yes(node, "i-taxable")), ("i_taxincluded", yes(node, "i-taxincluded")),
                ("i_taxtable", id(node, "i-taxtable")),
            ]
            row += [
                ("b_acct", id(node, "b-acct")), ("bill", id(node, "bill")), ("b_taxable", known(node, "b-taxable") == nil ? 1 : yes(node, "b-taxable")), ("b_taxincluded", yes(node, "b-taxincluded")),
                ("b_taxtable", id(node, "b-taxtable")), ("b_paytype", isBill && words(node, "b-pay") == "CARD" ? 2 : 1), ("billable", yes(node, "billable")), ("billto_type", payer.type),
                ("billto_guid", payer.id), ("order_guid", id(node, "order")),
            ]
            row += amount("quantity", node, "qty") + amount("i_price", node, "i-price") + amount("i_discount", node, "i-discount") + amount("b_price", node, "b-price")
            try insert("entries", row)
        }
        try each("GncOrder") { node, guid in
            let owner = owner(node, "owner")
            try insert("orders", [
                ("guid", guid), ("id", words(node, "id")), ("notes", words(node, "notes")), ("reference", words(node, "reference")), ("active", yes(node, "active")),
                ("date_opened", date(node, "opened") ?? Self.never), ("date_closed", date(node, "closed") ?? Self.never), ("owner_type", owner.type ?? 0), ("owner_guid", owner.id ?? ""),
            ])
        }
    }
}
