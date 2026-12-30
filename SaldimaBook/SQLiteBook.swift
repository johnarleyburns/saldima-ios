// SPDX-License-Identifier: AGPL-3.0-only
import CSQLite
import Foundation

import SaldimaCore

/// A book that desktop GnuCash keeps in SQLite, written down as its XML with all that is in it: prices, invoices, schedules, budgets,
/// lots, notes and settings. From then on it is kept as XML, which every GnuCash opens, too.
public enum SQLiteBook {
    public static func xml(at url: URL) throws -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url), let start = try? handle.read(upToCount: 16), start == Data("SQLite format 3\u{0}".utf8) else { throw BookFormatError.unknown }
        try? handle.close()
        var opened: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &opened, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(opened) }
        guard status == SQLITE_OK, let opened else { throw BookStoreError.cannotOpen }
        return try Data(Writer(Tables(database: opened)).book().utf8)
    }
}

/// A row by the names of its columns. Older versions of GnuCash do not have all of them.
private struct Row {
    let values: [String: String]

    /// Nil when it is empty, too.
    subscript(_ name: String) -> String? { values[name].flatMap { $0.isEmpty ? nil : $0 } }
    func isOn(_ name: String) -> Bool { !["", "0"].contains(values[name] ?? "") }
    func fraction(_ name: String) -> String? { self["\(name)_num"].flatMap { num in self["\(name)_denom"].map { "\(num)/\($0)" } } }
    /// Nothing for zero.
    func amount(_ name: String) -> String? { values["\(name)_num"] == "0" ? nil : fraction(name) }
}

private struct Tables {
    let database: OpaquePointer

    func rows(_ table: String) throws -> [Row] {
        guard try !select("SELECT name FROM sqlite_master WHERE type = 'table' AND name = '\(table)'").isEmpty else { return [] }
        return try select("SELECT * FROM \(table) ORDER BY rowid")
    }

    private func select(_ sql: String) throws -> [Row] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw BookFormatError.unreadable }
        defer { sqlite3_finalize(statement) }
        let names = (0..<sqlite3_column_count(statement)).map { sqlite3_column_name(statement, $0).map { String(cString: $0) } ?? "" }
        var found: [Row] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return found }
            guard step == SQLITE_ROW else { throw BookFormatError.unreadable }
            var values: [String: String] = [:]
            for (index, name) in names.enumerated() {
                if let text = sqlite3_column_text(statement, Int32(index)) { values[name] = String(cString: text) }
            }
            found.append(Row(values: values))
        }
    }
}

private struct Writer {
    private let tables: Tables
    private let units: [String: Row]
    private let slots: [String: [Row]]
    private let recurrences: [String: [Row]]

    init(_ tables: Tables) throws {
        self.tables = tables
        units = Dictionary(try tables.rows("commodities").map { ($0["guid"] ?? "", $0) }, uniquingKeysWith: { first, _ in first })
        slots = Dictionary(grouping: try tables.rows("slots")) { $0["obj_guid"] ?? "" }
        recurrences = Dictionary(grouping: try tables.rows("recurrences")) { $0["obj_guid"] ?? "" }
    }

    // MARK: Pieces

    private func tag(_ name: String, _ text: String?) -> String { text.map { "<\(name)>\(escapeXml($0))</\(name)>\n" } ?? "" }
    private func guid(_ name: String, _ guid: String?) -> String { guid.map { "<\(name) type=\"guid\">\(escapeXml($0))</\(name)>\n" } ?? "" }
    private func box(_ name: String, _ content: String, version: String? = nil) -> String {
        "<\(name)\(version.map { " version=\"\($0)\"" } ?? "")>\n\(content)</\(name)>\n"
    }

    private func unit(_ name: String, _ id: String?) -> String {
        guard let unit = id.flatMap({ units[$0] }) else { return "" }
        return box(name, tag("cmdty:space", unit["namespace"]) + tag("cmdty:id", unit["mnemonic"]))
    }

    /// "2026-03-01 06:00:00", or "20260301060000" from before 2018. It is in Greenwich's time.
    private func moment(_ text: String?) -> String? {
        guard var text else { return nil }
        if text.count == 14, text.allSatisfy(\.isNumber) {
            let parts = [(0, 4), (4, 2), (6, 2), (8, 2), (10, 2), (12, 2)].map { String(text.dropFirst($0.0).prefix($0.1)) }
            text = parts[0...2].joined(separator: "-") + " " + parts[3...5].joined(separator: ":")
        }
        return text + " +0000"
    }

    private func date(_ name: String, _ text: String?) -> String { moment(text).map { box(name, tag("ts:date", $0)) } ?? "" }

    /// "20260301"
    private func day(_ text: String?) -> String? {
        guard let text, text.count == 8 else { return nil }
        return "\(text.prefix(4))-\(text.dropFirst(4).prefix(2))-\(text.suffix(2))"
    }

    private func day(_ name: String, _ text: String?) -> String { day(text).map { box(name, tag("gdate", $0)) } ?? "" }

    // MARK: Slots

    private func slots(_ name: String, of id: String?, more: [(key: String, value: String)] = [], without: Set<String> = []) -> String {
        let own = id.map { entries(under: $0, prefix: "", without: without) } ?? ""
        let there = Set(id.flatMap { slots[$0] }?.compactMap { $0["name"] } ?? [])
        let rest = more.filter { !there.contains($0.key) }.map { box("slot", tag("slot:key", $0.key) + $0.value) }.joined()
        return own.isEmpty && rest.isEmpty ? "" : box(name, own + rest)
    }

    /// Those in a frame have its name before their own.
    private func entries(under id: String, prefix: String, without: Set<String> = [], depth: Int = 0) -> String {
        guard depth < 50 else { return "" }
        return (slots[id] ?? []).compactMap { slot in
            let full = slot.values["name"] ?? "", key = full.hasPrefix(prefix) ? String(full.dropFirst(prefix.count)) : full
            guard !without.contains(full), let value = value(slot, full, depth) else { return nil }
            return box("slot", tag("slot:key", key) + value)
        }.joined()
    }

    private func value(_ slot: Row, _ name: String, _ depth: Int) -> String? {
        func plain(_ type: String, _ text: String) -> String { "<slot:value type=\"\(type)\">\(escapeXml(text))</slot:value>\n" }
        switch slot["slot_type"] {
        case "1": return plain("integer", slot["int64_val"] ?? "0")
        case "2": return plain("double", slot["double_val"] ?? "0")
        case "3": return plain("numeric", slot.fraction("numeric_val") ?? "0/1")
        case "4": return plain("string", slot.values["string_val"] ?? "")
        case "5": return slot["guid_val"].map { plain("guid", $0) }
        case "6": return moment(slot["timespec_val"]).map { "<slot:value type=\"timespec\">\n\(tag("ts:date", $0))</slot:value>\n" }
        case "8":
            let items = slot["guid_val"].flatMap { slots[$0] } ?? []
            return "<slot:value type=\"list\">\n\(items.compactMap { value($0, name, depth + 1) }.joined())</slot:value>\n"
        case "9":
            let content = slot["guid_val"].map { entries(under: $0, prefix: name + "/", without: [isoFeature], depth: depth + 1) } ?? ""
            // It said only that this was a database.
            if name == "features", content.isEmpty { return nil }
            return "<slot:value type=\"frame\">\n\(content)</slot:value>\n"
        case "10": return day(slot["gdate_val"]).map { "<slot:value type=\"gdate\">\n\(tag("gdate", $0))</slot:value>\n" }
        default: return nil
        }
    }

    private let isoFeature = "features/ISO-8601 formatted date strings in SQLite3 databases."

    // MARK: The book

    func book() throws -> String {
        let all = try tables.rows("accounts"), about = try tables.rows("books").first
        guard !all.isEmpty, all.allSatisfy({ $0["guid"] != nil && $0["account_type"] != nil }) else { throw BookStoreError.missingSchema }
        let below = Dictionary(grouping: all) { $0["parent_guid"] ?? "" }
        let templates = Set(about?["root_template_guid"].map { family($0, below) } ?? all.filter { $0["account_type"] == "ROOT" && $0["name"] == "Template Root" }.flatMap { family($0["guid"] ?? "", below) })
        let lots = Dictionary(grouping: try tables.rows("lots")) { $0["account_guid"] ?? "" }
        let splits = Dictionary(grouping: try tables.rows("splits")) { $0["tx_guid"] ?? "" }
        let entries = try tables.rows("transactions").map { (row: $0, sides: splits[$0["guid"] ?? ""] ?? []) }
        func isTemplate(_ sides: [Row]) -> Bool { sides.contains { templates.contains($0["account_guid"] ?? "") } }

        // A book of its own gets an identity of its own.
        let id = about?["guid"] ?? SystemIDGenerator().guid().rawValue
        var text = guid("book:id", id) + slots("book:slots", of: id)
        for unit in units.values.sorted(by: { ($0["namespace"] ?? "", $0["mnemonic"] ?? "") < ($1["namespace"] ?? "", $1["mnemonic"] ?? "") }) { text += commodity(unit) }
        // What the accounts of schedules are in. The database has it only when there are some.
        if !units.values.contains(where: { $0["namespace"] == "template" }) { text += commodity(Row(values: ["namespace": "template", "mnemonic": "template", "fullname": "template", "cusip": "template", "fraction": "1"])) }
        let prices = try tables.rows("prices")
        if !prices.isEmpty { text += "<gnc:pricedb version=\"1\">\n\(prices.map(price).joined())</gnc:pricedb>\n" }
        text += try tree(all.filter { !templates.contains($0["guid"] ?? "") }, below).map { account($0, lots[$0["guid"] ?? ""] ?? []) }.joined()
        text += entries.filter { !isTemplate($0.sides) }.map { transaction($0.row, $0.sides) }.joined()
        // The root by itself is in every book.
        if templates.count > 1 {
            let accounts = try tree(all.filter { templates.contains($0["guid"] ?? "") }, below).map { account($0, []) }.joined()
            text += box("gnc:template-transactions", accounts + entries.filter { isTemplate($0.sides) }.map { transaction($0.row, $0.sides) }.joined())
        }
        text += try tables.rows("schedxactions").map(schedule).joined()
        let planned = Dictionary(grouping: try tables.rows("budget_amounts")) { $0["budget_guid"] ?? "" }
        text += try tables.rows("budgets").map { budget($0, planned[$0["guid"] ?? ""] ?? []) }.joined()
        text += try business()
        return "<?xml version=\"1.0\" encoding=\"utf-8\" ?>\n<gnc-v2 \(Self.names)>\n<gnc:count-data cd:type=\"book\">1</gnc:count-data>\n"
            + box("gnc:book", text, version: "2.0.0") + "</gnc-v2>\n"
    }

    private static let names = [
        "gnc", "act", "book", "cd", "cmdty", "price", "slot", "split", "sx", "trn", "ts", "fs", "bgt", "recurrence", "lot", "addr", "billterm", "bt-days", "bt-prox", "cust", "employee",
        "entry", "invoice", "job", "order", "owner", "taxtable", "tte", "vendor",
    ].map { "xmlns:\($0)=\"http://www.gnucash.org/XML/\($0)\"" }.joined(separator: " ")

    private func family(_ root: String, _ below: [String: [Row]]) -> [String] {
        var found = [root], next = 0
        while next < found.count {
            found += (below[found[next]] ?? []).compactMap { $0["guid"] }.filter { !found.contains($0) }
            next += 1
        }
        return found
    }

    /// Each one after the one that it is in.
    private func tree(_ accounts: [Row], _ below: [String: [Row]]) throws -> [Row] {
        let known = Set(accounts.compactMap { $0["guid"] })
        var sorted = accounts.filter { $0["parent_guid"].map { !known.contains($0) } ?? true }, next = 0
        while next < sorted.count {
            sorted += below[sorted[next]["guid"] ?? ""] ?? []
            guard sorted.count <= accounts.count else { throw BookFormatError.malformedXML }
            next += 1
        }
        // Some in a circle.
        guard sorted.count == accounts.count else { throw BookFormatError.malformedXML }
        return sorted
    }

    private func commodity(_ row: Row) -> String {
        var text = tag("cmdty:space", row["namespace"]) + tag("cmdty:id", row["mnemonic"])
        if row["namespace"] != "CURRENCY" { text += tag("cmdty:name", row["fullname"]) + tag("cmdty:xcode", row["cusip"]) + tag("cmdty:fraction", row["fraction"]) }
        if row.isOn("quote_flag") { text += "<cmdty:get_quotes/>\n" + tag("cmdty:quote_source", row["quote_source"]) + (row["quote_tz"] == nil ? "<cmdty:quote_tz/>\n" : tag("cmdty:quote_tz", row["quote_tz"])) }
        return box("gnc:commodity", text + slots("cmdty:slots", of: row["guid"]), version: "2.0.0")
    }

    private func price(_ row: Row) -> String {
        box(
            "price", guid("price:id", row["guid"]) + unit("price:commodity", row["commodity_guid"]) + unit("price:currency", row["currency_guid"]) + date("price:time", row["date"])
                + tag("price:source", row["source"]) + tag("price:type", row["type"]) + tag("price:value", row.fraction("value")))
    }

    private func account(_ row: Row, _ lots: [Row]) -> String {
        func on(_ name: String) -> [(key: String, value: String)] { row.isOn(name) ? [(name, "<slot:value type=\"string\">true</slot:value>\n")] : [] }
        let unit = unit("act:commodity", row["commodity_guid"])
        var text = tag("act:name", row.values["name"] ?? "") + guid("act:id", row["guid"]) + tag("act:type", row["account_type"]) + unit
        if !unit.isEmpty { text += tag("act:commodity-scu", row["commodity_scu"]) + (row.isOn("non_std_scu") ? "<act:non-standard-scu/>\n" : "") }
        text += tag("act:code", row["code"]) + tag("act:description", row["description"]) + slots("act:slots", of: row["guid"], more: on("hidden") + on("placeholder"))
        text += guid("act:parent", row["parent_guid"])
        if !lots.isEmpty { text += box("act:lots", lots.map { box("gnc:lot", guid("lot:id", $0["guid"]) + slots("lot:slots", of: $0["guid"]), version: "2.0.0") }.joined()) }
        return box("gnc:account", text, version: "2.0.0")
    }

    private func transaction(_ row: Row, _ sides: [Row]) -> String {
        var text = guid("trn:id", row["guid"]) + unit("trn:currency", row["currency_guid"]) + tag("trn:num", row["num"]) + date("trn:date-posted", row["post_date"])
        text += date("trn:date-entered", row["enter_date"]) + tag("trn:description", row.values["description"] ?? "") + slots("trn:slots", of: row["guid"])
        return box("gnc:transaction", text + box("trn:splits", sides.map(side).joined()), version: "2.0.0")
    }

    private func side(_ row: Row) -> String {
        // The beginning of time stands for none.
        let reconciled = row["reconcile_date"].flatMap { $0.hasPrefix("1970") ? nil : $0 }
        var text = guid("split:id", row["guid"]) + tag("split:memo", row["memo"]) + tag("split:action", row["action"]) + tag("split:reconciled-state", row["reconcile_state"] ?? "n")
        text += date("split:reconcile-date", reconciled) + tag("split:value", row.fraction("value")) + tag("split:quantity", row.fraction("quantity")) + guid("split:account", row["account_guid"])
        return box("trn:split", text + guid("split:lot", row["lot_guid"]) + slots("split:slots", of: row["guid"]))
    }

    private func recurrence(_ row: Row, _ name: String) -> String {
        let shift = row["recurrence_weekend_adjust"].flatMap { $0 == "none" ? nil : $0 }
        return box(
            name, tag("recurrence:mult", row["recurrence_mult"]) + tag("recurrence:period_type", row["recurrence_period_type"]) + day("recurrence:start", row["recurrence_period_start"])
                + tag("recurrence:weekend_adj", shift), version: "1.0.0")
    }

    private func schedule(_ row: Row) -> String {
        func yes(_ name: String) -> String { row.isOn(name) ? "y" : "n" }
        var text = guid("sx:id", row["guid"]) + tag("sx:name", row.values["name"] ?? "") + tag("sx:enabled", yes("enabled")) + tag("sx:autoCreate", yes("auto_create"))
        text += tag("sx:autoCreateNotify", yes("auto_notify")) + tag("sx:advanceCreateDays", row["adv_creation"] ?? "0") + tag("sx:advanceRemindDays", row["adv_notify"] ?? "0")
        text += tag("sx:instanceCount", row["instance_count"] ?? "1") + day("sx:start", row["start_date"]) + day("sx:last", row["last_occur"])
        if row.isOn("num_occur") { text += tag("sx:num-occur", row["num_occur"]) + tag("sx:rem-occur", row["rem_occur"] ?? "0") } else { text += day("sx:end", row["end_date"]) }
        text += guid("sx:templ-acct", row["template_act_guid"]) + box("sx:schedule", (recurrences[row["guid"] ?? ""] ?? []).map { recurrence($0, "gnc:recurrence") }.joined())
        return box("gnc:schedxaction", text + slots("sx:slots", of: row["guid"]), version: "2.0.0")
    }

    private func budget(_ row: Row, _ amounts: [Row]) -> String {
        let id = row["guid"] ?? ""
        // Since GnuCash 4 they have a table of their own, and may be among the slots as well.
        let planned = Dictionary(grouping: amounts) { $0["account_guid"] ?? "" }.sorted { $0.key < $1.key }.map { account, rows in
            let frame = rows.map { box("slot", tag("slot:key", $0["period_num"]) + "<slot:value type=\"numeric\">\($0.fraction("amount") ?? "0/1")</slot:value>\n") }.joined()
            return (key: account, value: "<slot:value type=\"frame\">\n\(frame)</slot:value>\n")
        }
        let old = Set(planned.map(\.key)), kept = entries(under: id, prefix: "", without: old), new = planned.map { box("slot", tag("slot:key", $0.key) + $0.value) }.joined()
        var text = guid("bgt:id", id) + tag("bgt:name", row.values["name"] ?? "") + tag("bgt:description", row.values["description"] ?? "") + tag("bgt:num-periods", row["num_periods"])
        text += (recurrences[id] ?? []).prefix(1).map { recurrence($0, "bgt:recurrence") }.joined()
        return box("gnc:budget", text + (kept.isEmpty && new.isEmpty ? "" : box("bgt:slots", kept + new)), version: "2.0.0")
    }

    // MARK: Business

    private func owner(_ name: String, _ type: String?, _ id: String?) -> String {
        guard let kind = type.flatMap({ ["2": "gncCustomer", "3": "gncJob", "4": "gncVendor", "5": "gncEmployee"][$0] }), let id else { return "" }
        return box(name, tag("owner:type", kind) + guid("owner:id", id), version: "2.0.0")
    }

    private func address(_ name: String, _ row: Row, _ prefix: String) -> String {
        box(name, ["name", "addr1", "addr2", "addr3", "addr4", "phone", "fax", "email"].map { tag("addr:\($0)", row["\(prefix)_\($0)"]) }.joined(), version: "2.0.0")
    }

    private func business() throws -> String {
        func each(_ table: String, _ name: String, _ content: (Row) -> String) throws -> String { try tables.rows(table).map { box("gnc:\(name)", content($0), version: "2.0.0") }.joined() }
        func flag(_ row: Row, _ name: String) -> String { row.isOn(name) ? "1" : "0" }
        func children(_ table: String) throws -> [String: String] {
            Dictionary(try tables.rows(table).compactMap { row in row["parent"].flatMap { parent in row["guid"].map { (parent, $0) } } }, uniquingKeysWith: { _, last in last })
        }
        let terms = try children("billterms"), taxes = try children("taxtables")
        let rates = Dictionary(grouping: try tables.rows("taxtable_entries")) { $0["taxtable"] ?? "" }
        var text = try each("billterms", "GncBillTerm") { row in
            let isDays = row["type"] != "GNC_TERM_TYPE_PROXIMO", prefix = isDays ? "bt-days" : "bt-prox"
            var how = tag("\(prefix):due-day\(isDays ? "s" : "")", row["duedays"])
            if row.isOn("discountdays") { how += tag("\(prefix):disc-day\(isDays ? "s" : "")", row["discountdays"]) }
            how += tag("\(prefix):discount", row.amount("discount"))
            if !isDays, row.isOn("cutoff") { how += tag("bt-prox:cutoff-day", row["cutoff"]) }
            return guid("billterm:guid", row["guid"]) + tag("billterm:name", row.values["name"]) + tag("billterm:desc", row.values["description"]) + tag("billterm:refcount", row["refcount"])
                + tag("billterm:invisible", flag(row, "invisible")) + guid("billterm:child", terms[row["guid"] ?? ""]) + guid("billterm:parent", row["parent"])
                + box(isDays ? "billterm:days" : "billterm:proximo", how) + slots("billterm:slots", of: row["guid"])
        }
        text += try each("customers", "GncCustomer") { row in
            var all = guid("cust:guid", row["guid"]) + tag("cust:name", row.values["name"]) + tag("cust:id", row.values["id"]) + address("cust:addr", row, "addr")
            all += address("cust:shipaddr", row, "shipaddr") + tag("cust:notes", row["notes"]) + guid("cust:terms", row["terms"])
            all += tag("cust:taxincluded", ["1": "YES", "2": "NO"][row["tax_included"] ?? ""] ?? "USEGLOBAL") + tag("cust:active", flag(row, "active"))
            all += tag("cust:discount", row.fraction("discount")) + tag("cust:credit", row.fraction("credit")) + unit("cust:currency", row["currency"])
            return all + tag("cust:use-tt", flag(row, "tax_override")) + guid("cust:taxtable", row["taxtable"]) + slots("cust:slots", of: row["guid"])
        }
        text += try each("employees", "GncEmployee") { row in
            var all = guid("employee:guid", row["guid"]) + tag("employee:username", row.values["username"] ?? "") + tag("employee:id", row.values["id"]) + address("employee:addr", row, "addr")
            all += tag("employee:language", row["language"]) + tag("employee:acl", row["acl"]) + tag("employee:active", flag(row, "active")) + tag("employee:workday", row.fraction("workday"))
            all += tag("employee:rate", row.fraction("rate")) + unit("employee:currency", row["currency"])
            return all + guid("employee:ccard", row["ccard_guid"]) + slots("employee:slots", of: row["guid"])
        }
        text += try each("entries", "GncEntry") { row in
            var all = guid("entry:guid", row["guid"]) + date("entry:date", row["date"]) + date("entry:entered", row["date_entered"]) + tag("entry:description", row["description"])
            all += tag("entry:action", row["action"]) + tag("entry:notes", row["notes"]) + tag("entry:qty", row.fraction("quantity"))
            all += guid("entry:i-acct", row["i_acct"]) + tag("entry:i-price", row.amount("i_price")) + tag("entry:i-discount", row.amount("i_discount")) + guid("entry:invoice", row["invoice"])
            if row["invoice"] != nil {
                all += tag("entry:i-disc-type", row["i_disc_type"]) + tag("entry:i-disc-how", row["i_disc_how"]) + tag("entry:i-taxable", flag(row, "i_taxable")) + tag("entry:i-taxincluded", flag(row, "i_taxincluded"))
            }
            all += guid("entry:i-taxtable", row["i_taxtable"]) + guid("entry:b-acct", row["b_acct"]) + tag("entry:b-price", row.amount("b_price")) + guid("entry:bill", row["bill"])
            if row["bill"] != nil {
                all += tag("entry:billable", flag(row, "billable")) + owner("entry:billto", row["billto_type"], row["billto_guid"]) + tag("entry:b-taxable", flag(row, "b_taxable"))
                all += tag("entry:b-taxincluded", flag(row, "b_taxincluded")) + tag("entry:b-pay", row["b_paytype"] == "2" ? "CARD" : "CASH")
            }
            return all + guid("entry:b-taxtable", row["b_taxtable"]) + guid("entry:order", row["order_guid"]) + slots("entry:slots", of: row["guid"])
        }
        text += try each("invoices", "GncInvoice") { row in
            var all = guid("invoice:guid", row["guid"]) + tag("invoice:id", row.values["id"]) + owner("invoice:owner", row["owner_type"], row["owner_guid"]) + date("invoice:opened", row["date_opened"])
            all += date("invoice:posted", row["date_posted"]) + guid("invoice:terms", row["terms"]) + tag("invoice:billing_id", row["billing_id"]) + tag("invoice:notes", row["notes"])
            all += tag("invoice:active", flag(row, "active")) + guid("invoice:posttxn", row["post_txn"]) + guid("invoice:postlot", row["post_lot"]) + guid("invoice:postacc", row["post_acc"])
            all += unit("invoice:currency", row["currency"]) + owner("invoice:billto", row["billto_type"], row["billto_guid"]) + tag("invoice:charge-amt", row.amount("charge_amt"))
            return all + slots("invoice:slots", of: row["guid"])
        }
        text += try each("jobs", "GncJob") { row in
            guid("job:guid", row["guid"]) + tag("job:id", row.values["id"]) + tag("job:name", row.values["name"]) + tag("job:reference", row["reference"]) + owner("job:owner", row["owner_type"], row["owner_guid"])
                + tag("job:active", flag(row, "active")) + slots("job:slots", of: row["guid"])
        }
        text += try each("orders", "GncOrder") { row in
            guid("order:guid", row["guid"]) + tag("order:id", row.values["id"]) + owner("order:owner", row["owner_type"], row["owner_guid"]) + date("order:opened", row["date_opened"])
                + date("order:closed", row["date_closed"]) + tag("order:notes", row["notes"]) + tag("order:reference", row["reference"]) + tag("order:active", flag(row, "active"))
        }
        text += try each("taxtables", "GncTaxTable") { row in
            let entries = (rates[row["guid"] ?? ""] ?? []).map {
                box("gnc:GncTaxTableEntry", guid("tte:acct", $0["account"]) + tag("tte:amount", $0.fraction("amount")) + tag("tte:type", $0["type"] == "1" ? "VALUE" : "PERCENT"))
            }.joined()
            return guid("taxtable:guid", row["guid"]) + tag("taxtable:name", row.values["name"]) + tag("taxtable:refcount", row["refcount"]) + tag("taxtable:invisible", flag(row, "invisible"))
                + guid("taxtable:child", taxes[row["guid"] ?? ""]) + guid("taxtable:parent", row["parent"]) + box("taxtable:entries", entries)
        }
        text += try each("vendors", "GncVendor") { row in
            var all = guid("vendor:guid", row["guid"]) + tag("vendor:name", row.values["name"]) + tag("vendor:id", row.values["id"]) + address("vendor:addr", row, "addr") + tag("vendor:notes", row["notes"])
            all += guid("vendor:terms", row["terms"]) + tag("vendor:taxincluded", row["tax_inc"] ?? "USEGLOBAL") + tag("vendor:active", flag(row, "active")) + unit("vendor:currency", row["currency"])
            return all + tag("vendor:use-tt", flag(row, "tax_override")) + guid("vendor:taxtable", row["tax_table"]) + slots("vendor:slots", of: row["guid"])
        }
        return text
    }
}
