// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Lists that come in as a table. The columns, and what becomes of each row, are those of GnuCash 5.16, found by using it.
/// With headings, the columns can be in any order.
public enum ImportedList: String, Codable, CaseIterable, Sendable {
    case accounts, entries, prices, customers, vendors
}

public struct ListChoices: Sendable {
    /// Counts only when the file does not tell.
    public var dayFirst = false
    /// What the prices are of, when the file does not say it.
    public var unit: CommodityRef?
    public var replacesPrices = false
    /// For entries: the name of the file, and the accounts that somebody chose for what the file calls them.
    public var fileName = ""
    public var accounts: [String: Guid] = [:]

    public init(dayFirst: Bool = false, unit: CommodityRef? = nil, replacesPrices: Bool = false) { (self.dayFirst, self.unit, self.replacesPrices) = (dayFirst, unit, replacesPrices) }
}

/// What a file would do to the book, or did.
public struct ListOutcome: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public enum Fate: Equatable, Sendable { case new, changed, same, unusable }

        public let title: String
        /// What it says, or why it cannot be taken.
        public let note: String
        public let fate: Fate
    }

    /// An account or a category of the file.
    public struct Place: Equatable, Sendable {
        /// Empty for entries without a category.
        public let name: String
        /// Where it goes in the book. Nil when it is new, or not known.
        public let account: Guid?
        /// What is made for it.
        public let newPath: String?
    }

    public let rows: [Row]
    public let asksForDates: Bool
    public let asksForUnit: Bool
    public var places: [Place] = []
}

/// Rows and the places of the columns.
private struct ListTable {
    var rows: [[String]]
    var places: [String: Int]
    let hasHeadings: Bool

    static let accountColumns: [(String, [String])] = [
        ("type", ["type", "accounttype"]), ("path", ["fullaccountname", "fullname", "accountfullname"]), ("name", ["accountname", "name"]), ("code", ["accountcode", "code"]),
        ("about", ["description"]), ("color", ["accountcolor", "color"]), ("notes", ["notes"]), ("symbol", ["symbol", "commoditym"]), ("market", ["namespace", "commodityn"]),
        ("hidden", ["hidden"]), ("tax", ["taxinfo", "tax"]), ("group", ["placeholder"]),
    ]
    static let partnerColumns: [(String, [String])] = [
        ("id", ["id", "number", "customerid", "vendorid", "customernumber", "vendornumber"]), ("company", ["company", "companyname", "customer", "vendor", "customername", "vendorname"]),
        ("name", ["name", "contact", "contactname"]), ("addr1", ["addr1", "address1", "address", "street"]), ("addr2", ["addr2", "address2"]), ("addr3", ["addr3", "address3"]),
        ("addr4", ["addr4", "address4"]), ("phone", ["phone", "telephone"]), ("fax", ["fax"]), ("email", ["email", "mail"]), ("notes", ["notes", "note"]),
        ("shipname", ["shipname", "shippingname"]), ("shipaddr1", ["shipaddr1", "shippingaddress1"]), ("shipaddr2", ["shipaddr2", "shippingaddress2"]),
        ("shipaddr3", ["shipaddr3", "shippingaddress3"]), ("shipaddr4", ["shipaddr4", "shippingaddress4"]), ("shipphone", ["shipphone", "shippingphone"]),
        ("shipfax", ["shipfax", "shippingfax"]), ("shipmail", ["shipmail", "shippingemail"]),
    ]
    static let priceColumns: [(String, [String])] = [
        ("day", ["date", "day"]), ("price", ["amount", "price", "value", "close", "last", "rate"]), ("symbol", ["fromsymbol", "symbol", "ticker", "commodity", "security", "from"]),
        ("market", ["fromnamespace", "namespace", "market", "exchange"]), ("currency", ["currencyto", "currency", "to"]),
    ]

    init(_ data: Data, _ columns: [(String, [String])], needs: [String]) {
        let table = parseCsvTable(StatementFile.text(of: data)), heads = table.header.map { $0.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) } }
        var found: [String: Int] = [:]
        for (column, names) in columns {
            if let place = names.lazy.compactMap({ heads.firstIndex(of: $0) }).first, !found.values.contains(place) { found[column] = place }
        }
        let isNamed = needs.allSatisfy { found[$0] != nil }
        rows = isNamed ? table.rows : [table.header] + table.rows
        places = isNamed ? found : Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($0.element.0, $0.offset) })
        hasHeadings = isNamed
    }

    func cell(_ row: [String], _ column: String) -> String { known(row, column) ?? "" }

    /// Nil when the file has no such column.
    func known(_ row: [String], _ column: String) -> String? {
        guard let place = places[column] else { return nil }
        guard row.indices.contains(place) else { return "" }
        return String(Csv.plain(row[place].trimmingCharacters(in: .whitespacesAndNewlines)).prefix(2000))
    }
}

extension BookStore {
    /// Says what a file would do, and does it unless it is only a trial. Rows that cannot be taken are left out.
    public func take(_ list: ImportedList, _ data: Data, _ choices: ListChoices = .init(), isTrial: Bool, ids: any IDGenerator) throws -> ListOutcome {
        guard let document else { throw BookStoreError.cannotOpen }
        let (outcome, changes) = switch list {
        case .accounts: try planAccounts(data, in: document, ids)
        case .entries: try planEntries(data, choices, in: document, ids)
        case .prices: try planPrices(data, choices, in: document, ids)
        case .customers: try planPartners(data, .invoice, in: document, ids)
        case .vendors: try planPartners(data, .bill, in: document, ids)
        }
        if !isTrial, !changes.isEmpty {
            for change in changes { change() }
            try save()
        }
        return outcome
    }

    private typealias Plan = (ListOutcome, [() -> Void])

    // MARK: Accounts

    /// One that is there gets another number, description, notes and color, and nothing else.
    private func planAccounts(_ data: Data, in document: XMLBookDocument, _ ids: any IDGenerator) throws -> Plan {
        let table = ListTable(data, ListTable.accountColumns, needs: ["type", "path"])
        guard table.hasHeadings || table.rows.contains(where: { $0.count >= 12 }) else {
            throw ImportFormatError(say("This is not a list of accounts. The file needs the columns \"Type\" and \"Full Account Name\", as GnuCash writes them."))
        }
        let all = document.accounts(), root = all.first { $0.type == "ROOT" }?.guid, own = document.currency()?.code ?? "USD"
        let securities = Dictionary(document.securities().map { ($0.ref, $0) }, uniquingKeysWith: { one, _ in one }), colors = document.accountColors()
        var known: [String: (guid: Guid, type: String)] = [:], rows: [ListOutcome.Row] = [], changes: [() -> Void] = []
        let parents = Dictionary(all.map { ($0.guid, $0) }, uniquingKeysWith: { one, _ in one })
        for account in all where account.type != "ROOT" {
            var names = [account.name], next = account.parentGuid, seen: Set<Guid> = [account.guid]
            while let place = next, place != root, seen.insert(place).inserted, let above = parents[place] { (names, next) = ([above.name] + names, above.parentGuid) }
            known[names.joined(separator: ":")] = (account.guid, account.type)
        }
        for row in table.rows {
            let path = table.cell(row, "path"), parts = path.split(separator: ":").map(String.init), type = table.cell(row, "type").uppercased()
            func add(_ note: String, _ fate: ListOutcome.Row.Fate) { rows.append(.init(title: path.isEmpty ? table.cell(row, "name") : path, note: note, fate: fate)) }
            guard let name = parts.last, table.known(row, "name").map({ $0.isEmpty || $0 == name }) ?? true else {
                add(say("Its name and its place do not fit together."), .unusable)
                continue
            }
            // An empty cell takes nothing away from an account that is there, as in GnuCash 5.16.
            func given(_ column: String) -> String? { table.known(row, column).flatMap { $0.isEmpty ? nil : $0 } }
            let code = given("code"), about = given("about"), notes = given("notes"), color = given("color").map { AccountColor($0) }
            if let old = known[path] {
                guard let account = document.account(old.guid) else {
                    add(say("It is in the file twice."), .unusable)
                    continue
                }
                let isSame = (code ?? account.code) == account.code && (about ?? account.description) == account.description
                    && (notes ?? document.notes(ofAccount: old.guid)) == document.notes(ofAccount: old.guid) && (color ?? colors[old.guid]) == colors[old.guid]
                add("", isSame ? .same : .changed)
                guard !isSame else { continue }
                changes.append {
                    document.updateAccount(
                        old.guid, name: account.name, type: account.type, parentGuid: account.parentGuid, code: code ?? account.code, description: about ?? account.description,
                        hidden: account.hidden, placeholder: account.placeholder)
                    if let notes { document.setNotes(notes, ofAccount: old.guid) }
                    if let color, color != colors[old.guid] { document.setColor(color, ofAccount: old.guid) }
                }
                continue
            }
            guard AccountType(rawValue: type) != nil || type == "STOCK" || type == "MUTUAL" else {
                add(say("\"\(type)\" is not a kind of account."), .unusable)
                continue
            }
            let above = parts.count > 1 ? known[parts.dropLast().joined(separator: ":")] : nil, isShares = type == "STOCK" || type == "MUTUAL"
            if let above, !AccountType.can(type, standBelow: above.type) {
                add(say("This kind of account cannot be there."), .unusable)
                continue
            }
            let symbol = table.cell(row, "symbol"), market = table.cell(row, "market"), security = securities[.init(space: market, id: symbol)]
            guard isShares ? security != nil : symbol.isEmpty || Locale.commonISOCurrencyCodes.contains(symbol.uppercased()) else {
                add(symbol.isEmpty ? say("It does not say which shares it holds.") : say("Your book has no \(symbol). Add it under Shares and funds first."), .unusable)
                continue
            }
            guard above != nil || parts.count == 1 || known[name] == nil else {
                add(say("There is another account with that name in the same place."), .unusable)
                continue
            }
            let guid = ids.guid(), parent = above?.guid ?? root, isHidden = table.cell(row, "hidden").uppercased() == "T", isGroup = table.cell(row, "group").uppercased() == "T"
            known[path] = (guid, type)
            // As GnuCash does it.
            if above == nil, parts.count > 1 {
                known[name] = (guid, type)
                add(say("There is no account for it to be in, so it goes to the top."), .new)
            } else {
                add("", .new)
            }
            changes.append {
                document.createAccount(
                    guid: guid, name: name, type: type, parentGuid: parent, code: code ?? "", description: about ?? "", hidden: isHidden, placeholder: isGroup, commodityGuid: nil)
                if let security {
                    document.keep(guid, in: Security(market: market, code: symbol, name: security.name, isFund: type == "MUTUAL"))
                } else {
                    document.keep(guid, in: symbol.isEmpty ? own : symbol.uppercased())
                }
                if let notes { document.setNotes(notes, ofAccount: guid) }
                if case .some(.some(let color)) = color { document.setColor(color, ofAccount: guid) }
            }
        }
        return (.init(rows: rows, asksForDates: false, asksForUnit: false), changes)
    }

    // MARK: Prices

    private func planPrices(_ data: Data, _ choices: ListChoices, in document: XMLBookDocument, _ ids: any IDGenerator) throws -> Plan {
        var table = ListTable(data, ListTable.priceColumns, needs: ["day", "price"])
        let securities = document.securities().map(\.ref), markets = Set(securities.map(\.space)).union(["CURRENCY"])
        if !table.hasHeadings {
            guard let places = Self.guessPrices(table.rows, markets) else {
                throw ImportFormatError(say("These are not prices. The file needs a column \"date\" and a column \"price\"."))
            }
            table.places = places
        }
        let days = table.rows.map { table.cell($0, "day") }, found = try StatementFile.dayFirst(days)
        let own = document.currency()?.code ?? "USD", old = document.prices(), saysUnit = table.places["symbol"] != nil
        var rows: [ListOutcome.Row] = [], changes: [() -> Void] = [], taken: Set<String> = []
        let byDay = Dictionary(grouping: old) { [$0.commodity.today.space, $0.commodity.today.id, $0.currency.today.id, String($0.date.prefix(10))].joined(separator: "\n") }
        for row in table.rows {
            let symbol = table.cell(row, "symbol"), text = table.cell(row, "price"), dayText = table.cell(row, "day")
            func add(_ title: String, _ note: String, _ fate: ListOutcome.Row.Fate) { rows.append(.init(title: title, note: note, fate: fate)) }
            guard let day = StatementFile.date(dayText, dayFirst: found ?? choices.dayFirst) else {
                add(symbol, say("\"\(dayText)\" is not a date."), .unusable)
                continue
            }
            guard let value = InvoiceFile.number(text), value.num > 0 else {
                add(symbol, say("\"\(text)\" is not a price."), .unusable)
                continue
            }
            let currency = table.cell(row, "currency").isEmpty ? own : table.cell(row, "currency").uppercased()
            guard let unit = saysUnit ? Self.unit(symbol, table.cell(row, "market"), securities) : choices.unit else {
                add(symbol, saysUnit ? say("Your book has no \(symbol). Add it under Shares and funds first.") : say("Choose what these prices are of."), .unusable)
                continue
            }
            guard Locale.commonISOCurrencyCodes.contains(currency), unit != CommodityRef(space: "CURRENCY", id: currency) else {
                add(unit.id, say("\"\(currency)\" is not another currency."), .unusable)
                continue
            }
            let key = [unit.space, unit.id, currency, day].joined(separator: "\n"), title = "\(unit.id)  \(day)", note = Csv.number(value) + " " + currency
            guard taken.insert(key).inserted else {
                add(title, say("There is another price for this day in the file."), .unusable)
                continue
            }
            let same = byDay[key] ?? []
            if same.contains(where: { $0.value.normalized() == value.normalized() }) {
                add(title, note, .same)
                continue
            }
            guard same.isEmpty || choices.replacesPrices else {
                add(title, say("Your book has another price for this day."), .unusable)
                continue
            }
            add(title, note, same.isEmpty ? .new : .changed)
            let guid = ids.guid()
            changes.append {
                for one in same { document.deletePrice(one.guid) }
                document.createPrice(guid: guid, commodity: unit, currency: .init(space: "CURRENCY", id: currency), date: day, type: "last", value: value, source: "user:price")
            }
        }
        let isUnclear = found == nil && days.contains { StatementFile.numbers($0) != nil }
        return (.init(rows: rows, asksForDates: isUnclear, asksForUnit: !saysUnit), changes)
    }

    /// A market that is not given does not matter as long as only one has the symbol.
    private static func unit(_ symbol: String, _ market: String, _ securities: [CommodityRef]) -> CommodityRef? {
        let isCurrency = market.isEmpty || ["CURRENCY", "ISO4217"].contains(market.uppercased()), found = securities.filter { $0.id == symbol && (market.isEmpty || $0.space == market) }
        if found.count == 1 { return found[0] }
        return found.isEmpty && isCurrency && Locale.commonISOCurrencyCodes.contains(symbol.uppercased()) ? .init(space: "CURRENCY", id: symbol.uppercased()) : nil
    }

    /// GnuCash lets a person name the columns. Here, what is in them says it.
    private static func guessPrices(_ rows: [[String]], _ markets: Set<String>) -> [String: Int]? {
        guard let width = rows.map(\.count).min(), width >= 2 else { return nil }
        func all(_ column: Int, _ fits: (String) -> Bool) -> Bool { rows.allSatisfy { fits($0[column].trimmingCharacters(in: .whitespacesAndNewlines)) } }
        var free = Array(0..<width), places: [String: Int] = [:]
        func take(_ name: String, from columns: [Int], _ fits: (String) -> Bool) {
            guard let place = columns.first(where: { free.contains($0) && all($0, fits) }) else { return }
            places[name] = place
            free.removeAll { $0 == place }
        }
        take("day", from: free) { StatementFile.date($0, dayFirst: false) != nil || StatementFile.date($0, dayFirst: true) != nil }
        take("price", from: free) { InvoiceFile.number($0) != nil }
        guard places.count == 2 else { return nil }
        take("market", from: free) { markets.contains($0) || $0.isEmpty }
        // The one that it is paid in comes last.
        take("currency", from: free.count > 1 ? free.reversed() : places["market"] == nil ? free : []) { Locale.commonISOCurrencyCodes.contains($0.uppercased()) }
        take("symbol", from: free) { !$0.isEmpty }
        return places
    }

    // MARK: Customers and vendors

    /// A number that is there changes that one, in all columns that the file has. Without a number, one with the same name is changed, so that
    /// nothing comes twice when a file does; GnuCash makes another.
    private func planPartners(_ data: Data, _ kind: BusinessKind, in document: XMLBookDocument, _ ids: any IDGenerator) throws -> Plan {
        var table = ListTable(data, ListTable.partnerColumns, needs: [])
        // Two columns with names that are known are headings.
        let heads = parseCsvTable(StatementFile.text(of: data)).header.map { $0.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) } }
        let known = Set(ListTable.partnerColumns.flatMap(\.1))
        if heads.count(where: known.contains) < min(2, heads.count) || heads.isEmpty {
            table.rows = [parseCsvTable(StatementFile.text(of: data)).header] + table.rows
            table.places = Dictionary(uniqueKeysWithValues: ListTable.partnerColumns.enumerated().map { ($0.element.0, $0.offset) })
            guard table.rows.contains(where: { $0.count >= 18 }) else {
                throw ImportFormatError(say("This is not a list of customers or vendors. The file needs headings such as \"id\", \"company\", \"name\" and \"email\", or GnuCash's columns."))
            }
        }
        var owners = document.owners(kind).map { (guid: $0.guid, number: $0.number, name: $0.fields.name, old: Optional($0.fields)) }
        let own = document.currency()?.code ?? "USD", given = table.rows.map { table.cell($0, "id") }
        var rows: [ListOutcome.Row] = [], changes: [() -> Void] = []
        for row in table.rows {
            func cell(_ name: String) -> String { String(table.cell(row, name).prefix(500)) }
            let number = cell("id"), company = cell("company").isEmpty ? cell("name") : cell("company")
            let place = number.isEmpty ? owners.firstIndex { $0.name.lowercased() == company.lowercased() && !company.isEmpty } : owners.firstIndex { $0.number == number }
            var fields = place.flatMap { owners[$0].old } ?? PartnerFields(name: "")
            guard !company.isEmpty else {
                rows.append(.init(title: number, note: say("It has no name."), fate: .unusable))
                continue
            }
            let before = fields
            fields.name = company
            if table.places["name"] != nil { fields.contact = cell("name") }
            let old = fields.address, address = (0..<4).map { index in table.places["addr\(index + 1)"] == nil ? (old.indices.contains(index) ? old[index] : "") : cell("addr\(index + 1)") }
            if address != (0..<4).map({ old.indices.contains($0) ? old[$0] : "" }) { fields.address = address }
            if table.places["phone"] != nil { fields.phone = cell("phone") }
            if table.places["email"] != nil { fields.email = cell("email") }
            if table.places["notes"] != nil { fields.notes = cell("notes") }
            let guid = place.map { owners[$0].guid } ?? ids.guid()
            var ship: [String: String] = [:]
            if kind == .invoice {
                for (name, column) in [("name", "shipname"), ("addr1", "shipaddr1"), ("addr2", "shipaddr2"), ("addr3", "shipaddr3"), ("addr4", "shipaddr4"), ("phone", "shipphone"), ("fax", "shipfax"), ("email", "shipmail")]
                where table.places[column] != nil { ship[name] = cell(column) }
            }
            let fax = table.places["fax"] == nil ? nil : cell("fax"), isNew = place == nil
            let isSame = !isNew && fields == before && document.hasContacts(fax: fax, shipping: ship, ofOwner: guid)
            rows.append(.init(
                title: number.isEmpty ? company : "\(number)  \(company)", note: [fields.contact, fields.address.first ?? "", fields.email].filter { !$0.isEmpty }.joined(separator: ", "),
                fate: isNew ? .new : isSame ? .same : .changed))
            if let place { (owners[place].name, owners[place].old) = (company, fields) } else { owners.append((guid, number, company, fields)) }
            guard !isSame else { continue }
            changes.append {
                if isNew {
                    let free = number.isEmpty ? Self.next(kind.partnerCounter, taken: document.owners(kind).map(\.number) + given, in: document) : number
                    document.addOwner(guid, kind, number: free, fields, currency: own)
                } else {
                    document.changeOwner(guid, number: document.owners(kind).first { $0.guid == guid }?.number ?? number, fields)
                }
                document.setContacts(fax: fax, shipping: ship, ofOwner: guid)
            }
        }
        return (.init(rows: rows, asksForDates: false, asksForUnit: false), changes)
    }
}
