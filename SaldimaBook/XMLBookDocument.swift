// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import SaldimaCore

/// A live, mutable GnuCash XML book. Keeps the original parsed element tree
/// and mutates known objects (accounts, transactions, splits) in place, so
/// prices, lots, scheduled transactions, business objects and unmodelled
/// slots survive a parse/edit/serialize round trip untouched -- unlike a
/// writer that always regenerates a minimal document from a narrow
/// snapshot, which would silently drop anything it doesn't model.
///
/// This is `BookStore`'s live model once XML (not SQLite) is the canonical
/// on-disk format; it never imports SQLite -- `SQLiteBook` and
/// `BookImporter` sit at that import boundary.
///
/// The tree is a hand-rolled `XNode`, not Foundation's `XMLDocument`/
/// `XMLElement`: those DOM classes exist on macOS and on Linux's
/// swift-corelibs-foundation, but not on iOS, which only ships the SAX
/// `XMLParser`. A pure-Swift tree (String/Array/Dictionary only) behaves
/// identically on every platform this app ships to or tests on.
/// One template split of a scheduled transaction: a real posting account
/// and a signed, fixed numeric amount (positive debit, negative credit).
/// Milestone-1 scope, mirroring the web's locked design
/// (`johnarleyburns/saldima#98`): formulas are written for file
/// compatibility but never evaluated -- only this fixed numeric amount is
/// used when a due instance is posted. Top-level (not nested in
/// `XMLBookDocument`) because `BookStore` passes these across the same
/// boundary `BookSnapshot`/`SnapshotSplit` already do.
struct ScheduledSplitRow: Sendable, Hashable {
    let accountGuid: Guid
    let value: Money
    var memo = ""
    var action = ""
    /// Instead of the value.
    var formula: ScheduledFormula?
    /// What the account gets, when it is in another currency.
    var quantity: Money?
}

/// A schedule's end condition -- mutually exclusive on disk
/// (`sx:num-occur`/`sx:rem-occur` vs `sx:end`), `nil` for "no end".
enum ScheduledEnd: Sendable, Hashable {
    case occurrences(Int)
    case date(String)
}

/// A `gnc:schedxaction`, read back from (or about to be written to) the
/// document. `start`/`recurrence`/`templateSplits` are immutable once
/// created -- matching the web's own `UpdateScheduledTransactionInput`,
/// which patches only the six fields `updateScheduledTransaction` accepts.
struct ScheduledTransactionRow: Sendable, Hashable, Identifiable {
    let guid: Guid
    let name: String
    let enabled: Bool
    let autoCreate: Bool
    let autoCreateNotify: Bool
    let advanceCreateDays: Int
    let advanceRemindDays: Int
    let instanceCount: Int
    let start: String
    let last: String?
    let end: ScheduledEnd?
    let templateAccountGuid: Guid
    /// Hardly any has more than one. The 5th and the 20th of each month are two.
    let recurrences: [Recurrence]
    /// How often it still happens, when that was limited.
    let remaining: Int?
    /// Nil when it says more than fixed amounts do, such as a formula with a letter that GnuCash asks for each time.
    let template: ScheduledTemplate?
    /// Then this is what it says.
    var worked: ScheduledFormulas?
    /// Put off in desktop GnuCash. Each comes after its day.
    var postponed: [ScheduledDelay] = []
    var templateSplits: [ScheduledSplitRow] { template?.splits ?? [] }
    var recurrence: Recurrence { recurrences[0] }
    var id: Guid { guid }
}

/// What each transaction of a plan will say.
struct ScheduledDelay: Sendable, Hashable {
    let after: String
    /// Which time it is.
    let count: Int
}

/// What a plan enters when its amounts have to be worked out first.
struct ScheduledFormulas: Sendable, Hashable {
    struct Side: Sendable, Hashable {
        let accountGuid: Guid
        let debit, credit: String
        let memo, action: String
    }

    let description: String
    let number: String
    let notes: String
    let sides: [Side]
    var currency: String?
}

struct ScheduledTemplate: Sendable, Hashable {
    let description: String
    let number: String
    let notes: String
    let splits: [ScheduledSplitRow]
    /// What the amounts are in. Nil for the book's own, or for what is there.
    var currency: String?
}

/// A GnuCash `GncBudget` (desktop's "Budgets"): a recurrence plus a count of
/// periods. Per-account-per-period budgeted amounts live on the budget's own
/// KVP frame (`budgetAmount`/`setBudgetAmount`), not here -- matching real
/// GnuCash, where an unset period is simply absent, never a zero. Mirrors
/// the web engine's locked design (`johnarleyburns/saldima#102`). Milestone
/// 1 scope: no per-period notes, no book-level default-budget option, no
/// estimate-from-actuals autofill.
struct BudgetRow: Sendable, Hashable, Identifiable {
    let guid: Guid
    let name: String
    let description: String
    let periodCount: Int
    let recurrence: Recurrence
    var id: Guid { guid }
}

/// One period's `[start, end)` range, from `XMLBookDocument.periodRange`.
struct BudgetPeriodRangeRow: Sendable, Hashable {
    let start: String
    let end: String
}

/// A commodity or currency reference: GnuCash's `cmdty:space`/`cmdty:id`
/// pair (e.g. `CURRENCY`/`USD`, `NASDAQ`/`AAPL`). Shared by `XMLBookDocument`
/// and `BookStore`'s public price API -- mirrors the web engine's
/// `CommodityRef` (`johnarleyburns/saldima#104`).
public struct CommodityRef: Sendable, Hashable, Codable {
    public let space: String
    public let id: String

    public init(space: String, id: String) {
        self.space = space
        self.id = id
    }

    /// The way it is written today.
    public var now: CommodityRef { today }

    /// GnuCash 4 and older wrote ISO4217 for what is now CURRENCY.
    var today: CommodityRef { space == "ISO4217" ? CommodityRef(space: "CURRENCY", id: id) : self }
}

/// A GnuCash `GNCPrice`: one entry in the book's price database (desktop's
/// own Price Editor / exchange-rate database), recording `value` units of
/// `currency` per unit of `commodity` as of `date`. Milestone 1 (mirrors the
/// web engine's locked design, `johnarleyburns/saldima#104`): every price
/// this engine creates carries `source == "user:price-editor"` -- no online
/// quote fetching. The commodity/currency pair is immutable once created,
/// the same convention scheduled transactions and budgets use.
struct PriceRow: Sendable, Hashable, Identifiable {
    let guid: Guid
    let commodity: CommodityRef
    let currency: CommodityRef
    /// Plain `YYYY-MM-DD`, truncated from the on-disk `HH:MM:SS +ZZZZ`
    /// timestamp -- matching `TransactionRow.date`; this engine always
    /// writes midnight UTC, so no intra-day precision is ever lost.
    let date: String
    let source: String
    /// Free text on the wire (desktop writes `last`/`bid`/`ask`/`nav`/etc.); `""` if unset.
    let type: String
    let value: Money

    var id: Guid { guid }
}

/// A Saldima statement: **not a real GnuCash concept**. Desktop GnuCash's
/// own Reconcile dialog takes a statement date and ending balance but
/// never persists them past that one session. Saldima needs them to
/// survive (an import can finish long before a later reconciliation pass
/// runs against the same statement), so this engine persists them itself,
/// as a KVP slot frame on the account the statement belongs to -- mirrors
/// the web engine's own locked design field-for-field
/// (`packages/gnucash/src/xml-document.ts`'s `XmlStatement`,
/// `johnarleyburns/saldima`), including the exact same slot namespace
/// (`saldima/statement/<guid>`) so a book moving between platforms reads
/// the same record either way. Any platform that doesn't understand this
/// slot still round-trips it untouched, matching the "keep what we don't
/// model" invariant every other slot in this file relies on.
struct StatementRow: Sendable, Hashable, Identifiable {
    let guid: Guid
    let accountGuid: Guid
    /// `YYYY-MM-DD`.
    let periodStart: String
    /// `YYYY-MM-DD`; never before `periodStart`.
    let periodEnd: String
    let beginningBalance: Money
    let endingBalance: Money
    /// Free text, e.g. `"local-ai-import"` or `"ofx-import"`.
    let source: String
    /// ISO 8601 timestamp.
    let createdAt: String
    /// ISO 8601 timestamp, or `nil` while reconciliation against this statement is still open.
    let reconciledAt: String?

    var id: Guid { guid }
}

/// Thrown only by the budget engine's own computed reads
/// (`periodRange`/`budgetActual`) -- every budget mutation is otherwise
/// non-throwing, trusting `BookStore` to validate first, the same split of
/// responsibility scheduled transactions already use.
enum BudgetRangeError: Error, Equatable, Sendable {
    case unknownBudget
    case invalidPeriodIndex
    /// A period's end needs one more recurrence instance than exists --
    /// only reachable with a non-repeating ("once") recurrence, which
    /// desktop GnuCash's own budget editor never offers.
    case recurrenceExhausted
}

final class XMLBookDocument {
    struct AccountRow: Sendable, Hashable {
        let guid: Guid
        let name: String
        let type: String
        let parentGuid: Guid?
        let code: String
        let description: String
        let hidden: Bool
        let placeholder: Bool
    }

    struct SplitRow: Sendable, Hashable {
        let accountGuid: Guid
        let value: Money
        let guid: Guid?
        let memo: String
        /// `"n"` not reconciled, `"c"` cleared, `"y"` reconciled, `"v"` voided -- GnuCash's own codes.
        let reconcileState: String
        /// Set only once `reconcileState` is `"y"`; `YYYY-MM-DD HH:MM:SS +ZZZZ`.
        let reconcileDate: String?
        /// Pre-void value, set only while the parent transaction is voided.
        let voidFormerValue: Money?
        /// The amount in the account's own unit.
        let quantity: Money?

        init(
            accountGuid: Guid,
            value: Money,
            guid: Guid? = nil,
            memo: String = "",
            reconcileState: String = "n",
            reconcileDate: String? = nil,
            voidFormerValue: Money? = nil,
            quantity: Money? = nil
        ) {
            self.accountGuid = accountGuid
            self.value = value
            self.guid = guid
            self.memo = memo
            self.reconcileState = reconcileState
            self.reconcileDate = reconcileDate
            self.voidFormerValue = voidFormerValue
            self.quantity = quantity
        }
    }

    struct TransactionRow: Sendable, Hashable {
        let guid: Guid
        let date: String
        let description: String
        let splits: [SplitRow]
        /// GnuCash's "Associate File/Location": a transaction-level
        /// `assoc_uri` slot. Saldima always writes a path relative to the
        /// book's own directory (so it survives the sandbox container
        /// moving between app launches), but reads whatever is there.
        let docLink: String?
        /// True once `voidTransaction` has run; every split's value is zeroed.
        let voided: Bool
        let voidReason: String?
        /// `YYYY-MM-DD HH:MM:SS +ZZZZ`, set only while voided.
        let voidTime: String?
        /// The id of the SimpleFIN transaction this was imported from (a
        /// `saldima/simplefin-id` slot -- see `setTransactionSimplefinId`),
        /// or `nil` for anything else: manually entered, QIF/OFX/CSV
        /// imported, or SimpleFIN-synced before this slot existed. Matches
        /// the web track's own `GncXmlDocument`/`XmlTransaction.simplefinId`
        /// (`packages/gnucash/src/xml-document.ts`) field-for-field, since
        /// both engines read/write the same real `.gnucash` XML and a book
        /// could move between platforms.
        let simplefinId: String?
        /// Only moves a finished year's profit into equity.
        let isClosing: Bool
        /// The invoices and bills that its sides belong to, in GnuCash's words their
        /// "lots", with what each side is. Hardly any transaction has one.
        let lots: [Guid: Money]
        /// A check's, say.
        let number: String
        let notes: String

        func with(splits: [SplitRow]) -> TransactionRow {
            .init(
                guid: guid, date: date, description: description, splits: splits, docLink: docLink, voided: voided, voidReason: voidReason, voidTime: voidTime,
                simplefinId: simplefinId, isClosing: isClosing, lots: lots, number: number, notes: notes)
        }

        init(
            guid: Guid,
            date: String,
            description: String,
            splits: [SplitRow],
            docLink: String? = nil,
            voided: Bool = false,
            voidReason: String? = nil,
            voidTime: String? = nil,
            simplefinId: String? = nil,
            isClosing: Bool = false,
            lots: [Guid: Money] = [:],
            number: String = "",
            notes: String = ""
        ) {
            self.guid = guid
            self.date = date
            self.description = description
            self.splits = splits
            self.docLink = docLink
            self.voided = voided
            self.voidReason = voidReason
            self.voidTime = voidTime
            self.simplefinId = simplefinId
            self.isClosing = isClosing
            self.lots = lots
            (self.number, self.notes) = (number, notes)
        }
    }

    struct CurrencyInfo: Sendable, Hashable {
        let code: String
        let fullName: String
        let fraction: Int64
        let guid: Guid?
    }

    private let root: XNode
    private(set) var accountsTitle: String?
    private(set) var accountsAbout: String?
    private let book: XNode
    private var accountIndex: [Guid: XNode] = [:]
    private var transactionIndex: [Guid: XNode] = [:]
    /// See `writtenText()`.
    var writtenCache: (changes: Int, texts: [Guid: String])?
    private var scheduledTransactionIndex: [Guid: XNode] = [:]
    private var budgetIndex: [Guid: XNode] = [:]
    private var priceIndex: [Guid: XNode] = [:]
    private var billTermIndex: [Guid: XNode] = [:]
    private var taxTableIndex: [Guid: XNode] = [:]

    /// Decoded `transactions()` result, memoized until a mutation that could
    /// change it invalidates the cache by setting this back to `nil`. `nil`
    /// doubles as the dirty flag -- there is no separate bool to keep in
    /// sync, matching how `accountIndex`/`transactionIndex` above are the
    /// only record of whether this document's indexes are current.
    private var cachedTransactions: [TransactionRow]?
    private var cachedTrading: Set<Guid>?

    /// Goes up whenever a transaction may have changed.
    private(set) var changes = 0

    /// Counts every real `transactionRow` decode, independent of how many
    /// times `transactions()`/`balances()` are called. Exposed only for
    /// tests to assert the cache is actually skipping redundant decodes --
    /// a deterministic alternative to timing the call, which would be flaky.
    private(set) var transactionDecodeCountForTesting = 0

    private init(root: XNode, book: XNode) {
        self.root = root
        self.book = book
        reindex()
    }

    // MARK: - Loading

    static func parse(data: Data) throws -> XMLBookDocument {
        guard isUTF8(data) else { throw BookFormatError.malformedXML }
        let root: XNode
        do {
            root = try parseXMLTree(data, folding: true)
        } catch {
            throw BookFormatError.malformedXML
        }
        let title = said("title", in: root), about = said("long-description", in: root) ?? said("short-description", in: root)
        guard let book = findDescendant(root, localName: "book") ?? wrapAccounts(in: root) else {
            throw BookFormatError.malformedXML
        }
        let document = XMLBookDocument(root: root, book: book)
        (document.accountsTitle, document.accountsAbout) = (title, about)
        document.dropSecondRoot()
        document.fillInCurrency()
        document.fillInDays()
        document.mendBudgetSigns()
        return document
    }

    /// What desktop GnuCash writes with "Export Accounts" has its accounts right at the top, and no book around them.
    private static func wrapAccounts(in root: XNode) -> XNode? {
        guard let top = root.children.first(where: { $0.local == "gnc-v2" || $0.local == "gnc-account-example" }), top.children.contains(where: { $0.local == "account" }) else { return nil }
        let book = XNode(name: "gnc:book", attributes: ["version": "2.0.0"])
        book.addChild(leaf("book:id", SystemIDGenerator().guid().rawValue, attributes: ["type": "guid"]))
        for child in top.children where !["title", "short-description", "long-description", "exclude-from-select-all", "start-selected"].contains(child.local) {
            child.detach()
            book.addChild(child)
        }
        // Starting accounts of GnuCash have another name at the top, which no program opens as a book.
        let whole = XNode(name: "gnc-v2", attributes: namespaceAttributes)
        top.detach()
        root.addChild(whole)
        whole.addChild(leaf("gnc:count-data", "1", attributes: ["cd:type": "book"]))
        whole.addChild(book)
        return book
    }

    /// What starting accounts that come with GnuCash say about themselves.
    private static func said(_ name: String, in root: XNode) -> String? {
        guard let top = root.children.first(where: { $0.local == "gnc-account-example" }), let node = top.children.first(where: { $0.local == name }) else { return nil }
        let words = decodeXmlEntities(node.text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? nil : words
    }

    /// A book of its own with the same accounts, shares and currencies, and nothing that ever happened in them.
    func accountsOnly(id: Guid) -> Data {
        let accounts = children(book, localName: "account").map { $0.copy() }
        for account in accounts { firstChild(account, localName: "lots")?.detach() }
        let units = children(book, localName: "commodity").filter { firstChild($0, localName: "space").map(decodedText) != "template" }.map { $0.copy() }
        let new = XNode(name: "gnc:book", attributes: ["version": "2.0.0"])
        new.addChild(leaf("book:id", id.rawValue, attributes: ["type": "guid"]))
        for (kind, count) in [("commodity", units.count { firstChild($0, localName: "space").map(decodedText) != "CURRENCY" }), ("account", accounts.count)] {
            new.addChild(leaf("gnc:count-data", String(count), attributes: ["cd:type": kind]))
        }
        for node in units + accounts { new.addChild(node) }
        let top = XNode(name: "gnc-v2", attributes: Self.namespaceAttributes), root = XNode(name: "#document")
        top.addChild(leaf("gnc:count-data", "1", attributes: ["cd:type": "book"]))
        top.addChild(new)
        root.addChild(top)
        return XMLBookDocument(root: root, book: new).serialize()
    }

    /// Until December 2026 a book that the app made had a second, empty root called
    /// "Template Root". Desktop GnuCash took that one for the top of the book, and
    /// showed no accounts at all.
    private func dropSecondRoot() {
        let roots = children(book, localName: "account").filter {
            firstChild($0, localName: "type").map(decodedText) == "ROOT"
        }
        guard roots.count > 1 else { return }
        let parents = Set(children(book, localName: "account").compactMap { guidValue($0, localName: "parent") })
        for root in roots where firstChild(root, localName: "name").map(decodedText) == "Template Root" {
            guard let guid = guidValue(root, localName: "id"), !parents.contains(guid) else { continue }
            root.detach()
            accountIndex[guid] = nil
        }
    }

    /// Until December 2026 the app did not write in which currency its entries and
    /// accounts are. Desktop GnuCash guesses it for an entry, and complains about
    /// an account. It is written down with the next save.
    private func fillInCurrency() {
        guard let own = currency() else { return }
        for node in children(book, localName: "account") {
            guard let type = firstChild(node, localName: "type"), decodedText(type) != "ROOT",
                  firstChild(node, localName: "commodity") == nil else { continue }
            Self.addCurrency(own, to: node, after: type)
        }
        // One that has a currency was read the quick way and is still folded.
        for node in children(book, localName: "transaction") where node.folded == nil {
            guard firstChild(node, localName: "currency") == nil, let id = firstChild(node, localName: "id") else { continue }
            node.insertChild(Self.currencyNode("trn:currency", own.code), at: (id.indexInParent ?? 0) + 1)
        }
    }

    /// Until then it also wrote midnight in Greenwich as the moment of an entry, which
    /// desktop GnuCash in America shows as the day before. Only the app's own are
    /// touched: they carry a bank id or a receipt.
    private func fillInDays() {
        for node in children(book, localName: "transaction") {
            // Quick for the many that are still folded.
            if let row = node.folded?.row, row.simplefinId == nil, row.docLink?.hasPrefix("receipts/") != true { continue }
            let seen = node.peek
            guard let slots = firstChild(seen, localName: "slots"), findSlot(slots, key: "date-posted") == nil,
                  readStringSlot(seen, key: Self.simplefinIdSlotKey) != nil
                    || readStringSlot(seen, key: "assoc_uri")?.hasPrefix("receipts/") == true,
                  let moment = firstChild(seen, localName: "date-posted")
                    .flatMap({ firstChild($0, localName: "date") }).map(decodedText),
                  moment.count == 25, moment.hasSuffix(" 00:00:00 +0000"),
                  let posted = firstChild(node, localName: "date-posted"), let own = firstChild(node, localName: "slots")
            else { continue }
            let day = String(moment.prefix(10))
            setChildText(posted, localName: "date", tag: "ts:date", value: Self.timestamp(day))
            own.addChild(Self.postedDaySlot(day))
        }
    }

    private static func currencyNode(_ tag: String, _ code: String) -> XNode {
        commodityNode(tag: tag, ref: CommodityRef(space: "CURRENCY", id: code))
    }

    private static func addCurrency(_ currency: CurrencyInfo, to account: XNode, after type: XNode) {
        let place = (type.indexInParent ?? 0) + 1
        account.insertChild(currencyNode("act:commodity", currency.code), at: place)
        account.insertChild(leaf("act:commodity-scu", String(currency.fraction)), at: place + 1)
    }

    /// Builds a fresh document from a format-neutral snapshot (an XML file
    /// another reader produced, or a SQLite-dialect file `SQLiteBook`
    /// converted) -- the import/materialize boundary.
    static func build(
        from snapshot: BookSnapshot,
        ids: any IDGenerator
    ) -> XMLBookDocument {
        let currencyCode = snapshot.currencyCode ?? "USD"
        let fraction = snapshot.fraction ?? 100

        let currency = CurrencyInfo(code: currencyCode, fullName: currencyCode, fraction: fraction, guid: nil)

        let root = XNode(name: "#document")
        let gncRoot = XNode(name: "gnc-v2", attributes: namespaceAttributes)
        root.addChild(gncRoot)

        let countData = leaf("gnc:count-data", "1", attributes: ["cd:type": "book"])
        gncRoot.addChild(countData)

        let book = XNode(name: "gnc:book", attributes: ["version": "2.0.0"])
        gncRoot.addChild(book)

        book.addChild(leaf("book:id", snapshot.bookGuid.rawValue, attributes: ["type": "guid"]))

        let currencyCommodity = XNode(name: "gnc:commodity", attributes: ["version": "2.0.0"])
        currencyCommodity.addChild(leaf("cmdty:space", "CURRENCY"))
        currencyCommodity.addChild(leaf("cmdty:id", currencyCode))
        currencyCommodity.addChild(leaf("cmdty:fraction", String(fraction)))
        book.addChild(currencyCommodity)

        let rootAccount = snapshot.accounts.first { $0.type == "ROOT" }
        let rootGuid = rootAccount?.guid ?? ids.guid()
        book.addChild(accountNode(
            guid: rootGuid,
            name: rootAccount?.name ?? "Root Account",
            type: "ROOT",
            parentGuid: nil,
            code: "",
            description: "",
            hidden: false,
            placeholder: false,
            currency: nil
        ))

        for account in snapshot.accounts where account.guid != rootGuid {
            book.addChild(accountNode(
                guid: account.guid,
                name: account.name,
                type: account.type,
                parentGuid: account.parentGuid,
                code: account.code,
                description: account.description,
                hidden: account.hidden,
                placeholder: account.placeholder,
                currency: currency
            ))
        }

        for transaction in snapshot.transactions {
            let splits = transaction.splits.map { split in
                (guid: ids.guid(), accountGuid: split.accountGuid, value: split.value)
            }
            book.addChild(transactionNode(
                guid: transaction.guid,
                date: transaction.date,
                description: transaction.description,
                splits: splits,
                currency: currency
            ))
        }

        return XMLBookDocument(root: root, book: book)
    }

    /// The whole file, piece by piece.
    func write(to sink: (UnsafeBufferPointer<UInt8>) throws -> Void) rethrows {
        var start = "<?xml version=\"1.0\" encoding=\"utf-8\" ?>\n"
        try start.withUTF8(sink)
        for child in root.children { try child.write(to: sink) }
    }

    func serialize() -> Data {
        var output = Data()
        write { output.append($0) }
        return output
    }

    // MARK: - Reading

    private func reindex() {
        invalidateTransactionsCache()
        accountIndex.removeAll()
        transactionIndex.removeAll()
        for node in children(book, localName: "account") {
            if let guid = guidValue(node, localName: "id") {
                accountIndex[guid] = node
            }
        }
        for node in children(book, localName: "transaction") {
            if let guid = node.folded?.row.guid ?? guidValue(node, localName: "id") {
                transactionIndex[guid] = node
            }
        }
        billTermIndex.removeAll()
        for node in children(book, localName: "GncBillTerm") {
            if let guid = guidValue(node, localName: "guid") {
                billTermIndex[guid] = node
            }
        }
        taxTableIndex.removeAll()
        for node in children(book, localName: "GncTaxTable") {
            if let guid = guidValue(node, localName: "guid") {
                taxTableIndex[guid] = node
            }
        }
        scheduledTransactionIndex.removeAll()
        for node in children(book, localName: "schedxaction") {
            if let guid = guidValue(node, localName: "id") {
                scheduledTransactionIndex[guid] = node
            }
        }
        budgetIndex.removeAll()
        for node in children(book, localName: "budget") {
            if let guid = guidValue(node, localName: "id") {
                budgetIndex[guid] = node
            }
        }
        priceIndex.removeAll()
        if let pricedbNode = firstChild(book, localName: "pricedb") {
            for node in children(pricedbNode, localName: "price") {
                if let guid = guidValue(node, localName: "id") {
                    priceIndex[guid] = node
                }
            }
        }
    }

    var bookGuid: Guid? {
        guard let idNode = firstChild(book, localName: "id") else { return nil }
        return Guid(decodedText(idNode))
    }

    func accounts() -> [AccountRow] {
        children(book, localName: "account").compactMap(accountRow)
    }

    func account(_ guid: Guid) -> AccountRow? {
        accountIndex[guid].flatMap(accountRow)
    }

    private func accountRow(_ node: XNode) -> AccountRow? {
        guard let guid = guidValue(node, localName: "id"),
              let name = firstChild(node, localName: "name").map(decodedText),
              let type = firstChild(node, localName: "type").map(decodedText)
        else {
            return nil
        }
        let parent = guidValue(node, localName: "parent")
        let code = firstChild(node, localName: "code").map(decodedText) ?? ""
        let description = firstChild(node, localName: "description").map(decodedText) ?? ""
        let (hidden, placeholder) = readFlags(node)
        return AccountRow(
            guid: guid,
            name: name,
            type: type,
            parentGuid: parent,
            code: code,
            description: description,
            hidden: hidden,
            placeholder: placeholder
        )
    }

    private func readFlags(_ accountNode: XNode) -> (hidden: Bool, placeholder: Bool) {
        guard let slots = firstChild(accountNode, localName: "slots") else { return (false, false) }
        var hidden = false
        var placeholder = false
        for slot in children(slots, localName: "slot") {
            guard let key = firstChild(slot, localName: "key").map(decodedText) else { continue }
            let value = firstChild(slot, localName: "value").map(decodedText) ?? ""
            if key == "hidden" { hidden = value == "true" }
            if key == "placeholder" { placeholder = value == "true" }
        }
        return (hidden, placeholder)
    }

    /// The CURRENCY-namespace commodity GnuCash would show first, preferring
    /// USD when more than one exists (matches the SQLite-era query order).
    /// The one that most accounts are kept in. A book can list others too.
    func currency() -> CurrencyInfo? {
        func isCurrency(_ commodity: XNode) -> Bool {
            // GnuCash 4 and older wrote ISO4217 for what is now CURRENCY.
            ["CURRENCY", "ISO4217"].contains(firstChild(commodity, localName: "space").map(decodedText))
        }
        func code(_ commodity: XNode) -> String? { firstChild(commodity, localName: "id").map(decodedText) }
        let commodities = children(book, localName: "commodity").filter(isCurrency)
        var used: [String: Int] = [:]
        for account in children(book, localName: "account") {
            guard let commodity = firstChild(account, localName: "commodity"), isCurrency(commodity),
                  let code = code(commodity) else { continue }
            used[code, default: 0] += 1
        }
        let common = used.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        guard let chosen = commodities.first(where: { code($0) == common })
            ?? commodities.first(where: { code($0) == "USD" }) ?? commodities.first,
            let code = code(chosen)
        else { return nil }
        let fullName = firstChild(chosen, localName: "name").map(decodedText) ?? code
        let fraction = firstChild(chosen, localName: "fraction").map(decodedText).flatMap(Int64.init) ?? 100
        return CurrencyInfo(code: code, fullName: fullName, fraction: fraction, guid: nil)
    }

    /// The transactions, newest first; splits within a transaction keep
    /// document order. Decoding every transaction's and split's text fields
    /// from the underlying XML tree is the hot path `balances()` and the
    /// budget/report readers below all share, so the result is memoized in
    /// `cachedTransactions` until a mutation invalidates it -- see
    /// `invalidateTransactionsCache()`.
    func transactions() -> [TransactionRow] {
        if let cachedTransactions { return cachedTransactions }
        let decoded = children(book, localName: "transaction")
            .compactMap(transactionRow).map(withoutTrading)
            .sorted { $0.date > $1.date || ($0.date == $1.date && $0.guid > $1.guid) }
        cachedTransactions = decoded
        return decoded
    }

    func transaction(_ guid: Guid) -> TransactionRow? {
        transactionIndex[guid].flatMap(transactionRow).map(withoutTrading)
    }

    /// Clears the memoized `transactions()` result. Called by every method
    /// that mutates a `gnc:transaction` node's decoded fields (posting,
    /// reconciling, voiding/unvoiding, doc-linking, deleting) -- not just on
    /// save, since `transactions()`/`balances()` can be called again before
    /// the next save.
    private func invalidateTransactionsCache() {
        (cachedTransactions, cachedTrading) = (nil, nil)
        changes += 1
    }

    private func transactionRow(_ node: XNode) -> TransactionRow? {
        if let folded = node.folded { return folded.row }
        transactionDecodeCountForTesting += 1
        guard let guid = guidValue(node, localName: "id"),
              let description = firstChild(node, localName: "description").map(decodedText)
        else {
            return nil
        }
        let date = firstChild(node, localName: "date-posted")
            .flatMap { firstChild($0, localName: "date") }
            .map(decodedText)
            .map { String($0.prefix(10)) } ?? ""
        let splitsContainer = firstChild(node, localName: "splits")
        let splits = children(splitsContainer ?? node, localName: "split").compactMap { splitNode -> SplitRow? in
            guard let account = guidValue(splitNode, localName: "account"),
                  let valueText = firstChild(splitNode, localName: "value").map(decodedText),
                  let value = rational(valueText)
            else {
                return nil
            }
            let splitGuid = guidValue(splitNode, localName: "id")
            let memo = firstChild(splitNode, localName: "memo").map(decodedText) ?? ""
            let reconcileStateText = firstChild(splitNode, localName: "reconciled-state").map(decodedText)
            let reconcileState = (reconcileStateText?.isEmpty ?? true) ? "n" : reconcileStateText!
            let reconcileDate = firstChild(splitNode, localName: "reconcile-date")
                .flatMap { firstChild($0, localName: "date") }
                .map(decodedText)
            return SplitRow(
                accountGuid: account,
                value: value,
                guid: splitGuid,
                memo: memo,
                reconcileState: reconcileState,
                reconcileDate: reconcileDate,
                voidFormerValue: readNumericSlot(splitNode, key: "void-former-value"),
                quantity: firstChild(splitNode, localName: "quantity").map(decodedText).flatMap(rational)
            )
        }
        var lots: [Guid: Money] = [:]
        for side in children(splitsContainer ?? node, localName: "split") {
            // What is owed is in the unit of its account, whatever paid it.
            guard let lot = guidValue(side, localName: "lot"), let value = firstChild(side, localName: "quantity").map(decodedText).flatMap(rational) ?? rational(text(side, "value")) else { continue }
            lots[lot] = (try? Money.add(lots[lot] ?? .zero, value)) ?? value
        }
        let docLink = firstChild(node, localName: "slots")
            .map { children($0, localName: "slot") }
            .flatMap { slots in
                slots.first { firstChild($0, localName: "key").map(decodedText) == "assoc_uri" }
            }
            .flatMap { firstChild($0, localName: "value") }
            .map(decodedText)
        let closing = readStringSlot(node, key: "book_closing")
        return TransactionRow(
            guid: guid,
            date: date,
            description: description,
            splits: splits,
            docLink: docLink,
            voided: readStringSlot(node, key: "void-time") != nil,
            voidReason: readStringSlot(node, key: "void-reason"),
            voidTime: readStringSlot(node, key: "void-time"),
            simplefinId: readStringSlot(node, key: Self.simplefinIdSlotKey),
            isClosing: closing != nil && closing != "0" && closing != "false",
            lots: lots,
            number: text(node, "num"),
            notes: readStringSlot(node, key: "notes") ?? ""
        )
    }

    /// Sums each account's split value (the book currency amount); not
    /// rolled up to parents.
    func balances() -> [Guid: Money] {
        var totals: [Guid: Money] = [:]
        for transaction in transactions() {
            for split in transaction.splits {
                let running = totals[split.accountGuid] ?? .zero
                totals[split.accountGuid] = (try? Money.add(running, split.value)) ?? running
            }
        }
        return totals
    }

    // MARK: - Reading: scheduled transactions

    func scheduledTransactions() -> [ScheduledTransactionRow] {
        children(book, localName: "schedxaction").compactMap(scheduledTransactionRow)
    }

    func scheduledTransaction(_ guid: Guid) -> ScheduledTransactionRow? {
        scheduledTransactionIndex[guid].flatMap(scheduledTransactionRow)
    }

    private func scheduledTransactionRow(_ node: XNode) -> ScheduledTransactionRow? {
        guard let guid = guidValue(node, localName: "id"),
              let name = firstChild(node, localName: "name").map(decodedText),
              let templateAccountGuid = guidValue(node, localName: "templ-acct"),
              let startNode = firstChild(node, localName: "start"),
              let start = gdateValue(startNode),
              let scheduleNode = firstChild(node, localName: "schedule"),
              case let recurrences = children(scheduleNode, localName: "recurrence").compactMap(recurrence), !recurrences.isEmpty,
              recurrences.count == children(scheduleNode, localName: "recurrence").count
        else {
            return nil
        }

        let enabled = firstChild(node, localName: "enabled").map(decodedText) != "n"
        let autoCreate = firstChild(node, localName: "autoCreate").map(decodedText) == "y"
        let autoCreateNotify = firstChild(node, localName: "autoCreateNotify").map(decodedText) == "y"
        let advanceCreateDays = firstChild(node, localName: "advanceCreateDays").map(decodedText).flatMap(Int.init) ?? 0
        let advanceRemindDays = firstChild(node, localName: "advanceRemindDays").map(decodedText).flatMap(Int.init) ?? 0
        let instanceCount = firstChild(node, localName: "instanceCount").map(decodedText).flatMap(Int.init) ?? 0
        let last = firstChild(node, localName: "last").flatMap(gdateValue)

        var end: ScheduledEnd?
        if let numOccur = firstChild(node, localName: "num-occur").map(decodedText).flatMap(Int.init) {
            end = .occurrences(numOccur)
        } else if let endNode = firstChild(node, localName: "end"), let endDate = gdateValue(endNode) {
            end = .date(endDate)
        }

        let template = scheduledTemplate(of: templateAccountGuid)
        return ScheduledTransactionRow(
            guid: guid,
            name: name,
            enabled: enabled,
            autoCreate: autoCreate,
            autoCreateNotify: autoCreateNotify,
            advanceCreateDays: advanceCreateDays,
            advanceRemindDays: advanceRemindDays,
            instanceCount: instanceCount,
            start: start,
            last: last,
            end: end,
            templateAccountGuid: templateAccountGuid,
            recurrences: recurrences,
            remaining: firstChild(node, localName: "rem-occur").map(decodedText).flatMap(Int.init),
            template: template,
            worked: template == nil ? scheduledFormulas(of: templateAccountGuid) : nil,
            postponed: children(node, localName: "deferredInstance").compactMap { one in
                guard let after = firstChild(one, localName: "last").flatMap(gdateValue) else { return nil }
                return .init(after: after, count: firstChild(one, localName: "instanceCount").map(decodedText).flatMap(Int.init) ?? 0)
            }
        )
    }

    private func recurrence(_ node: XNode) -> Recurrence? {
        guard let multiplier = firstChild(node, localName: "mult").map(decodedText).flatMap(Int.init),
              let periodType = firstChild(node, localName: "period_type").map(decodedText).flatMap(PeriodType.init(xmlValue:)),
              let start = firstChild(node, localName: "start").flatMap(gdateValue) else { return nil }
        let weekend = firstChild(node, localName: "weekend_adj").map(decodedText).flatMap { WeekendAdjust(rawValue: $0) }
        return Recurrence(periodType: periodType, multiplier: multiplier, start: start, weekendAdjust: weekend ?? .none)
    }

    private func templateTransactions(of account: Guid) -> [XNode] {
        guard let wrapper = firstChild(book, localName: "template-transactions") else { return [] }
        return children(wrapper, localName: "transaction").filter { one in
            children(firstChild(one, localName: "splits") ?? one, localName: "split").contains { guidValue($0, localName: "account") == account }
        }
    }

    /// Finds the one template transaction whose splits post to this account of a plan and recovers each split's real
    /// posting account and signed amount from its `sched-xaction` KVP frame. A formula counts only when it is a number:
    /// GnuCash writes what it comes to beside it, and leaves zero there when it cannot know.
    private func scheduledTemplate(of account: Guid) -> ScheduledTemplate? {
        let found = templateTransactions(of: account)
        guard found.count == 1, let one = found.first else { return nil }
        let code = firstChild(one, localName: "currency").flatMap { firstChild($0, localName: "id") }.map(decodedText)
        let nodes = children(firstChild(one, localName: "splits") ?? one, localName: "split")
        let splits = nodes.compactMap { splitNode -> ScheduledSplitRow? in
            guard let splitSlots = firstChild(splitNode, localName: "slots"),
                  let schedSlot = children(splitSlots, localName: "slot").first(where: {
                      firstChild($0, localName: "key").map(decodedText) == "sched-xaction"
                  }),
                  let frame = firstChild(schedSlot, localName: "value"),
                  let accountGuid = frameGuidValue(frame, key: "account")
            else {
                return nil
            }
            func amount(_ side: String) -> Money? {
                let formula = (frameStringValue(frame, key: side + "-formula") ?? "").trimmingCharacters(in: .whitespaces)
                if formula.isEmpty { return .zero }
                // With a letter the number beside it is only what it would be without.
                guard !formula.contains(where: { $0.isLetter || $0 == "_" }) else { return nil }
                if let number = frameRationalValue(frame, key: side + "-numeric"), number.num != 0 { return number }
                return try? Money.parseExact(formula)
            }
            // Less than a cent has to be rounded first, as a formula is.
            guard let debit = amount("debit"), let credit = amount("credit"), let value = try? Money.subtract(debit, credit).normalized(),
                  ((currency()?.fraction ?? 100) % value.denom) == 0 else { return nil }
            return ScheduledSplitRow(
                accountGuid: accountGuid, value: value, memo: firstChild(splitNode, localName: "memo").map(decodedText) ?? "",
                action: firstChild(splitNode, localName: "action").map(decodedText) ?? "")
        }
        guard splits.count == nodes.count, let sum = try? splits.reduce(Money.zero, { try Money.add($0, $1.value) }), sum.num == 0 else { return nil }
        return ScheduledTemplate(
            description: firstChild(one, localName: "description").map(decodedText) ?? "", number: firstChild(one, localName: "num").map(decodedText) ?? "",
            notes: readStringSlot(one, key: "notes") ?? "", splits: splits, currency: code)
    }

    private func scheduledFormulas(of account: Guid) -> ScheduledFormulas? {
        let found = templateTransactions(of: account)
        guard found.count == 1, let one = found.first else { return nil }
        let code = firstChild(one, localName: "currency").flatMap { firstChild($0, localName: "id") }.map(decodedText)
        let nodes = children(firstChild(one, localName: "splits") ?? one, localName: "split")
        let sides = nodes.compactMap { node -> ScheduledFormulas.Side? in
            guard let slot = firstChild(node, localName: "slots").flatMap({ children($0, localName: "slot").first { firstChild($0, localName: "key").map(decodedText) == "sched-xaction" } }),
                  let frame = firstChild(slot, localName: "value"), let account = frameGuidValue(frame, key: "account") else { return nil }
            return .init(
                accountGuid: account, debit: frameStringValue(frame, key: "debit-formula") ?? "", credit: frameStringValue(frame, key: "credit-formula") ?? "",
                memo: firstChild(node, localName: "memo").map(decodedText) ?? "", action: firstChild(node, localName: "action").map(decodedText) ?? "")
        }
        guard !sides.isEmpty, sides.count == nodes.count else { return nil }
        return .init(
            description: firstChild(one, localName: "description").map(decodedText) ?? "", number: firstChild(one, localName: "num").map(decodedText) ?? "",
            notes: readStringSlot(one, key: "notes") ?? "", sides: sides, currency: code)
    }

    /// One that was put off is entered or skipped now.
    func dropPostponed(_ delay: ScheduledDelay, of guid: Guid) {
        guard let node = scheduledTransactionIndex[guid] else { return }
        children(node, localName: "deferredInstance").first { one in
            firstChild(one, localName: "last").flatMap(gdateValue) == delay.after && firstChild(one, localName: "instanceCount").map(decodedText).flatMap(Int.init) ?? 0 == delay.count
        }?.detach()
    }

    private func frameSlotValue(_ frame: XNode, key: String) -> XNode? {
        children(frame, localName: "slot")
            .first { firstChild($0, localName: "key").map(decodedText) == key }
            .flatMap { firstChild($0, localName: "value") }
    }

    private func frameStringValue(_ frame: XNode, key: String) -> String? {
        frameSlotValue(frame, key: key).map(decodedText)
    }

    private func frameGuidValue(_ frame: XNode, key: String) -> Guid? {
        frameSlotValue(frame, key: key).map(decodedText).flatMap(Guid.init)
    }

    private func frameRationalValue(_ frame: XNode, key: String) -> Money? {
        frameSlotValue(frame, key: key).map(decodedText).flatMap(rational)
    }

    private func gdateValue(_ wrapperNode: XNode) -> String? {
        firstChild(wrapperNode, localName: "gdate").map(decodedText)
    }

    // MARK: - Mutating: scheduled transactions

    /// Creates the lazily-shared `Template Root` (and its
    /// `gnc:template-transactions` wrapper) the first time any schedule is
    /// created in this book, or returns the existing one. Found by
    /// scanning *inside the wrapper* for a `ROOT` account, never by a
    /// fixed GUID -- the same way a reparsed file finds it again, and the
    /// same way the web's own `xml-document.ts` discovers it.
    private func ensureTemplateRoot(ids: any IDGenerator) -> Guid {
        let wrapper = firstChild(book, localName: "template-transactions") ?? {
            let created = XNode(name: "gnc:template-transactions")
            book.addChild(created)
            return created
        }()
        if let existing = children(wrapper, localName: "account").first(where: {
            firstChild($0, localName: "type").map(decodedText) == "ROOT"
        }), let existingGuid = guidValue(existing, localName: "id") {
            return existingGuid
        }
        let rootGuid = ids.guid()
        wrapper.addChild(Self.templateAccountNode(guid: rootGuid, name: "Template Root", type: "ROOT", parentGuid: nil))
        return rootGuid
    }

    /// Creates a `gnc:schedxaction` plus its backing per-schedule template
    /// account and template transaction, mirroring the web's locked XML
    /// shape byte-for-byte (`johnarleyburns/saldima#98`). Validation
    /// (split count, zero-sum, known accounts) is `BookStore`'s job, the
    /// same split of responsibility `post`/`postTransaction` already use.
    @discardableResult
    func createScheduledTransaction(
        guid: Guid,
        name: String,
        enabled: Bool,
        autoCreate: Bool,
        autoCreateNotify: Bool,
        advanceCreateDays: Int,
        advanceRemindDays: Int,
        start: String,
        end: ScheduledEnd?,
        recurrences: [Recurrence],
        template: ScheduledTemplate,
        currencyCode: String,
        currencyFraction: Int64,
        ids: any IDGenerator
    ) -> ScheduledTransactionRow {
        let templateRootGuid = ensureTemplateRoot(ids: ids)
        let wrapper = firstChild(book, localName: "template-transactions")!

        let templateAccountGuid = ids.guid()
        wrapper.addChild(Self.templateAccountNode(
            guid: templateAccountGuid,
            // GnuCash finds the account of a plan by this name. With any other it says that there is none, and never enters anything.
            name: guid.rawValue,
            type: "BANK",
            parentGuid: templateRootGuid
        ))

        let transaction = Self.templateTransactionNode(
            guid: ids.guid(),
            currencyCode: currencyCode,
            start: start,
            name: template.description,
            splitNodes: templateSplitNodes(template.splits, templateAccountGuid, currencyFraction, ids: ids)
        )
        setWords(of: transaction, template)
        wrapper.addChild(transaction)

        book.addChild(Self.schedxactionNode(
            guid: guid,
            name: name,
            enabled: enabled,
            autoCreate: autoCreate,
            autoCreateNotify: autoCreateNotify,
            advanceCreateDays: advanceCreateDays,
            advanceRemindDays: advanceRemindDays,
            start: start,
            end: end,
            templateAccountGuid: templateAccountGuid,
            recurrences: recurrences
        ))

        reindex()
        if template.splits.contains(where: { $0.formula != nil }) { countFromOne(guid) }
        return scheduledTransaction(guid)!
    }

    /// "i" in a formula is 1 the first time.
    private func countFromOne(_ guid: Guid) {
        guard let node = scheduledTransactionIndex[guid], firstChild(node, localName: "instanceCount").map(decodedText) ?? "0" == "0" else { return }
        setChildText(node, localName: "instanceCount", tag: "sx:instanceCount", value: "1")
    }

    private func templateSplitNodes(_ splits: [ScheduledSplitRow], _ account: Guid, _ fraction: Int64, ids: any IDGenerator) -> [XNode] {
        splits.map { split in
            let node = Self.templateSplitNode(guid: ids.guid(), templateAccountGuid: account, realAccountGuid: split.accountGuid, value: split.value, formula: split.formula, fraction: fraction)
            setText(split.action, in: node, localName: "action", tag: "split:action", after: "id")
            setText(split.memo, in: node, localName: "memo", tag: "split:memo", after: "id")
            return node
        }
    }

    private func setWords(of node: XNode, _ template: ScheduledTemplate) {
        setChildText(node, localName: "description", tag: "trn:description", value: template.description)
        setText(template.number, in: node, localName: "num", tag: "trn:num", after: "currency")
        guard !template.notes.isEmpty || firstChild(node, localName: "slots") != nil else { return }
        let slots = firstChild(node, localName: "slots") ?? {
            let made = XNode(name: "trn:slots")
            // Before the splits, where GnuCash has it.
            node.insertChild(made, at: firstChild(node, localName: "splits")?.indexInParent ?? node.children.count)
            return made
        }()
        setStringSlot(slots, key: "notes", value: template.notes.isEmpty ? nil : template.notes)
        if children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    /// Everything about a plan. What it has entered so far stays, and nil for `template` keeps what is there.
    func changeScheduledTransaction(
        _ guid: Guid, start: String, end: ScheduledEnd?, recurrences: [Recurrence], template: ScheduledTemplate?, fraction: Int64, ids: any IDGenerator
    ) {
        guard let node = scheduledTransactionIndex[guid], let old = scheduledTransactionRow(node) else { return }
        if start != old.start, let there = firstChild(node, localName: "start") { firstChild(there, localName: "gdate")?.text = escapeXml(start) }
        // A number is how often it still happens from now on.
        let isSameEnd = if case .occurrences(let count) = end { count == old.remaining } else { end == old.end }
        if !isSameEnd {
            for name in ["num-occur", "rem-occur", "end"] { firstChild(node, localName: name)?.detach() }
            let place = (firstChild(node, localName: "last") ?? firstChild(node, localName: "start"))?.indexInParent ?? 0
            for (offset, one) in Self.endNodes(end).enumerated() { node.insertChild(one, at: place + 1 + offset) }
        }
        if recurrences != old.recurrences, let schedule = firstChild(node, localName: "schedule"), let place = schedule.indexInParent {
            schedule.detach()
            node.insertChild(Self.scheduleNode(recurrences), at: place)
        }
        guard let template, template != old.template, let transaction = templateTransactions(of: old.templateAccountGuid).first else { return }
        setWords(of: transaction, template)
        // Without any, only the words are new.
        guard !template.splits.isEmpty else { return }
        if let code = template.currency { Self.set(code, on: transaction) }
        if template.splits.contains(where: { $0.formula != nil }) { countFromOne(guid) }
        if template.splits != old.template?.splits, let container = firstChild(transaction, localName: "splits") {
            for one in children(container, localName: "split") { one.detach() }
            for one in templateSplitNodes(template.splits, old.templateAccountGuid, fraction, ids: ids) { container.addChild(one) }
        }
    }

    /// Writes down one transaction of a plan, as GnuCash does, with the plan that it came from.
    func enterScheduledTransaction(
        _ row: ScheduledTransactionRow, _ template: ScheduledTemplate, on date: String, postponed: ScheduledDelay? = nil, ids: any IDGenerator
    ) -> Guid {
        let guid = ids.guid(), placed = template.splits.map { (id: ids.guid(), split: $0) }
        _ = postTransaction(
            guid: guid, date: date, description: template.description, splits: placed.map { (accountGuid: $0.split.accountGuid, value: $0.split.value, splitGuid: $0.id) },
            currency: template.currency == currency()?.code ? nil : template.currency,
            quantities: Dictionary(uniqueKeysWithValues: placed.compactMap { one in one.split.quantity.map { (one.id, $0) } }))
        setDetails(guid, number: template.number, notes: template.notes, memos: Dictionary(uniqueKeysWithValues: placed.map { ($0.id, $0.split.memo) }))
        if let node = transactionIndex[guid] {
            let slots = firstChild(node, localName: "slots") ?? {
                let made = XNode(name: "trn:slots")
                node.addChild(made)
                return made
            }()
            slots.addChild(Self.kvpSlot("from-sched-xaction", leaf("slot:value", row.guid.rawValue, attributes: ["type": "guid"])))
            for (split, one) in zip(children(firstChild(node, localName: "splits") ?? node, localName: "split"), placed) where !one.split.action.isEmpty {
                setText(one.split.action, in: split, localName: "action", tag: "split:action", after: one.split.memo.isEmpty ? "id" : "memo")
            }
        }
        if let postponed { dropPostponed(postponed, of: row.guid) } else { advanceScheduledTransaction(row.guid, to: date) }
        return guid
    }

    /// Patches the same restricted field set the web's own
    /// `UpdateScheduledTransactionInput` allows -- `start`/`end`/
    /// `recurrence`/template splits are immutable after creation (delete
    /// and recreate instead), matching web exactly.
    func updateScheduledTransaction(
        _ guid: Guid,
        name: String,
        enabled: Bool,
        autoCreate: Bool,
        autoCreateNotify: Bool,
        advanceCreateDays: Int,
        advanceRemindDays: Int
    ) {
        guard let node = scheduledTransactionIndex[guid] else { return }
        setChildText(node, localName: "name", tag: "sx:name", value: name)
        setChildText(node, localName: "enabled", tag: "sx:enabled", value: enabled ? "y" : "n")
        setChildText(node, localName: "autoCreate", tag: "sx:autoCreate", value: autoCreate ? "y" : "n")
        setChildText(node, localName: "autoCreateNotify", tag: "sx:autoCreateNotify", value: autoCreateNotify ? "y" : "n")
        setChildText(node, localName: "advanceCreateDays", tag: "sx:advanceCreateDays", value: String(advanceCreateDays))
        setChildText(node, localName: "advanceRemindDays", tag: "sx:advanceRemindDays", value: String(advanceRemindDays))
    }

    /// Removes the schedule's own template transaction and per-schedule
    /// template account, but leaves the shared `Template Root` (and any
    /// other schedule's template) alone.
    func deleteScheduledTransaction(_ guid: Guid) {
        guard let node = scheduledTransactionIndex[guid] else { return }
        if let templateAccountGuid = guidValue(node, localName: "templ-acct"),
           let wrapper = firstChild(book, localName: "template-transactions")
        {
            if let templateTx = children(wrapper, localName: "transaction").first(where: { tx in
                let splitsContainer = firstChild(tx, localName: "splits") ?? tx
                return children(splitsContainer, localName: "split")
                    .contains { guidValue($0, localName: "account") == templateAccountGuid }
            }) {
                templateTx.detach()
            }
            if let templateAccount = children(wrapper, localName: "account").first(where: {
                guidValue($0, localName: "id") == templateAccountGuid
            }) {
                templateAccount.detach()
            }
        }
        node.detach()
        scheduledTransactionIndex.removeValue(forKey: guid)
    }

    /// Records that an instance due on `date` was posted or skipped:
    /// `sx:last` is inserted once, right after `sx:start`, then only ever
    /// overwritten in place -- never duplicated -- and `sx:instanceCount`
    /// increments. What is left of a limited number, `sx:rem-occur`, goes down, or GnuCash would go on.
    func advanceScheduledTransaction(_ guid: Guid, to date: String) {
        guard let node = scheduledTransactionIndex[guid] else { return }
        if let lastNode = firstChild(node, localName: "last") {
            firstChild(lastNode, localName: "gdate")?.text = escapeXml(date)
        } else if let startNode = firstChild(node, localName: "start"), let startIndex = startNode.indexInParent {
            node.insertChild(Self.gdateNode(tag: "sx:last", date: date), at: startIndex + 1)
        } else {
            node.addChild(Self.gdateNode(tag: "sx:last", date: date))
        }
        let currentCount = firstChild(node, localName: "instanceCount").map(decodedText).flatMap(Int.init) ?? 0
        setChildText(node, localName: "instanceCount", tag: "sx:instanceCount", value: String(currentCount + 1))
        if let left = firstChild(node, localName: "rem-occur").map(decodedText).flatMap(Int.init), left > 0 {
            setChildText(node, localName: "rem-occur", tag: "sx:rem-occur", value: String(left - 1))
        }
    }

    // MARK: - Reading: budgets

    func budgets() -> [BudgetRow] {
        children(book, localName: "budget").compactMap(budgetRow)
    }

    func budget(_ guid: Guid) -> BudgetRow? {
        budgetIndex[guid].flatMap(budgetRow)
    }

    private func budgetRow(_ node: XNode) -> BudgetRow? {
        guard let guid = guidValue(node, localName: "id"),
              let name = firstChild(node, localName: "name").map(decodedText),
              let periodCount = firstChild(node, localName: "num-periods").map(decodedText).flatMap(Int.init),
              // Unlike sx:schedule's inner gnc:recurrence, bgt:recurrence carries
              // the recurrence:* children directly -- no further unwrapping.
              let recurrenceNode = firstChild(node, localName: "recurrence"),
              let multiplier = firstChild(recurrenceNode, localName: "mult").map(decodedText).flatMap(Int.init),
              let periodTypeText = firstChild(recurrenceNode, localName: "period_type").map(decodedText),
              let periodType = PeriodType(xmlValue: periodTypeText),
              let recurrenceStartNode = firstChild(recurrenceNode, localName: "start"),
              let recurrenceStart = gdateValue(recurrenceStartNode)
        else {
            return nil
        }
        let description = firstChild(node, localName: "description").map(decodedText) ?? ""
        let weekendAdjustText = firstChild(recurrenceNode, localName: "weekend_adj").map(decodedText)
        let weekendAdjust = weekendAdjustText.flatMap { WeekendAdjust(rawValue: $0) } ?? .none
        return BudgetRow(
            guid: guid,
            name: name,
            description: description,
            periodCount: periodCount,
            recurrence: Recurrence(
                periodType: periodType,
                multiplier: multiplier,
                start: recurrenceStart,
                weekendAdjust: weekendAdjust
            )
        )
    }

    /// Period *N*'s `[start, end)` range: `instance(N)` to `instance(N+1)`,
    /// where `instance(0)` is the recurrence's own start and `instance(k)`
    /// is `nextInstance` applied `k` times -- matching desktop GnuCash's
    /// `recurrenceGetPeriodTime`, and the web engine's own `periodRange`.
    func periodRange(_ budget: BudgetRow, periodIndex: Int) throws -> BudgetPeriodRangeRow {
        guard periodIndex >= 0 else { throw BudgetRangeError.invalidPeriodIndex }
        return BudgetPeriodRangeRow(
            start: try nthRecurrenceInstance(budget.recurrence, index: periodIndex),
            end: try nthRecurrenceInstance(budget.recurrence, index: periodIndex + 1)
        )
    }

    private func nthRecurrenceInstance(_ recurrence: Recurrence, index: Int) throws -> String {
        var date = recurrence.start
        for _ in 0..<index {
            guard let next = try nextInstance(recurrence, after: date) else {
                throw BudgetRangeError.recurrenceExhausted
            }
            date = next
        }
        return date
    }

    /// The budget's own per-account KVP frame (`bgt:slots` -> one `slot`
    /// keyed by the account's guid, `type="frame"`, holding one nested
    /// `slot` per set period keyed by its number).
    /// `nil` if the account has never had an amount set.
    private func findBudgetAccountFrame(_ budgetNode: XNode, accountGuid: Guid) -> XNode? {
        guard let slots = firstChild(budgetNode, localName: "slots"),
              let accountSlot = findSlot(slots, key: accountGuid.rawValue)
        else {
            return nil
        }
        return firstChild(accountSlot, localName: "value")
    }

    /// Creates `bgt:slots` the first time any amount is set on this budget
    /// -- it never exists right after `createBudget`, matching the web
    /// engine's optional `bgt:slots` (present only once something sets it).
    private func findOrCreateSlots(_ owner: XNode, tag: String) -> XNode {
        if let existing = firstChild(owner, localName: "slots") { return existing }
        let created = XNode(name: "\(tag):slots")
        owner.addChild(created)
        return created
    }

    private func findOrCreateBudgetAccountFrame(_ budgetNode: XNode, accountGuid: Guid) -> XNode {
        let slots = findOrCreateSlots(budgetNode, tag: "bgt")
        if let frame = findBudgetAccountFrame(budgetNode, accountGuid: accountGuid) { return frame }
        let frame = XNode(name: "slot:value", attributes: ["type": "frame"])
        slots.addChild(Self.kvpSlot(accountGuid.rawValue, frame))
        return frame
    }

    /// Removes the whole per-account frame once its last period is cleared.
    private func removeBudgetAccountFrameIfEmpty(_ budgetNode: XNode, accountGuid: Guid) {
        guard let slots = firstChild(budgetNode, localName: "slots"),
              let accountSlot = findSlot(slots, key: accountGuid.rawValue),
              let frame = firstChild(accountSlot, localName: "value"),
              frame.children.isEmpty
        else {
            return
        }
        accountSlot.detach()
    }

    /// `nil` if this account's period has never been set -- never a zero placeholder.
    func budgetAmount(_ budgetGuid: Guid, accountGuid: Guid, periodIndex: Int) -> Money? {
        guard let budgetNode = budgetIndex[budgetGuid],
              let frame = findBudgetAccountFrame(budgetNode, accountGuid: accountGuid)
        else {
            return nil
        }
        let periodKey = String(periodIndex)
        guard
            let slot = children(frame, localName: "slot")
                .first(where: { firstChild($0, localName: "key").map(decodedText) == periodKey }),
            let valueNode = firstChild(slot, localName: "value")
        else {
            return nil
        }
        return rational(decodedText(valueNode))
    }

    /// All of a budget at once, by account and period.
    func budgetCells(_ budget: Guid) -> (amounts: [Guid: [Int: Money]], notes: [Guid: [Int: String]]) {
        guard let node = budgetIndex[budget], let slots = firstChild(node, localName: "slots") else { return ([:], [:]) }
        func read<Value>(_ owner: XNode, _ value: (String) -> Value?) -> [Guid: [Int: Value]] {
            var found: [Guid: [Int: Value]] = [:]
            for slot in children(owner, localName: "slot") {
                guard let account = firstChild(slot, localName: "key").map(decodedText).flatMap(Guid.init), let frame = firstChild(slot, localName: "value") else { continue }
                for cell in children(frame, localName: "slot") {
                    guard let period = firstChild(cell, localName: "key").map(decodedText).flatMap(Int.init), let text = firstChild(cell, localName: "value").map(decodedText),
                          let one = value(text) else { continue }
                    found[account, default: [:]][period] = one
                }
            }
            return found
        }
        return (read(slots, rational), findSlot(slots, key: "notes").flatMap { firstChild($0, localName: "value") }.map { read($0) { $0 } } ?? [:])
    }

    /// "Include subaccounts" in GnuCash's Reconcile.
    func reconcilesInside(_ account: Guid) -> Bool? {
        guard let node = accountIndex[account], let slots = firstChild(node, localName: "slots"),
              let info = findSlot(slots, key: "reconcile-info").flatMap({ firstChild($0, localName: "value") }),
              let value = findSlot(info, key: "include-children").flatMap({ firstChild($0, localName: "value") }) else { return nil }
        return decodedText(value) != "0"
    }

    func setReconcilesInside(_ account: Guid, _ inside: Bool) {
        guard let node = accountIndex[account], reconcilesInside(account) != inside else { return }
        let slots = findOrCreateSlots(node, tag: "act")
        let info = findSlot(slots, key: "reconcile-info").flatMap { firstChild($0, localName: "value") } ?? {
            let made = XNode(name: "slot:value", attributes: ["type": "frame"])
            slots.addChild(Self.kvpSlot("reconcile-info", made))
            return made
        }()
        findSlot(info, key: "include-children")?.detach()
        info.addChild(Self.kvpSlot("include-children", leaf("slot:value", inside ? "1" : "0", attributes: ["type": "integer"])))
    }

    /// In "notes", then the account, then the period. Nothing empty stays.
    func setBudgetNote(_ budget: Guid, accountGuid: Guid, periodIndex: Int, note: String) {
        guard let node = budgetIndex[budget] else { return }
        func frame(_ owner: XNode, _ key: String) -> XNode? {
            if let there = findSlot(owner, key: key) { return firstChild(there, localName: "value") }
            guard !note.isEmpty else { return nil }
            let made = XNode(name: "slot:value", attributes: ["type": "frame"])
            owner.addChild(Self.kvpSlot(key, made))
            return made
        }
        guard !note.isEmpty || firstChild(node, localName: "slots") != nil else { return }
        let slots = findOrCreateSlots(node, tag: "bgt")
        guard let notes = frame(slots, "notes"), let own = frame(notes, accountGuid.rawValue) else { return }
        setStringSlot(own, key: String(periodIndex), value: note.isEmpty ? nil : note)
        if children(own, localName: "slot").isEmpty { findSlot(notes, key: accountGuid.rawValue)?.detach() }
        if children(notes, localName: "slot").isEmpty { findSlot(slots, key: "notes")?.detach() }
    }

    /// GnuCash's word for amounts that have the signs of their accounts. Without it, it turns some of them around.
    private static let naturalSigns = "Use natural signs in budget amounts"

    /// GnuCash before 3.8 wrote amounts as they were drawn on its screen, which depended on a setting. Newer ones look at the
    /// signs once and turn them around, and so does this: with more accounts of expenses below zero than above it, income and
    /// expenses. Otherwise, unless income is mostly below zero already, all accounts whose amounts read turned around. The rule was
    /// found by giving GnuCash 5.5 budgets made at random (scripts/budget-signs.py), and none of its code was read.
    func mendBudgetSigns() {
        guard !budgetIndex.isEmpty, firstChild(book, localName: "slots").flatMap({ findSlot($0, key: "features") }).flatMap({ firstChild($0, localName: "value") })
            .flatMap({ findSlot($0, key: Self.naturalSigns) }) == nil else { return }
        let parts = Dictionary(accounts().compactMap { one in ReportPart(accountType: one.type).map { (one.guid, $0) } }, uniquingKeysWith: { first, _ in first })
        for (budget, node) in budgetIndex {
            guard let slots = firstChild(node, localName: "slots") else { continue }
            let amounts = budgetCells(budget).amounts
            func signs(_ part: ReportPart) -> Int {
                amounts.filter { parts[$0.key] == part }.values.map { cells in
                    ((try? cells.values.reduce(.zero, Money.add)) ?? .zero).num.signum()
                }.reduce(0) { $0 + Int($1) }
            }
            let turned: Set<ReportPart> = signs(.expenses) < 0 ? [.income, .expenses] : signs(.income) < 0 ? [] : [.income, .liabilities, .equity]
            for (account, cells) in amounts where parts[account].map(turned.contains) == true {
                guard let frame = findSlot(slots, key: account.rawValue).flatMap({ firstChild($0, localName: "value") }) else { continue }
                for (period, amount) in cells {
                    let value = findSlot(frame, key: String(period)).flatMap { firstChild($0, localName: "value") }
                    value?.text = "\(-amount.num)/\(amount.denom)"
                }
            }
        }
        markBudgetSigns()
    }

    func changeBudgetDays(_ guid: Guid, _ recurrence: Recurrence) {
        guard let node = budgetIndex[guid], let old = firstChild(node, localName: "recurrence"), let place = old.indexInParent else { return }
        old.detach()
        node.insertChild(Self.buildBudgetRecurrenceNode(recurrence), at: place)
    }

    private func markBudgetSigns() {
        let slots = bookSlots(), key = Self.naturalSigns
        let features = findSlot(slots, key: "features").flatMap { firstChild($0, localName: "value") } ?? {
            let made = XNode(name: "slot:value", attributes: ["type": "frame"])
            slots.addChild(Self.kvpSlot("features", made))
            return made
        }()
        guard findSlot(features, key: key) == nil else { return }
        features.addChild(Self.kvpSlot(key, leaf(
            "slot:value", "Store budget amounts unreversed (i.e. natural) signs (requires at least Gnucash 3.8)", attributes: ["type": "string"])))
    }

    /// Sum of this account's split values whose transaction date falls in
    /// the period's `[start, end)` range. Desktop GnuCash computes
    /// "actual" the same way every time, live -- it's never stored.
    func budgetActual(_ budgetGuid: Guid, accountGuid: Guid, periodIndex: Int) throws -> Money {
        guard let budget = budget(budgetGuid) else { throw BudgetRangeError.unknownBudget }
        let range = try periodRange(budget, periodIndex: periodIndex)
        var total = Money.zero
        for transaction in transactions() {
            guard transaction.date >= range.start, transaction.date < range.end else { continue }
            for split in transaction.splits where split.accountGuid == accountGuid {
                total = (try? Money.add(total, split.value)) ?? total
            }
        }
        return total
    }

    // MARK: - Mutating: budgets

    /// `<gnc:budget version="2.0.0">` in the web's exact child order: id,
    /// name, description, num-periods, recurrence, [slots -- optional,
    /// created lazily by the first `setBudgetAmount`].
    @discardableResult
    func createBudget(
        guid: Guid,
        name: String,
        description: String,
        periodCount: Int,
        recurrence: Recurrence
    ) -> BudgetRow {
        let node = XNode(name: "gnc:budget", attributes: ["version": "2.0.0"])
        node.addChild(leaf("bgt:id", guid.rawValue, attributes: ["type": "guid"]))
        node.addChild(leaf("bgt:name", name))
        node.addChild(leaf("bgt:description", description))
        node.addChild(leaf("bgt:num-periods", String(periodCount)))
        node.addChild(Self.buildBudgetRecurrenceNode(recurrence))
        if budgets().isEmpty { markBudgetSigns() }
        book.addChild(node)
        budgetIndex[guid] = node
        return budgetRow(node)!
    }

    /// Patches name, description and periodCount only -- the recurrence is
    /// immutable after creation, matching the web engine's own
    /// `UpdateBudgetInput` and the same convention scheduled transactions use.
    func updateBudget(_ guid: Guid, name: String, description: String, periodCount: Int) {
        guard let node = budgetIndex[guid] else { return }
        setChildText(node, localName: "name", tag: "bgt:name", value: name)
        setChildText(node, localName: "description", tag: "bgt:description", value: description)
        setChildText(node, localName: "num-periods", tag: "bgt:num-periods", value: String(periodCount))
    }

    func deleteBudget(_ guid: Guid) {
        guard let node = budgetIndex[guid] else { return }
        node.detach()
        budgetIndex.removeValue(forKey: guid)
    }

    /// Sets (or, with `amount: nil`, removes) one account's budgeted amount
    /// for one period. Matching real GnuCash: an unset period is simply
    /// absent from the KVP tree, never a zero placeholder.
    func setBudgetAmount(_ budgetGuid: Guid, accountGuid: Guid, periodIndex: Int, amount: Money?) {
        guard let budgetNode = budgetIndex[budgetGuid] else { return }
        let periodKey = String(periodIndex)

        guard let amount else {
            guard let frame = findBudgetAccountFrame(budgetNode, accountGuid: accountGuid) else { return }
            if let existing = children(frame, localName: "slot")
                .first(where: { firstChild($0, localName: "key").map(decodedText) == periodKey })
            {
                existing.detach()
            }
            removeBudgetAccountFrameIfEmpty(budgetNode, accountGuid: accountGuid)
            return
        }

        let frame = findOrCreateBudgetAccountFrame(budgetNode, accountGuid: accountGuid)
        let valueText = "\(amount.num)/\(amount.denom)"
        if let existing = children(frame, localName: "slot")
            .first(where: { firstChild($0, localName: "key").map(decodedText) == periodKey })
        {
            firstChild(existing, localName: "value")?.text = escapeXml(valueText)
        } else {
            let slot = XNode(name: "slot")
            slot.addChild(leaf("slot:key", periodKey))
            slot.addChild(leaf("slot:value", valueText, attributes: ["type": "numeric"]))
            frame.addChild(slot)
        }
    }

    /// `<bgt:recurrence version="1.0.0">` carries the `recurrence:*`
    /// children directly -- unlike `sx:schedule`'s inner `gnc:recurrence`,
    /// budgets have no separate wrapper element at all, confirmed against
    /// desktop GnuCash's own `gnc-budget-xml-v2.cpp`.
    private static func buildBudgetRecurrenceNode(_ recurrence: Recurrence) -> XNode {
        let node = XNode(name: "bgt:recurrence", attributes: ["version": "1.0.0"])
        node.addChild(leaf("recurrence:mult", String(recurrence.multiplier)))
        node.addChild(leaf("recurrence:period_type", recurrence.periodType.xmlValue))
        node.addChild(gdateNode(tag: "recurrence:start", date: recurrence.start))
        if recurrence.weekendAdjust != .none {
            node.addChild(leaf("recurrence:weekend_adj", recurrence.weekendAdjust.rawValue))
        }
        return node
    }

    // MARK: - Reading: prices

    private func findPricedbNode() -> XNode? {
        firstChild(book, localName: "pricedb")
    }

    func prices() -> [PriceRow] {
        guard let pricedbNode = findPricedbNode() else { return [] }
        return children(pricedbNode, localName: "price").compactMap(priceRow)
    }

    func price(_ guid: Guid) -> PriceRow? {
        priceIndex[guid].flatMap(priceRow)
    }

    private func readCommodityRef(_ parent: XNode, localName name: String) -> CommodityRef? {
        guard let node = firstChild(parent, localName: name),
              let space = firstChild(node, localName: "space").map(decodedText),
              let id = firstChild(node, localName: "id").map(decodedText)
        else {
            return nil
        }
        return CommodityRef(space: space, id: id)
    }

    private func priceRow(_ node: XNode) -> PriceRow? {
        guard let guid = guidValue(node, localName: "id"),
              let commodity = readCommodityRef(node, localName: "commodity"),
              let currency = readCommodityRef(node, localName: "currency"),
              let valueText = firstChild(node, localName: "value").map(decodedText),
              let value = rational(valueText)
        else {
            return nil
        }
        let date = firstChild(node, localName: "time")
            .flatMap { firstChild($0, localName: "date") }
            .map(decodedText)
            .map { String($0.prefix(10)) } ?? ""
        let source = firstChild(node, localName: "source").map(decodedText) ?? ""
        let type = firstChild(node, localName: "type").map(decodedText) ?? ""
        return PriceRow(guid: guid, commodity: commodity, currency: currency, date: date, source: source, type: type, value: value)
    }

    /// The price for `commodity`/`currency` closest in time to `asOf`
    /// (desktop GnuCash's `gnc_pricedb_lookup_nearest_in_time`), or `nil` if
    /// none exists for that exact pair. Milestone 1: directional only -- no
    /// reciprocal-pair fallback, matching the web engine's `nearestPrice`.
    func nearestPrice(commodity: CommodityRef, currency: CommodityRef, asOf: String) throws -> PriceRow? {
        let candidates = prices().filter { candidate in
            candidate.commodity.space == commodity.space && candidate.commodity.id == commodity.id
                && candidate.currency.space == currency.space && candidate.currency.id == currency.id
        }
        var best: PriceRow?
        var bestDistance = Int.max
        for candidate in candidates {
            let distance = try daysBetween(candidate.date, asOf)
            if distance < bestDistance {
                best = candidate
                bestDistance = distance
            }
        }
        return best
    }

    /// Converts `value` (in `from`'s commodity) to `to`'s commodity using
    /// the nearest price as of `asOf`. `nil` -- never a silent 1:1 guess --
    /// when no price exists for the pair and the commodities aren't
    /// identical.
    func convertMoney(_ value: Money, from: CommodityRef, to: CommodityRef, asOf: String) throws -> Money? {
        if from.space == to.space && from.id == to.id { return value }
        guard let price = try nearestPrice(commodity: from, currency: to, asOf: asOf) else { return nil }
        return try Money.multiply(value, price.value)
    }

    // MARK: - Mutating: prices

    private static func commodityNode(tag: String, ref: CommodityRef) -> XNode {
        let node = XNode(name: tag)
        node.addChild(leaf("cmdty:space", ref.space))
        node.addChild(leaf("cmdty:id", ref.id))
        return node
    }

    /// `<gnc:pricedb>` sits right after the last `<gnc:commodity>` -- before
    /// any account/transaction. Falls back to right after `book:id` on the
    /// (unrealistic in practice, every real book declares a currency) case
    /// of a book with no commodities at all, rather than before it.
    /// Mirrors the web engine's `findOrCreatePricedbNode`
    /// (`johnarleyburns/saldima#104`).
    private func findOrCreatePricedbNode() -> XNode {
        if let existing = findPricedbNode() { return existing }
        let created = XNode(name: "gnc:pricedb", attributes: ["version": "1"])
        let anchor = children(book, localName: "commodity").last ?? firstChild(book, localName: "id")
        if let anchor, let index = anchor.indexInParent {
            book.insertChild(created, at: index + 1)
        } else {
            book.insertChild(created, at: 0)
        }
        return created
    }

    /// Creates a `<price>` in the book's price database, mirroring the
    /// web's exact XML shape byte-for-byte (`johnarleyburns/saldima#104`):
    /// `price:id`, `price:commodity`, `price:currency`, `price:time`,
    /// `price:source` (always `user:price-editor` in this milestone),
    /// `price:type` (omitted entirely when `type` is empty), `price:value`.
    @discardableResult
    func createPrice(
        guid: Guid,
        commodity: CommodityRef,
        currency: CommodityRef,
        date: String,
        type: String,
        value: Money,
        source: String = "user:price-editor"
    ) -> PriceRow {
        let pricedbNode = findOrCreatePricedbNode()
        let node = XNode(name: "price")
        node.addChild(leaf("price:id", guid.rawValue, attributes: ["type": "guid"]))
        node.addChild(Self.commodityNode(tag: "price:commodity", ref: commodity))
        node.addChild(Self.commodityNode(tag: "price:currency", ref: currency))
        let timeWrapper = XNode(name: "price:time")
        timeWrapper.addChild(leaf("ts:date", Self.timestamp(date)))
        node.addChild(timeWrapper)
        node.addChild(leaf("price:source", source))
        if !type.isEmpty { node.addChild(leaf("price:type", type)) }
        node.addChild(leaf("price:value", "\(value.num)/\(value.denom)"))
        pricedbNode.addChild(node)
        priceIndex[guid] = node
        return priceRow(node)!
    }

    /// Patches date, type and value only -- the commodity/currency pair is
    /// immutable after creation, matching the web engine's own
    /// `UpdatePriceInput` and the same convention scheduled transactions
    /// and budgets use. A silent no-op on an unknown price.
    func updatePrice(_ guid: Guid, date: String?, type: String?, value: Money?) {
        guard let node = priceIndex[guid] else { return }
        if let date, let timeWrapper = firstChild(node, localName: "time") {
            setChildText(timeWrapper, localName: "date", tag: "ts:date", value: Self.timestamp(date))
        }
        if let type {
            let existingType = firstChild(node, localName: "type")
            if let existingType {
                if type.isEmpty {
                    existingType.detach()
                } else {
                    existingType.text = escapeXml(type)
                }
            } else if !type.isEmpty {
                let newType = leaf("price:type", type)
                if let valueNode = firstChild(node, localName: "value"), let index = valueNode.indexInParent {
                    node.insertChild(newType, at: index)
                } else {
                    node.addChild(newType)
                }
            }
        }
        if let value {
            setChildText(node, localName: "value", tag: "price:value", value: "\(value.num)/\(value.denom)")
        }
    }

    /// Deletes a price; a silent no-op on an unknown guid, matching
    /// `deleteAccount`/`deleteBudget`. Real GnuCash omits `<gnc:pricedb>`
    /// entirely once it holds no prices -- so does this engine.
    func deletePrice(_ guid: Guid) {
        guard let node = priceIndex[guid], let pricedbNode = findPricedbNode() else { return }
        node.detach()
        priceIndex.removeValue(forKey: guid)
        if pricedbNode.children.isEmpty { pricedbNode.detach() }
    }

    // MARK: - Reading/mutating: statements (Saldima-specific; see StatementRow)

    static let statementSlotPrefix = "saldima/statement/"

    private func statementSlotKey(_ guid: Guid) -> String {
        "\(Self.statementSlotPrefix)\(guid.rawValue)"
    }

    /// Searches every account for a statement's own `<slot>` (keyed
    /// `saldima/statement/<guid>`), since a statement's guid alone
    /// doesn't say which account it lives on. `nil` if no statement with
    /// this guid exists anywhere in the book.
    private func locateStatementSlot(_ guid: Guid) -> (accountGuid: Guid, slot: XNode)? {
        let key = statementSlotKey(guid)
        for (accountGuid, accountNode) in accountIndex {
            guard let slots = firstChild(accountNode, localName: "slots"), let slot = findSlot(slots, key: key) else {
                continue
            }
            return (accountGuid, slot)
        }
        return nil
    }

    private func statementFrame(_ guid: Guid) -> (accountGuid: Guid, frame: XNode)? {
        guard let located = locateStatementSlot(guid), let frame = firstChild(located.slot, localName: "value") else {
            return nil
        }
        return (located.accountGuid, frame)
    }

    private func readStatement(accountGuid: Guid, guid: Guid, frame: XNode) -> StatementRow {
        StatementRow(
            guid: guid,
            accountGuid: accountGuid,
            periodStart: frameStringValue(frame, key: "periodStart") ?? "",
            periodEnd: frameStringValue(frame, key: "periodEnd") ?? "",
            beginningBalance: frameRationalValue(frame, key: "beginningBalance") ?? .zero,
            endingBalance: frameRationalValue(frame, key: "endingBalance") ?? .zero,
            source: frameStringValue(frame, key: "source") ?? "",
            createdAt: frameStringValue(frame, key: "createdAt") ?? "",
            reconciledAt: frameStringValue(frame, key: "reconciledAt")
        )
    }

    /// Every statement in the book, or (with `accountGuid`) only that account's.
    func statements(accountGuid: Guid? = nil) -> [StatementRow] {
        let entries: [(accountGuid: Guid, accountNode: XNode)]
        if let accountGuid {
            guard let node = accountIndex[accountGuid] else { return [] }
            entries = [(accountGuid, node)]
        } else {
            entries = accountIndex.map { (accountGuid: $0.key, accountNode: $0.value) }
        }
        var results: [StatementRow] = []
        for entry in entries {
            guard let slots = firstChild(entry.accountNode, localName: "slots") else { continue }
            for slot in children(slots, localName: "slot") {
                guard let key = firstChild(slot, localName: "key").map(decodedText),
                      key.hasPrefix(Self.statementSlotPrefix),
                      let frame = firstChild(slot, localName: "value"),
                      let statementGuid = Guid(String(key.dropFirst(Self.statementSlotPrefix.count)))
                else {
                    continue
                }
                results.append(readStatement(accountGuid: entry.accountGuid, guid: statementGuid, frame: frame))
            }
        }
        return results
    }

    func statement(_ guid: Guid) -> StatementRow? {
        guard let located = statementFrame(guid) else { return nil }
        return readStatement(accountGuid: located.accountGuid, guid: guid, frame: located.frame)
    }

    /// Records a statement's beginning/ending balance against one
    /// account, as a KVP slot frame on that account (see
    /// `StatementRow`). Not a real GnuCash object: there is no
    /// `gnc:statement` element, no indexed node map, just this one
    /// namespaced slot -- mirroring the web engine's own
    /// `createStatement` byte-for-byte in shape. Trusts the caller
    /// (`BookStore`) to have already validated the account exists and
    /// `periodEnd >= periodStart`, the same split of responsibility
    /// every other `createX` on this type already uses.
    @discardableResult
    func createStatement(
        guid: Guid,
        accountGuid: Guid,
        periodStart: String,
        periodEnd: String,
        beginningBalance: Money,
        endingBalance: Money,
        source: String,
        createdAt: String
    ) -> StatementRow? {
        guard let accountNode = accountIndex[accountGuid] else { return nil }
        let slots = findOrCreateSlots(accountNode, tag: "act")
        let frame = XNode(name: "slot:value", attributes: ["type": "frame"])
        frame.addChild(Self.kvpSlot("accountGuid", leaf("slot:value", accountGuid.rawValue, attributes: ["type": "guid"])))
        frame.addChild(Self.kvpSlot("periodStart", leaf("slot:value", periodStart, attributes: ["type": "string"])))
        frame.addChild(Self.kvpSlot("periodEnd", leaf("slot:value", periodEnd, attributes: ["type": "string"])))
        frame.addChild(Self.kvpSlot(
            "beginningBalance",
            leaf("slot:value", "\(beginningBalance.num)/\(beginningBalance.denom)", attributes: ["type": "numeric"])
        ))
        frame.addChild(Self.kvpSlot(
            "endingBalance",
            leaf("slot:value", "\(endingBalance.num)/\(endingBalance.denom)", attributes: ["type": "numeric"])
        ))
        frame.addChild(Self.kvpSlot("source", leaf("slot:value", source, attributes: ["type": "string"])))
        frame.addChild(Self.kvpSlot("createdAt", leaf("slot:value", createdAt, attributes: ["type": "string"])))
        slots.addChild(Self.kvpSlot(statementSlotKey(guid), frame))
        return statement(guid)
    }

    // MARK: - Mutating: accounts

    @discardableResult
    func createAccount(
        guid: Guid,
        name: String,
        type: String,
        parentGuid: Guid?,
        code: String,
        description: String,
        hidden: Bool,
        placeholder: Bool,
        commodityGuid: Guid?
    ) -> AccountRow {
        let newNode = Self.accountNode(
            guid: guid,
            name: name,
            type: type,
            parentGuid: parentGuid,
            code: code,
            description: description,
            hidden: hidden,
            placeholder: placeholder,
            currency: currency()
        )
        if let firstTransaction = children(book, localName: "transaction").first {
            book.insertChild(newNode, at: firstTransaction.indexInParent ?? book.children.count)
        } else {
            book.addChild(newNode)
        }
        accountIndex[guid] = newNode
        cachedTrading = nil
        return accountRow(newNode)!
    }

    func updateAccount(
        _ guid: Guid,
        name: String,
        type: String,
        parentGuid: Guid?,
        code: String,
        description: String,
        hidden: Bool,
        placeholder: Bool
    ) {
        guard let node = accountIndex[guid] else { return }
        setChildText(node, localName: "name", tag: "act:name", value: name)
        setChildText(node, localName: "type", tag: "act:type", value: type)
        setChildText(node, localName: "code", tag: "act:code", value: code)
        setChildText(node, localName: "description", tag: "act:description", value: description)

        if let existingParent = firstChild(node, localName: "parent") {
            if let parentGuid {
                existingParent.text = escapeXml(parentGuid.rawValue)
            } else {
                existingParent.detach()
            }
        } else if let parentGuid {
            node.addChild(leaf("act:parent", parentGuid.rawValue, attributes: ["type": "guid"]))
        }

        let slots = firstChild(node, localName: "slots") ?? {
            let created = XNode(name: "act:slots")
            node.addChild(created)
            return created
        }()
        setBooleanSlot(slots, key: "hidden", value: hidden)
        setBooleanSlot(slots, key: "placeholder", value: placeholder)
        if children(slots, localName: "slot").isEmpty {
            slots.detach()
        }
    }

    func deleteAccount(_ guid: Guid) {
        guard let node = accountIndex[guid] else { return }
        node.detach()
        accountIndex.removeValue(forKey: guid)
        cachedTrading = nil
    }

    func notes(ofAccount guid: Guid) -> String { accountIndex[guid].flatMap { readStringSlot($0, key: "notes") } ?? "" }

    func setNotes(_ notes: String, ofAccount guid: Guid) {
        guard let node = accountIndex[guid], notes != self.notes(ofAccount: guid) else { return }
        setStringSlot(accountSlots(node), key: "notes", value: notes.isEmpty ? nil : notes)
        if let slots = firstChild(node, localName: "slots"), children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    func accountColors() -> [Guid: AccountColor] { accountIndex.compactMapValues { readStringSlot($0, key: "color").flatMap(AccountColor.init) } }

    func setColor(_ color: AccountColor?, ofAccount guid: Guid) {
        changeSlots(ofAccount: guid) { setStringSlot($0, key: "color", value: color?.text) }
    }

    func setCode(_ code: String, ofAccount guid: Guid) {
        guard let node = accountIndex[guid] else { return }
        setChildText(node, localName: "code", tag: "act:code", value: code)
    }

    /// Nil leaves one as it is.
    func setFlags(hidden: Bool?, placeholder: Bool?, ofAccount guid: Guid) {
        guard hidden != nil || placeholder != nil else { return }
        changeSlots(ofAccount: guid) { slots in
            if let hidden { setBooleanSlot(slots, key: "hidden", value: hidden) }
            if let placeholder { setBooleanSlot(slots, key: "placeholder", value: placeholder) }
        }
    }

    private func changeSlots(ofAccount guid: Guid, _ change: (XNode) -> Void) {
        guard let node = accountIndex[guid] else { return }
        let slots = accountSlots(node)
        change(slots)
        if children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    /// GnuCash reads them in any place, and writes them before the parent.
    private func accountSlots(_ node: XNode) -> XNode {
        if let slots = firstChild(node, localName: "slots") { return slots }
        let slots = XNode(name: "act:slots")
        if let parent = firstChild(node, localName: "parent") { node.insertChild(slots, at: parent.indexInParent ?? node.children.count) } else { node.addChild(slots) }
        return slots
    }

    /// The mark on the account that opening balances come from.
    func takesOpeningBalances(_ guid: Guid) -> Bool { accountIndex[guid].flatMap { readStringSlot($0, key: "equity-type") } == "opening-balance" }

    func markOpeningBalances(_ guid: Guid) {
        if let node = accountIndex[guid] { setStringSlot(accountSlots(node), key: "equity-type", value: "opening-balance") }
    }

    /// Only for one without entries: what it holds is counted in something else from now on.
    func keep(_ guid: Guid, in code: String) {
        guard let node = accountIndex[guid], let type = firstChild(node, localName: "type") else { return }
        for name in ["commodity", "commodity-scu", "non-standard-scu"] { firstChild(node, localName: name)?.detach() }
        Self.addCurrency(CurrencyInfo(code: code, fullName: "", fraction: Money.coins(of: code), guid: nil), to: node, after: type)
        invalidateTransactionsCache()
    }

    /// Nil for an account that is kept in money.
    func security(of account: Guid) -> Security? {
        guard let node = accountIndex[account], let unit = firstChild(node, localName: "commodity"), let code = firstChild(unit, localName: "id").map(decodedText),
              let market = firstChild(unit, localName: "space").map(decodedText), !["CURRENCY", "ISO4217", "template"].contains(market) else { return nil }
        let type = firstChild(node, localName: "type").map(decodedText)
        return Security(market: market, code: code, name: commodity(market, code).flatMap { firstChild($0, localName: "name") }.map(decodedText) ?? "", isFund: type == "MUTUAL")
    }

    private func commodity(_ space: String, _ code: String) -> XNode? {
        children(book, localName: "commodity").first {
            firstChild($0, localName: "space").map(decodedText) == space && firstChild($0, localName: "id").map(decodedText) == code
        }
    }

    /// "Get Online Quotes" of a share.
    func asksForQuotes(_ unit: CommodityRef) -> Bool { commodity(unit.space, unit.id).map { firstChild($0, localName: "get_quotes") != nil } ?? false }

    /// Where GnuCash was told to look stays as it is. One without a source gets the one that this app asks too.
    func setAsksForQuotes(_ unit: CommodityRef, _ isOn: Bool) {
        guard let node = commodity(unit.space, unit.id) else { return }
        guard isOn else {
            firstChild(node, localName: "get_quotes")?.detach()
            return
        }
        guard firstChild(node, localName: "get_quotes") == nil else { return }
        var place = (firstChild(node, localName: "fraction") ?? firstChild(node, localName: "id"))?.indexInParent.map { $0 + 1 } ?? node.children.count
        node.insertChild(XNode(name: "cmdty:get_quotes"), at: place)
        guard firstChild(node, localName: "quote_source") == nil else { return }
        place += 1
        node.insertChild(leaf("cmdty:quote_source", "alphavantage"), at: place)
        node.insertChild(XNode(name: "cmdty:quote_tz"), at: place + 1)
    }

    private func ref(_ node: XNode) -> CommodityRef? {
        guard let space = firstChild(node, localName: "space").map(decodedText), let id = firstChild(node, localName: "id").map(decodedText) else { return nil }
        return CommodityRef(space: space, id: id)
    }

    func securities() -> [ListedSecurity] {
        children(book, localName: "commodity").compactMap { node in
            guard let ref = ref(node), !["CURRENCY", "ISO4217", "template"].contains(ref.space) else { return nil }
            func text(_ name: String) -> String { firstChild(node, localName: name).map(decodedText) ?? "" }
            return ListedSecurity(ref: ref, name: text("name"), isin: text("xcode"), parts: Int64(text("fraction")) ?? 10_000, symbol: readStringSlot(node, key: "user_symbol") ?? "")
        }.sorted { ($0.name.lowercased(), $0.ref.id, $0.ref.space) < ($1.name.lowercased(), $1.ref.id, $1.ref.space) }
    }

    /// What each account is kept in.
    func accountUnits(withTrading: Bool) -> [CommodityRef] {
        children(book, localName: "account").compactMap { node in
            guard withTrading || firstChild(node, localName: "type").map(decodedText) != "TRADING" else { return nil }
            return firstChild(node, localName: "commodity").flatMap(ref)
        }
    }

    func units() -> [Guid: CommodityRef] {
        accountIndex.compactMapValues { firstChild($0, localName: "commodity").flatMap(ref) }
    }

    /// The ones that the tax return is asked to show.
    func taxedAccounts() -> Set<Guid> { Set(accountIndex.filter { ["true", "1"].contains(readStringSlot($0.value, key: "tax-related") ?? "") }.keys) }

    /// What a list of entries says besides what is always read. Leaves an entry folded.
    func extras(of transaction: Guid) -> (number: String, notes: String, currency: String?, actions: [Guid: String]) {
        guard let node = transactionIndex[transaction]?.peek else { return ("", "", nil, [:]) }
        var actions: [Guid: String] = [:]
        for split in splitNodes(node) {
            let action = text(split, "action")
            if !action.isEmpty, let guid = guidValue(split, localName: "id") { actions[guid] = action }
        }
        let currency = firstChild(node, localName: "currency").flatMap { firstChild($0, localName: "id") }.map(decodedText)
        return (number(of: node), slotText(node, key: "notes") ?? "", currency, actions)
    }

    private func entries(in unit: CommodityRef) -> [XNode] {
        children(book, localName: "transaction").filter { firstChild($0.peek, localName: "currency").flatMap(ref) == unit }
    }

    /// GnuCash allows that in old books, though it is hardly ever so.
    func isCurrencyOfEntries(_ unit: CommodityRef) -> Bool { !entries(in: unit).isEmpty }

    /// Everything that points to it follows. Names of trading accounts stay, and so does whatever else the book says about it.
    func setSecurity(_ old: CommodityRef?, to new: ListedSecurity) {
        let node: XNode
        if let old, let known = commodity(old.space, old.id) {
            node = known
            if old != new.ref {
                let owners = children(book, localName: "account") + (findPricedbNode().map { children($0, localName: "price") } ?? []) + entries(in: old)
                for link in owners.flatMap({ [firstChild($0, localName: "commodity"), firstChild($0, localName: "currency")] }) {
                    guard let link, ref(link) == old else { continue }
                    setChildText(link, localName: "space", tag: "cmdty:space", value: new.ref.space)
                    setChildText(link, localName: "id", tag: "cmdty:id", value: new.ref.id)
                }
            }
        } else {
            node = XNode(name: "gnc:commodity", attributes: ["version": "2.0.0"])
            let place = children(book, localName: "commodity").last?.indexInParent ?? firstChild(book, localName: "id")?.indexInParent ?? -1
            book.insertChild(node, at: place + 1)
        }
        // In the order that GnuCash writes them.
        var place = 0
        for (name, value) in [("space", new.ref.space), ("id", new.ref.id), ("name", new.name), ("xcode", new.isin), ("fraction", String(new.parts))] {
            if let known = firstChild(node, localName: name) {
                if value.isEmpty { known.detach() } else {
                    setChildText(node, localName: name, tag: "cmdty:" + name, value: value)
                    place = (known.indexInParent ?? place) + 1
                }
            } else if !value.isEmpty {
                node.insertChild(leaf("cmdty:" + name, value), at: place)
                place += 1
            }
        }
        if !new.symbol.isEmpty || firstChild(node, localName: "slots") != nil {
            let slots = findOrCreateSlots(node, tag: "cmdty")
            setStringSlot(slots, key: "user_symbol", value: new.symbol.isEmpty ? nil : new.symbol)
            if children(slots, localName: "slot").isEmpty { slots.detach() }
        }
        invalidateTransactionsCache()
    }

    func removeSecurity(_ unit: CommodityRef) { commodity(unit.space, unit.id)?.detach() }

    /// How many parts one share can be cut into.
    func parts(of security: Security) -> Int64 {
        commodity(security.market, security.code).flatMap { firstChild($0, localName: "fraction") }.map(decodedText).flatMap { Int64($0) } ?? 10_000
    }

    /// Keeps an account without entries in shares, and lists them in the book if they are new to it.
    func keep(_ guid: Guid, in security: Security) {
        guard let node = accountIndex[guid], let type = firstChild(node, localName: "type") else { return }
        if commodity(security.market, security.code) == nil {
            let new = XNode(name: "gnc:commodity", attributes: ["version": "2.0.0"])
            new.addChild(leaf("cmdty:space", security.market))
            new.addChild(leaf("cmdty:id", security.code))
            if !security.name.isEmpty { new.addChild(leaf("cmdty:name", security.name)) }
            new.addChild(leaf("cmdty:fraction", "10000"))
            let place = children(book, localName: "commodity").last?.indexInParent ?? firstChild(book, localName: "id")?.indexInParent ?? -1
            book.insertChild(new, at: place + 1)
        }
        for name in ["commodity", "commodity-scu", "non-standard-scu"] { firstChild(node, localName: name)?.detach() }
        let place = (type.indexInParent ?? 0) + 1
        node.insertChild(Self.commodityNode(tag: "act:commodity", ref: security.ref), at: place)
        node.insertChild(leaf("act:commodity-scu", String(parts(of: security))), at: place + 1)
        invalidateTransactionsCache()
    }

    func hasLots(_ guid: Guid) -> Bool {
        accountIndex[guid].flatMap { firstChild($0, localName: "lots") }.map { !children($0, localName: "lot").isEmpty } ?? false
    }

    func setParent(_ parent: Guid?, ofAccount guid: Guid) {
        guard let node = accountIndex[guid] else { return }
        if let old = firstChild(node, localName: "parent") {
            if let parent { old.text = parent.rawValue } else { old.detach() }
        } else if let parent {
            node.addChild(leaf("act:parent", parent.rawValue, attributes: ["type": "guid"]))
        }
    }

    /// Where a schedule, an invoice, a tax or anything else besides an entry names an account.
    private func mentions(of guid: Guid) -> [XNode] {
        var found: [XNode] = []
        func look(_ node: XNode) {
            if node.children.isEmpty {
                if node.text == guid.rawValue, !["id", "guid", "parent", "key"].contains(node.local) { found.append(node) }
            } else {
                node.children.forEach(look)
            }
        }
        for node in book.children where !["transaction", "account", "pricedb", "commodity", "slots"].contains(node.local) { look(node) }
        return found
    }

    func isMentioned(_ guid: Guid) -> Bool { !mentions(of: guid).isEmpty }

    /// Entries keep their marks: a statement has seen them all the same.
    func moveAll(from guid: Guid, to other: Guid) {
        for transaction in transactions() where transaction.splits.contains(where: { $0.accountGuid == guid }) {
            guard let node = transactionIndex[transaction.guid] else { continue }
            for split in children(firstChild(node, localName: "splits") ?? node, localName: "split") {
                if let account = firstChild(split, localName: "account"), decodedText(account) == guid.rawValue { account.text = other.rawValue }
            }
        }
        for node in mentions(of: guid) { node.text = other.rawValue }
        invalidateTransactionsCache()
    }

    func forgetBudgets(of guid: Guid) {
        for budget in children(book, localName: "budget") {
            if let slots = firstChild(budget, localName: "slots") { findSlot(slots, key: guid.rawValue)?.detach() }
        }
    }

    func accountCount(withParent guid: Guid) -> Int {
        accounts().filter { $0.parentGuid == guid }.count
    }

    func splitCount(forAccount guid: Guid) -> Int {
        transactions().reduce(0) { total, transaction in
            total + transaction.splits.filter { $0.accountGuid == guid }.count
        }
    }

    // MARK: - Mutating: transactions

    @discardableResult
    func postTransaction(
        guid: Guid,
        date: String,
        description: String,
        splits: [(accountGuid: Guid, value: Money, splitGuid: Guid)],
        currency code: String? = nil,
        quantities: [Guid: Money] = [:]
    ) -> TransactionRow {
        let node = Self.transactionNode(
            guid: guid,
            date: date,
            description: description,
            splits: splits.map { (guid: $0.splitGuid, accountGuid: $0.accountGuid, value: $0.value) },
            currency: currency(),
            quantities: quantities
        )
        if let code { Self.set(code, on: node) }
        // GnuCash ties an invoice only to a transaction that it has read already.
        let place = (book.children.lastIndex { !$0.local.hasPrefix("Gnc") } ?? -1) + 1
        book.insertChild(node, at: place)
        transactionIndex[guid] = node
        invalidateTransactionsCache()
        return transactionRow(node)!
    }

    /// Sets one split's reconcile state, the same action as checking a row
    /// off in GnuCash's Reconcile window. `reconcileDate` is only written
    /// when `state == "y"` (reconciled); any other state clears it,
    /// matching desktop GnuCash. Silently no-ops on an unknown transaction
    /// or split -- `BookStore` validates and throws before calling this.
    func setSplitReconcileState(
        transactionGuid: Guid,
        splitGuid: Guid,
        state: String,
        reconcileDate: String?
    ) {
        guard let transactionNode = transactionIndex[transactionGuid] else { return }
        let splitsContainer = firstChild(transactionNode, localName: "splits") ?? transactionNode
        guard
            let splitNode = children(splitsContainer, localName: "split").first(where: {
                guidValue($0, localName: "id") == splitGuid
            })
        else {
            return
        }
        invalidateTransactionsCache()
        setChildText(splitNode, localName: "reconciled-state", tag: "split:reconciled-state", value: state)
        let existingDate = firstChild(splitNode, localName: "reconcile-date")
        if state == "y", let reconcileDate {
            if let existingDate {
                firstChild(existingDate, localName: "date")?.text = escapeXml(reconcileDate)
            } else {
                let dateNode = XNode(name: "split:reconcile-date")
                dateNode.addChild(leaf("ts:date", reconcileDate))
                splitNode.addChild(dateNode)
            }
        } else {
            existingDate?.detach()
        }
    }

    /// Saldima-specific (not a real GnuCash slot, matching the web track's
    /// own `SIMPLEFIN_ID_SLOT_KEY` in `packages/gnucash/src/xml-document.ts`
    /// exactly) -- both engines read/write the same real `.gnucash` XML
    /// format and a book could move between platforms, so the key must
    /// stay identical on both sides.
    static let simplefinIdSlotKey = "saldima/simplefin-id"

    /// Tags (or, with `simplefinId: nil`, untags) a transaction with the id
    /// of the SimpleFIN transaction it was imported from, by setting a
    /// `saldima/simplefin-id` slot -- mirroring the web engine's own
    /// `setTransactionSimplefinId`. `ImportSimplefin.swift`'s dedup checks
    /// this slot first, ahead of the older fuzzy amount+date heuristic: an
    /// exact id match here is a definite duplicate.
    func setTransactionSimplefinId(_ guid: Guid, simplefinId: String?) {
        guard let node = transactionIndex[guid] else { return }
        invalidateTransactionsCache()
        let slots = firstChild(node, localName: "slots") ?? {
            let created = XNode(name: "trn:slots")
            node.addChild(created)
            return created
        }()
        setStringSlot(slots, key: Self.simplefinIdSlotKey, value: simplefinId)
        if children(slots, localName: "slot").isEmpty {
            slots.detach()
        }
    }

    /// Sets or clears a transaction's "Associate File/Location" --
    /// `assoc_uri`, the same slot desktop GnuCash's own right-click action
    /// writes. `uri = nil` removes it.
    func setTransactionDocLink(_ guid: Guid, uri: String?) {
        guard let node = transactionIndex[guid] else { return }
        invalidateTransactionsCache()
        let slots = firstChild(node, localName: "slots") ?? {
            let created = XNode(name: "trn:slots")
            node.addChild(created)
            return created
        }()
        let existing = children(slots, localName: "slot").first {
            firstChild($0, localName: "key").map(decodedText) == "assoc_uri"
        }
        if let uri, !uri.isEmpty {
            if let existing {
                firstChild(existing, localName: "value")?.text = escapeXml(uri)
            } else {
                let slot = XNode(name: "slot")
                slot.addChild(leaf("slot:key", "assoc_uri"))
                slot.addChild(leaf("slot:value", uri, attributes: ["type": "string"]))
                slots.addChild(slot)
            }
        } else {
            existing?.detach()
        }
        if children(slots, localName: "slot").isEmpty {
            slots.detach()
        }
    }

    /// Voids a transaction exactly like desktop GnuCash's own `xaccTransVoid`:
    /// every split's value and quantity is preserved in a `void-former-*`
    /// slot, then zeroed (so the transaction stops affecting any balance
    /// without being deleted), every split is marked `"v"`, and the
    /// transaction's notes/void-reason/void-time slots record why and when.
    /// Silently no-ops on an unknown transaction, a blank reason, or one
    /// that's already voided -- `BookStore` validates and throws before
    /// calling this.
    func voidTransaction(_ guid: Guid, reason: String, voidTime: String) {
        guard let node = transactionIndex[guid], !reason.isEmpty,
              readStringSlot(node, key: "void-time") == nil
        else {
            return
        }
        invalidateTransactionsCache()
        let slots = firstChild(node, localName: "slots") ?? {
            let created = XNode(name: "trn:slots")
            node.addChild(created)
            return created
        }()
        if let existingNotes = readStringSlot(node, key: "notes") {
            setStringSlot(slots, key: "void-former-notes", value: existingNotes)
        }
        setStringSlot(slots, key: "notes", value: "Voided transaction")
        setStringSlot(slots, key: "void-reason", value: reason)
        setStringSlot(slots, key: "void-time", value: voidTime)
        setStringSlot(slots, key: "trans-read-only", value: "Transaction Voided")

        let splitsContainer = firstChild(node, localName: "splits") ?? node
        for splitNode in children(splitsContainer, localName: "split") {
            guard
                let valueText = firstChild(splitNode, localName: "value").map(decodedText),
                let value = rational(valueText)
            else {
                continue
            }
            let quantityText = firstChild(splitNode, localName: "quantity").map(decodedText) ?? valueText
            let quantity = rational(quantityText) ?? value
            let splitSlots = firstChild(splitNode, localName: "slots") ?? {
                let created = XNode(name: "split:slots")
                splitNode.addChild(created)
                return created
            }()
            setNumericSlot(splitSlots, key: "void-former-value", value: value)
            setNumericSlot(splitSlots, key: "void-former-amount", value: quantity)
            setChildText(splitNode, localName: "value", tag: "split:value", value: "0/\(value.denom)")
            setChildText(splitNode, localName: "quantity", tag: "split:quantity", value: "0/\(quantity.denom)")
            setChildText(splitNode, localName: "reconciled-state", tag: "split:reconciled-state", value: "v")
        }
    }

    /// The entry that takes this one back, as desktop GnuCash 5.16 notes it.
    func reversal(of guid: Guid) -> Guid? { transactionIndex[guid].flatMap { readStringSlot($0.peek, key: "reversed-by") }.flatMap(Guid.init) }

    /// Another entry with everything the other way round. The number, notes and memos stay, and nothing of it is reconciled.
    func reverse(_ guid: Guid, on day: String, as new: Guid, ids: any IDGenerator) {
        guard let node = transactionIndex[guid] else { return }
        invalidateTransactionsCache()
        let copy = node.copy()
        firstChild(copy, localName: "id")?.text = new.rawValue
        for name in ["date-posted", "date-entered"] {
            if let date = firstChild(copy, localName: name) { setChildText(date, localName: "date", tag: "ts:date", value: Self.timestamp(day)) }
        }
        let slots = findOrCreateSlots(copy, tag: "trn")
        for key in ["date-posted", "reversed-by", "trans-txn-type", Self.simplefinIdSlotKey] { findSlot(slots, key: key)?.detach() }
        if readStringSlot(copy, key: "assoc_uri")?.hasPrefix("receipts/") == true { findSlot(slots, key: "assoc_uri")?.detach() }
        slots.insertChild(Self.postedDaySlot(day), at: 0)
        for split in splitNodes(copy) {
            firstChild(split, localName: "id")?.text = ids.guid().rawValue
            for name in ["value", "quantity"] {
                guard let part = firstChild(split, localName: name) else { continue }
                let text = decodedText(part)
                part.text = text.hasPrefix("-") ? String(text.dropFirst()) : text.hasPrefix("0/") ? text : "-" + text
            }
            setChildText(split, localName: "reconciled-state", tag: "split:reconciled-state", value: "n")
            for name in ["reconcile-date", "lot"] { firstChild(split, localName: name)?.detach() }
            if let own = firstChild(split, localName: "slots") {
                findSlot(own, key: "online_id")?.detach()
                if children(own, localName: "slot").isEmpty { own.detach() }
            }
        }
        book.insertChild(copy, at: (node.indexInParent ?? book.children.count - 1) + 1)
        transactionIndex[new] = copy
        let old = findOrCreateSlots(node, tag: "trn"), slot = XNode(name: "slot")
        slot.addChild(leaf("slot:key", "reversed-by"))
        slot.addChild(leaf("slot:value", new.rawValue, attributes: ["type": "guid"]))
        findSlot(old, key: "reversed-by")?.detach()
        old.addChild(slot)
    }

    /// Reverses `voidTransaction`: restores every split's original
    /// value/quantity and reconcile state (always back to `"n"`, matching
    /// desktop GnuCash -- a split's reconciled state before voiding is not
    /// preserved), restores the transaction's notes, and clears every
    /// void-related slot. Silently no-ops on an unknown or non-voided
    /// transaction -- `BookStore` validates and throws before calling this.
    func unvoidTransaction(_ guid: Guid) {
        guard let node = transactionIndex[guid], readStringSlot(node, key: "void-time") != nil else {
            return
        }
        invalidateTransactionsCache()
        let slots = firstChild(node, localName: "slots") ?? {
            let created = XNode(name: "trn:slots")
            node.addChild(created)
            return created
        }()
        setStringSlot(slots, key: "notes", value: readStringSlot(node, key: "void-former-notes"))
        setStringSlot(slots, key: "void-former-notes", value: nil)
        setStringSlot(slots, key: "void-reason", value: nil)
        setStringSlot(slots, key: "void-time", value: nil)
        setStringSlot(slots, key: "trans-read-only", value: nil)
        if children(slots, localName: "slot").isEmpty { slots.detach() }

        let splitsContainer = firstChild(node, localName: "splits") ?? node
        for splitNode in children(splitsContainer, localName: "split") {
            let formerValue = readNumericSlot(splitNode, key: "void-former-value")
            let formerQuantity = readNumericSlot(splitNode, key: "void-former-amount")
            if let formerValue {
                setChildText(splitNode, localName: "value", tag: "split:value", value: "\(formerValue.num)/\(formerValue.denom)")
            }
            if let formerQuantity {
                setChildText(
                    splitNode,
                    localName: "quantity",
                    tag: "split:quantity",
                    value: "\(formerQuantity.num)/\(formerQuantity.denom)"
                )
            }
            setChildText(splitNode, localName: "reconciled-state", tag: "split:reconciled-state", value: "n")
            if let splitSlots = firstChild(splitNode, localName: "slots") {
                setNumericSlot(splitSlots, key: "void-former-value", value: nil)
                setNumericSlot(splitSlots, key: "void-former-amount", value: nil)
                if children(splitSlots, localName: "slot").isEmpty { splitSlots.detach() }
            }
        }
    }

    /// Why GnuCash itself would not let it be changed, or nil: it was voided, say,
    /// or an invoice wrote it.
    func readOnlyReason(of guid: Guid) -> String? {
        transactionIndex[guid].flatMap { readStringSlot($0.peek, key: "trans-read-only") }
    }

    /// Everything that is not named here stays as it is.
    func changeTransaction(_ guid: Guid, date: String, description: String, splits: [SplitChange]) {
        guard let node = transactionIndex[guid], let row = transactionRow(node) else { return }
        invalidateTransactionsCache()
        if row.date != date {
            if let posted = firstChild(node, localName: "date-posted") {
                setChildText(posted, localName: "date", tag: "ts:date", value: Self.timestamp(date))
            }
            let slots = firstChild(node, localName: "slots") ?? {
                let created = XNode(name: "trn:slots")
                node.addChild(created)
                return created
            }()
            findSlot(slots, key: "date-posted")?.detach()
            slots.addChild(Self.postedDaySlot(date))
        }
        if row.description != description {
            setChildText(node, localName: "description", tag: "trn:description", value: description)
        }
        let container = firstChild(node, localName: "splits") ?? node
        for split in children(container, localName: "split") {
            guard let id = guidValue(split, localName: "id"), let change = splits.first(where: { $0.guid == id }),
                  let old = row.splits.first(where: { $0.guid == id })
            else { continue }
            let isMoved = old.accountGuid != change.accountGuid
            let isOther = old.value.normalized() != change.value.normalized(), had = old.quantity ?? old.value
            let has = change.quantity ?? (isOther ? change.value : had), isOtherHere = has.normalized() != had.normalized()
            guard isMoved || isOther || isOtherHere else { continue }
            if isMoved { firstChild(split, localName: "account")?.text = change.accountGuid.rawValue }
            if isOther {
                setChildText(split, localName: "value", tag: "split:value", value: "\(change.value.num)/\(change.value.denom)")
            }
            if isOtherHere { setChildText(split, localName: "quantity", tag: "split:quantity", value: "\(has.num)/\(has.denom)") }
            // No statement has seen it like this.
            if isMoved || isOtherHere && old.reconcileState == "y" {
                setChildText(split, localName: "reconciled-state", tag: "split:reconciled-state", value: "n")
                firstChild(split, localName: "reconcile-date")?.detach()
            }
        }
    }

    /// The check number, the notes and the memos of splits. Nil keeps what is there,
    /// and nothing written takes it away. A number that a person typed goes where the book wants numbers.
    func setDetails(_ guid: Guid, number: String?, notes: String?, memos: [Guid: String], isTyped: Bool = false) {
        guard let node = transactionIndex[guid] else { return }
        invalidateTransactionsCache()
        if let number {
            if isTyped, accountOption(Self.numberKey) == "t", let side = numberedSide(node) {
                if number != self.number(of: node) {
                    // What was shown was that of the whole entry.
                    if text(side, "action").isEmpty { firstChild(node, localName: "num")?.detach() }
                    setText(number, in: side, localName: "action", tag: "split:action", after: firstChild(side, localName: "memo") == nil ? "id" : "memo")
                }
            } else {
                setText(number, in: node, localName: "num", tag: "trn:num", after: "currency")
            }
        }
        if let notes {
            let slots = firstChild(node, localName: "slots") ?? {
                let created = XNode(name: "trn:slots")
                node.addChild(created)
                return created
            }()
            setStringSlot(slots, key: "notes", value: notes.isEmpty ? nil : notes)
            if children(slots, localName: "slot").isEmpty { slots.detach() }
        }
        let container = firstChild(node, localName: "splits") ?? node
        for split in children(container, localName: "split") {
            guard let id = guidValue(split, localName: "id"), let memo = memos[id] else { continue }
            setText(memo, in: split, localName: "memo", tag: "split:memo", after: "id")
        }
    }

    /// Where GnuCash puts it, when it was not there.
    private func setText(_ text: String, in node: XNode, localName: String, tag: String, after other: String) {
        if text.isEmpty {
            firstChild(node, localName: localName)?.detach()
        } else if firstChild(node, localName: localName) != nil {
            setChildText(node, localName: localName, tag: tag, value: text)
        } else {
            node.insertChild(leaf(tag, text), at: (firstChild(node, localName: other)?.indexInParent ?? 0) + 1)
        }
    }

    func changeSplits(of guid: Guid, removing: Set<Guid>, adding: [(guid: Guid, accountGuid: Guid, value: Money)], quantities: [Guid: Money] = [:]) {
        guard let node = transactionIndex[guid] else { return }
        invalidateTransactionsCache()
        let container = firstChild(node, localName: "splits") ?? node
        for split in children(container, localName: "split") where guidValue(split, localName: "id").map(removing.contains) == true {
            split.detach()
        }
        for split in adding { container.addChild(Self.splitNode(split, quantities[split.guid])) }
    }

    func deleteTransaction(_ guid: Guid) {
        guard let node = transactionIndex[guid] else { return }
        node.detach()
        transactionIndex.removeValue(forKey: guid)
        invalidateTransactionsCache()
    }

    // MARK: - Reading: bill terms

    func billTerms() -> [BillTerm] {
        children(book, localName: "GncBillTerm").compactMap(billTermRow)
    }

    func billTerm(_ guid: Guid) -> BillTerm? {
        billTermIndex[guid].flatMap(billTermRow)
    }

    private func billTermRow(_ node: XNode) -> BillTerm? {
        guard let guid = guidValue(node, localName: "guid"),
              let name = firstChild(node, localName: "name").map(decodedText)
        else {
            return nil
        }
        let description = firstChild(node, localName: "desc").map(decodedText) ?? ""
        let refcount = firstChild(node, localName: "refcount").map(decodedText).flatMap { Int($0) } ?? 0
        let invisible = firstChild(node, localName: "invisible").map(decodedText) == "1"
        if let daysNode = firstChild(node, localName: "days") {
            let dueDays = firstChild(daysNode, localName: "due-days").map(decodedText).flatMap { Int($0) } ?? 0
            let discDays = firstChild(daysNode, localName: "disc-days").map(decodedText).flatMap { Int($0) } ?? 0
            let discount = firstChild(daysNode, localName: "discount").map(decodedText).flatMap(rational) ?? .zero
            return BillTerm(
                guid: guid,
                name: name,
                description: description,
                refcount: refcount,
                invisible: invisible,
                type: .days,
                dueDays: dueDays,
                discountDays: discDays,
                discount: discount,
                cutoffDay: nil,
                parent: guidValue(node, localName: "parent")
            )
        }
        guard let proximoNode = firstChild(node, localName: "proximo") else { return nil }
        let dueDay = firstChild(proximoNode, localName: "due-day").map(decodedText).flatMap { Int($0) } ?? 0
        let discDay = firstChild(proximoNode, localName: "disc-day").map(decodedText).flatMap { Int($0) } ?? 0
        let discount = firstChild(proximoNode, localName: "discount").map(decodedText).flatMap(rational) ?? .zero
        let cutoffDay = firstChild(proximoNode, localName: "cutoff-day").map(decodedText).flatMap { Int($0) } ?? 0
        return BillTerm(
            guid: guid,
            name: name,
            description: description,
            refcount: refcount,
            invisible: invisible,
            type: .proximo,
            dueDays: dueDay,
            discountDays: discDay,
            discount: discount,
            cutoffDay: cutoffDay,
            parent: guidValue(node, localName: "parent")
        )
    }

    // MARK: - Mutating: bill terms

    @discardableResult
    func createBillTerm(
        guid: Guid,
        name: String,
        description: String,
        type: BillTermType,
        dueDays: Int,
        discountDays: Int,
        discount: Money,
        cutoffDay: Int?
    ) -> BillTerm {
        let node = Self.billTermNode(
            guid: guid,
            name: name,
            description: description,
            refcount: 0,
            invisible: false,
            type: type,
            dueDays: dueDays,
            discountDays: discountDays,
            discount: discount,
            cutoffDay: cutoffDay
        )
        addSideBySide(node)
        billTermIndex[guid] = node
        return billTermRow(node)!
    }

    func updateBillTerm(
        _ guid: Guid,
        name: String,
        description: String,
        type: BillTermType,
        dueDays: Int,
        discountDays: Int,
        discount: Money,
        cutoffDay: Int?,
        invisible: Bool
    ) {
        guard let node = billTermIndex[guid] else { return }
        setChildText(node, localName: "name", tag: "billterm:name", value: name)
        setChildText(node, localName: "desc", tag: "billterm:desc", value: description)
        setChildText(node, localName: "invisible", tag: "billterm:invisible", value: invisible ? "1" : "0")
        firstChild(node, localName: "days")?.detach()
        firstChild(node, localName: "proximo")?.detach()
        node.addChild(Self.billTermTypeNode(
            type: type,
            dueDays: dueDays,
            discountDays: discountDays,
            discount: discount,
            cutoffDay: cutoffDay
        ))
    }

    func deleteBillTerm(_ guid: Guid) {
        guard let node = billTermIndex[guid] else { return }
        node.detach()
        billTermIndex.removeValue(forKey: guid)
    }

    /// True if any invoice (customer invoice or vendor bill -- both are
    /// `gnc:GncInvoice`) still references this term.
    func billTermInUse(_ guid: Guid) -> Bool {
        children(book, localName: "GncInvoice").contains { guidValue($0, localName: "terms") == guid }
            || (children(book, localName: "GncCustomer") + children(book, localName: "GncVendor"))
            .contains { guidValue($0, localName: "terms") == guid }
            // A posted invoice stands on a hidden copy.
            || billTerms().contains { $0.parent == guid }
    }

    // MARK: - Reading: tax tables

    func taxTables() -> [TaxTable] {
        children(book, localName: "GncTaxTable").compactMap(taxTableRow)
    }

    func taxTable(_ guid: Guid) -> TaxTable? {
        taxTableIndex[guid].flatMap(taxTableRow)
    }

    private func taxTableRow(_ node: XNode) -> TaxTable? {
        guard let guid = guidValue(node, localName: "guid"),
              let name = firstChild(node, localName: "name").map(decodedText)
        else {
            return nil
        }
        let refcount = firstChild(node, localName: "refcount").map(decodedText).flatMap { Int($0) } ?? 0
        let invisible = firstChild(node, localName: "invisible").map(decodedText) == "1"
        let entries = firstChild(node, localName: "entries").map { entriesNode in
            children(entriesNode, localName: "GncTaxTableEntry").compactMap(taxTableEntryRow)
        } ?? []
        return TaxTable(guid: guid, name: name, refcount: refcount, invisible: invisible, parent: guidValue(node, localName: "parent"), entries: entries)
    }

    private func taxTableEntryRow(_ node: XNode) -> TaxTableEntry? {
        guard let accountGuid = guidValue(node, localName: "acct"),
              let typeText = firstChild(node, localName: "type").map(decodedText),
              let type = TaxTableEntryType(rawValue: typeText),
              let amount = firstChild(node, localName: "amount").map(decodedText).flatMap(rational)
        else {
            return nil
        }
        return TaxTableEntry(accountGuid: accountGuid, type: type, amount: amount)
    }

    // MARK: - Mutating: tax tables

    @discardableResult
    func createTaxTable(guid: Guid, name: String, entries: [TaxTableEntry]) -> TaxTable {
        let node = Self.taxTableNode(guid: guid, name: name, refcount: 0, invisible: false, entries: entries)
        addSideBySide(node)
        taxTableIndex[guid] = node
        return taxTableRow(node)!
    }

    /// With anything between a sales tax, or terms, and the hidden copies, GnuCash counts
    /// wrong when it reads the file, and says so.
    private func addSideBySide(_ node: XNode) {
        guard let last = children(book, localName: node.local).last?.indexInParent else { return book.addChild(node) }
        book.insertChild(node, at: last + 1)
    }

    func updateTaxTable(_ guid: Guid, name: String, invisible: Bool, entries: [TaxTableEntry]) {
        guard let node = taxTableIndex[guid] else { return }
        setChildText(node, localName: "name", tag: "taxtable:name", value: name)
        setChildText(node, localName: "invisible", tag: "taxtable:invisible", value: invisible ? "1" : "0")
        firstChild(node, localName: "entries")?.detach()
        let entriesNode = XNode(name: "taxtable:entries")
        for entry in entries {
            entriesNode.addChild(Self.taxTableEntryNode(entry))
        }
        node.addChild(entriesNode)
    }

    /// The tables that lines, customers and vendors name.
    private func namedTaxTables() -> [Guid: Int] {
        var counts: [Guid: Int] = [:]
        for (name, fields) in [("GncEntry", ["i-taxtable", "b-taxtable"]), ("GncCustomer", ["taxtable"]), ("GncVendor", ["taxtable"])] {
            for node in children(book, localName: name) {
                for field in fields { if let table = guidValue(node, localName: field) { counts[table, default: 0] += 1 } }
            }
        }
        return counts
    }

    /// Hidden copies of it count too, since a posted invoice stands on them.
    func taxTableInUse(_ guid: Guid) -> Bool {
        namedTaxTables()[guid] != nil || taxTables().contains { $0.parent == guid }
    }

    /// The terms that invoices, customers and vendors name.
    private func namedTerms() -> [Guid: Int] {
        ["GncInvoice", "GncCustomer", "GncVendor"].flatMap { children(book, localName: $0) }
            .compactMap { guidValue($0, localName: "terms") }.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    /// GnuCash counts who uses a sales tax or terms, except for the hidden copies.
    private func counting(_ change: () -> Void) {
        let hasTaxes = !taxTableIndex.isEmpty, hasTerms = !billTermIndex.isEmpty
        let before = (hasTaxes ? namedTaxTables() : [:], hasTerms ? namedTerms() : [:])
        change()
        func count(_ index: [Guid: XNode], _ prefix: String, _ before: [Guid: Int], _ after: [Guid: Int]) {
            for (guid, node) in index {
                let difference = (after[guid] ?? 0) - (before[guid] ?? 0)
                guard difference != 0, text(node, "invisible") != "1" else { continue }
                setChildText(
                    node, localName: "refcount", tag: "\(prefix):refcount", value: String(max(0, (Int(text(node, "refcount")) ?? 0) + difference)))
            }
        }
        if hasTaxes { count(taxTableIndex, "taxtable", before.0, namedTaxTables()) }
        if hasTerms { count(billTermIndex, "billterm", before.1, namedTerms()) }
    }

    /// A posted invoice keeps the terms it had, in a hidden copy.
    func freezeTerms(of document: Guid, ids: any IDGenerator) {
        guard let node = documentNode(document), let terms = guidValue(node, localName: "terms").flatMap(billTerm), terms.parent == nil,
              let own = billTermIndex[terms.guid] else { return }
        counting {
            var copy = guidValue(own, localName: "child").flatMap(billTerm).flatMap { $0.isSame(as: terms) ? $0.guid : nil }
            if copy == nil {
                let guid = ids.guid(), place = terms.type == .days ? "days" : "proximo"
                let new = Self.billTermNode(
                    guid: guid, name: terms.name, description: terms.description, refcount: 0, invisible: true, type: terms.type,
                    dueDays: terms.dueDays, discountDays: terms.discountDays, discount: terms.discount, cutoffDay: terms.cutoffDay)
                insert(leaf("billterm:parent", terms.guid.rawValue, attributes: ["type": "guid"]), into: new, before: place)
                addSideBySide(new)
                billTermIndex[guid] = new
                firstChild(own, localName: "child")?.detach()
                insert(leaf("billterm:child", guid.rawValue, attributes: ["type": "guid"]), into: own, before: place)
                copy = guid
            }
            if let copy { set(node, "invoice", "terms", copy.rawValue, in: Self.documentOrder, type: "guid") }
        }
    }

    /// Back to the ones that can be chosen, where they are still the same.
    private func thawTerms(of node: XNode) {
        guard let terms = guidValue(node, localName: "terms").flatMap(billTerm), let parent = terms.parent.flatMap(billTerm),
              parent.isSame(as: terms) else { return }
        counting { set(node, "invoice", "terms", parent.guid.rawValue, in: Self.documentOrder, type: "guid") }
    }

    /// Its lines get hidden copies of their taxes, which stay as they are now.
    func freezeTaxes(of document: Guid, ids: any IDGenerator) {
        counting {
            for (line, name, table) in taxedLines(of: document) where table.parent == nil {
                setChildText(line, localName: name, tag: "entry:\(name)", value: copy(of: table, ids: ids).rawValue)
            }
        }
    }

    /// Back to the ones that can be chosen, where the rate is still the same.
    private func thawTaxes(of document: Guid) {
        counting {
            for (line, name, table) in taxedLines(of: document) {
                guard let parent = table.parent.flatMap(taxTable), parent.entries == table.entries else { continue }
                setChildText(line, localName: name, tag: "entry:\(name)", value: parent.guid.rawValue)
            }
        }
    }

    private func taxedLines(of document: Guid) -> [(line: XNode, name: String, table: TaxTable)] {
        // One line can be on a bill and on an invoice, with a tax for each.
        entryNodes(of: document).compactMap { line in
            let name = guidValue(line, localName: "invoice") == document ? "i-taxtable" : "b-taxtable"
            return guidValue(line, localName: name).flatMap(taxTable).map { (line, name, $0) }
        }
    }

    /// The one there is, unless the rate has changed since.
    private func copy(of table: TaxTable, ids: any IDGenerator) -> Guid {
        guard let node = taxTableIndex[table.guid] else { return table.guid }
        if let known = guidValue(node, localName: "child").flatMap(taxTable), known.entries == table.entries { return known.guid }
        let guid = ids.guid()
        let new = Self.taxTableNode(guid: guid, name: table.name, refcount: 0, invisible: true, entries: table.entries)
        insert(leaf("taxtable:parent", table.guid.rawValue, attributes: ["type": "guid"]), into: new, before: "entries")
        addSideBySide(new)
        taxTableIndex[guid] = new
        firstChild(node, localName: "child")?.detach()
        insert(leaf("taxtable:child", guid.rawValue, attributes: ["type": "guid"]), into: node, before: "entries")
        return guid
    }

    private func insert(_ new: XNode, into node: XNode, before name: String) {
        node.insertChild(new, at: firstChild(node, localName: name)?.indexInParent ?? node.children.count)
    }

    func deleteTaxTable(_ guid: Guid) {
        guard let node = taxTableIndex[guid] else { return }
        for isVendors in [false, true] where usualTax(ofVendors: isVendors) == guid { setUsualTax(nil, ofVendors: isVendors) }
        node.detach()
        taxTableIndex.removeValue(forKey: guid)
    }

    // MARK: - Building new nodes

    private static let namespaceAttributes: [String: String] = [
        "xmlns:gnc": "http://www.gnucash.org/XML/gnc",
        "xmlns:act": "http://www.gnucash.org/XML/act",
        "xmlns:book": "http://www.gnucash.org/XML/book",
        "xmlns:cd": "http://www.gnucash.org/XML/cd",
        "xmlns:cmdty": "http://www.gnucash.org/XML/cmdty",
        "xmlns:price": "http://www.gnucash.org/XML/price",
        "xmlns:slot": "http://www.gnucash.org/XML/slot",
        "xmlns:split": "http://www.gnucash.org/XML/split",
        "xmlns:trn": "http://www.gnucash.org/XML/trn",
        "xmlns:ts": "http://www.gnucash.org/XML/ts",
    ]

    private static func accountNode(
        guid: Guid,
        name: String,
        type: String,
        parentGuid: Guid?,
        code: String,
        description: String,
        hidden: Bool,
        placeholder: Bool,
        currency: CurrencyInfo?
    ) -> XNode {
        let node = XNode(name: "gnc:account", attributes: ["version": "2.0.0"])
        node.addChild(leaf("act:name", name))
        node.addChild(leaf("act:id", guid.rawValue, attributes: ["type": "guid"]))
        let typeNode = leaf("act:type", type)
        node.addChild(typeNode)
        if type != "ROOT", let currency { addCurrency(currency, to: node, after: typeNode) }
        if let parentGuid {
            node.addChild(leaf("act:parent", parentGuid.rawValue, attributes: ["type": "guid"]))
        }
        if hidden || placeholder {
            let slots = XNode(name: "act:slots")
            if placeholder { slots.addChild(booleanSlotNode(key: "placeholder")) }
            if hidden { slots.addChild(booleanSlotNode(key: "hidden")) }
            node.addChild(slots)
        }
        node.addChild(leaf("act:code", code))
        node.addChild(leaf("act:description", description))
        return node
    }

    private static func booleanSlotNode(key: String) -> XNode {
        let slot = XNode(name: "slot")
        slot.addChild(leaf("slot:key", key))
        slot.addChild(leaf("slot:value", "true", attributes: ["type": "string"]))
        return slot
    }

    private func findSlot(_ slots: XNode, key: String) -> XNode? {
        children(slots, localName: "slot").first {
            firstChild($0, localName: "key").map(decodedText) == key
        }
    }

    private func readStringSlot(_ owner: XNode, key: String) -> String? {
        guard let slots = firstChild(owner, localName: "slots"),
              let slot = findSlot(slots, key: key)
        else {
            return nil
        }
        return firstChild(slot, localName: "value").map(decodedText)
    }

    private func setStringSlot(_ slots: XNode, key: String, value: String?) {
        let existing = findSlot(slots, key: key)
        guard let value else {
            existing?.detach()
            return
        }
        if let existing {
            firstChild(existing, localName: "value")?.text = escapeXml(value)
            return
        }
        let slot = XNode(name: "slot")
        slot.addChild(leaf("slot:key", key))
        slot.addChild(leaf("slot:value", value, attributes: ["type": "string"]))
        slots.addChild(slot)
    }

    private func readNumericSlot(_ owner: XNode, key: String) -> Money? {
        guard let slots = firstChild(owner, localName: "slots"),
              let slot = findSlot(slots, key: key),
              let valueNode = firstChild(slot, localName: "value")
        else {
            return nil
        }
        return rational(decodedText(valueNode))
    }

    private func setNumericSlot(_ slots: XNode, key: String, value: Money?) {
        let existing = findSlot(slots, key: key)
        guard let value else {
            existing?.detach()
            return
        }
        let valueText = "\(value.num)/\(value.denom)"
        if let existing {
            firstChild(existing, localName: "value")?.text = escapeXml(valueText)
            return
        }
        let slot = XNode(name: "slot")
        slot.addChild(leaf("slot:key", key))
        slot.addChild(leaf("slot:value", valueText, attributes: ["type": "numeric"]))
        slots.addChild(slot)
    }

    private func setBooleanSlot(_ slots: XNode, key: String, value: Bool) {
        let existing = children(slots, localName: "slot").first {
            firstChild($0, localName: "key").map(decodedText) == key
        }
        if !value {
            existing?.detach()
            return
        }
        if let existing {
            if let valueNode = firstChild(existing, localName: "value") {
                valueNode.text = "true"
            }
            return
        }
        slots.addChild(Self.booleanSlotNode(key: key))
    }

    private func setChildText(_ parent: XNode, localName: String, tag: String, value: String) {
        if let existing = firstChild(parent, localName: localName) {
            existing.children = []
            existing.text = escapeXml(value)
            return
        }
        parent.addChild(leaf(tag, value))
    }

    /// A day as GnuCash writes it. Midnight would be the day before in America.
    private static func timestamp(_ day: String) -> String { "\(day) 10:59:00 +0000" }

    /// The day by itself, which GnuCash prefers to the moment.
    private static func postedDaySlot(_ day: String) -> XNode {
        let slot = XNode(name: "slot")
        slot.addChild(leaf("slot:key", "date-posted"))
        let value = XNode(name: "slot:value", attributes: ["type": "gdate"])
        value.addChild(leaf("gdate", day))
        slot.addChild(value)
        return slot
    }

    private static func transactionNode(
        guid: Guid,
        date: String,
        description: String,
        splits: [(guid: Guid, accountGuid: Guid, value: Money)],
        currency: CurrencyInfo?,
        quantities: [Guid: Money] = [:]
    ) -> XNode {
        let node = XNode(name: "gnc:transaction", attributes: ["version": "2.0.0"])
        node.addChild(leaf("trn:id", guid.rawValue, attributes: ["type": "guid"]))
        if let currency { node.addChild(currencyNode("trn:currency", currency.code)) }

        let postedDate = XNode(name: "trn:date-posted")
        postedDate.addChild(leaf("ts:date", Self.timestamp(date)))
        node.addChild(postedDate)
        let enteredDate = XNode(name: "trn:date-entered")
        enteredDate.addChild(leaf("ts:date", Self.timestamp(date)))
        node.addChild(enteredDate)

        node.addChild(leaf("trn:description", description))
        let slots = XNode(name: "trn:slots")
        slots.addChild(postedDaySlot(date))
        node.addChild(slots)

        let splitsNode = XNode(name: "trn:splits")
        for split in splits { splitsNode.addChild(splitNode(split, quantities[split.guid])) }
        node.addChild(splitsNode)
        return node
    }

    /// What a transaction is in.
    func currency(of transaction: Guid) -> String? {
        transactionIndex[transaction].flatMap { firstChild($0.peek, localName: "currency") }.flatMap { firstChild($0, localName: "id") }.map(decodedText)
    }

    func setCurrency(_ code: String, of transaction: Guid) {
        guard let node = transactionIndex[transaction], currency(of: transaction) != code else { return }
        invalidateTransactionsCache()
        Self.set(code, on: node)
    }

    private static func set(_ code: String, on node: XNode) {
        let new = currencyNode("trn:currency", code)
        guard let old = node.children.first(where: { $0.local == "currency" }) else { return node.insertChild(new, at: 1) }
        let place = old.indexInParent ?? 1
        old.detach()
        node.insertChild(new, at: place)
    }

    private static func splitNode(_ split: (guid: Guid, accountGuid: Guid, value: Money), _ quantity: Money? = nil) -> XNode {
        let splitNode = XNode(name: "trn:split")
        splitNode.addChild(leaf("split:id", split.guid.rawValue, attributes: ["type": "guid"]))
        splitNode.addChild(leaf("split:reconciled-state", "n"))
        let valueText = "\(split.value.num)/\(split.value.denom)"
        splitNode.addChild(leaf("split:value", valueText))
        splitNode.addChild(leaf("split:quantity", quantity.map { "\($0.num)/\($0.denom)" } ?? valueText))
        splitNode.addChild(leaf("split:account", split.accountGuid.rawValue, attributes: ["type": "guid"]))
        return splitNode
    }

    /// Field order mirrors the real writer
    /// (`gnc-bill-term-xml-v2.cpp`'s `billterm_dom_tree_create`): guid,
    /// name, desc, refcount, invisible, then the days-or-proximo wrapper.
    /// `billterm:slots`/`billterm:child`/`billterm:parent` are never
    /// written here (nothing sets them yet), but survive untouched on a
    /// real file that already has them, since `updateBillTerm` only edits
    /// the specific children it knows about.
    private static func billTermNode(
        guid: Guid,
        name: String,
        description: String,
        refcount: Int,
        invisible: Bool,
        type: BillTermType,
        dueDays: Int,
        discountDays: Int,
        discount: Money,
        cutoffDay: Int?
    ) -> XNode {
        let node = XNode(name: "gnc:GncBillTerm", attributes: ["version": "2.0.0"])
        node.addChild(leaf("billterm:guid", guid.rawValue, attributes: ["type": "guid"]))
        node.addChild(leaf("billterm:name", name))
        node.addChild(leaf("billterm:desc", description))
        node.addChild(leaf("billterm:refcount", String(refcount)))
        node.addChild(leaf("billterm:invisible", invisible ? "1" : "0"))
        node.addChild(billTermTypeNode(
            type: type,
            dueDays: dueDays,
            discountDays: discountDays,
            discount: discount,
            cutoffDay: cutoffDay
        ))
        return node
    }

    /// The `billterm:days` or `billterm:proximo` wrapper -- exactly one of
    /// the two real GnuCash writes, chosen by `type`, never both.
    private static func billTermTypeNode(
        type: BillTermType,
        dueDays: Int,
        discountDays: Int,
        discount: Money,
        cutoffDay: Int?
    ) -> XNode {
        let discountText = "\(discount.num)/\(discount.denom)"
        switch type {
        case .days:
            let days = XNode(name: "billterm:days")
            days.addChild(leaf("bt-days:due-days", String(dueDays)))
            days.addChild(leaf("bt-days:disc-days", String(discountDays)))
            days.addChild(leaf("bt-days:discount", discountText))
            return days
        case .proximo:
            let proximo = XNode(name: "billterm:proximo")
            proximo.addChild(leaf("bt-prox:due-day", String(dueDays)))
            proximo.addChild(leaf("bt-prox:disc-day", String(discountDays)))
            proximo.addChild(leaf("bt-prox:discount", discountText))
            proximo.addChild(leaf("bt-prox:cutoff-day", String(cutoffDay ?? 0)))
            return proximo
        }
    }

    /// Field order mirrors the real writer (`gnc-tax-table-xml-v2.cpp`):
    /// guid, name, refcount, invisible, entries. `taxtable:slots`/
    /// `taxtable:child`/`taxtable:parent` are never written here, for the
    /// same reason as `billTermNode` above.
    private static func taxTableNode(
        guid: Guid,
        name: String,
        refcount: Int,
        invisible: Bool,
        entries: [TaxTableEntry]
    ) -> XNode {
        let node = XNode(name: "gnc:GncTaxTable", attributes: ["version": "2.0.0"])
        node.addChild(leaf("taxtable:guid", guid.rawValue, attributes: ["type": "guid"]))
        node.addChild(leaf("taxtable:name", name))
        node.addChild(leaf("taxtable:refcount", String(refcount)))
        node.addChild(leaf("taxtable:invisible", invisible ? "1" : "0"))
        let entriesNode = XNode(name: "taxtable:entries")
        for entry in entries {
            entriesNode.addChild(taxTableEntryNode(entry))
        }
        node.addChild(entriesNode)
        return node
    }

    /// `gnc:GncTaxTableEntry`, nested inline inside `taxtable:entries` --
    /// real GnuCash never gives this its own guid (confirmed against
    /// `gnc-tax-table-xml-v2.cpp`), so there is nothing to index.
    private static func taxTableEntryNode(_ entry: TaxTableEntry) -> XNode {
        let node = XNode(name: "gnc:GncTaxTableEntry")
        node.addChild(leaf("tte:acct", entry.accountGuid.rawValue, attributes: ["type": "guid"]))
        node.addChild(leaf("tte:amount", "\(entry.amount.num)/\(entry.amount.denom)"))
        node.addChild(leaf("tte:type", entry.type.rawValue))
        return node
    }

    // MARK: - Building new nodes: scheduled transactions

    /// A `Template Root` or per-schedule template account: `gnc:account`
    /// in the shared `"template"/"template"` commodity, `commodity-scu`
    /// 1 -- never a real posting account, so it never shows up in
    /// `accounts()`'s scan of `book`'s direct children.
    private static func templateAccountNode(guid: Guid, name: String, type: String, parentGuid: Guid?) -> XNode {
        let node = XNode(name: "gnc:account", attributes: ["version": "2.0.0"])
        node.addChild(leaf("act:name", name))
        node.addChild(leaf("act:id", guid.rawValue, attributes: ["type": "guid"]))
        node.addChild(leaf("act:type", type))
        let commodity = XNode(name: "act:commodity")
        commodity.addChild(leaf("cmdty:space", "template"))
        commodity.addChild(leaf("cmdty:id", "template"))
        node.addChild(commodity)
        node.addChild(leaf("act:commodity-scu", "1"))
        if let parentGuid {
            node.addChild(leaf("act:parent", parentGuid.rawValue, attributes: ["type": "guid"]))
        }
        return node
    }

    /// One template split: posts a zero amount to the template account
    /// (GnuCash never lets a template transaction affect a real balance),
    /// and carries the real account and signed fixed amount in a
    /// `sched-xaction` KVP frame with exactly five sub-keys, in this
    /// order, always all five -- the unused side's formula is an empty
    /// string and its numeric is the literal `"0/1"`, never omitted.
    private static func templateSplitNode(
        guid: Guid,
        templateAccountGuid: Guid,
        realAccountGuid: Guid,
        value: Money,
        formula: ScheduledFormula?,
        fraction: Int64
    ) -> XNode {
        let node = XNode(name: "trn:split")
        node.addChild(leaf("split:id", guid.rawValue, attributes: ["type": "guid"]))
        node.addChild(leaf("split:reconciled-state", "n"))
        node.addChild(leaf("split:value", "0/\(fraction)"))
        node.addChild(leaf("split:quantity", "0/1"))
        node.addChild(leaf("split:account", templateAccountGuid.rawValue, attributes: ["type": "guid"]))

        let isDebit = value.num >= 0
        let magnitude = isDebit ? value : value.negated()
        let plain = (try? magnitude.formatted(fraction: fraction)) ?? "0"
        let debit = formula?.debit ?? (isDebit ? plain : ""), credit = formula?.credit ?? (isDebit ? "" : plain)
        // Beside a formula GnuCash finds the number itself.
        let numericText = formula == nil ? "\(magnitude.num)/\(magnitude.denom)" : "0/1"

        let frame = XNode(name: "slot:value", attributes: ["type": "frame"])
        frame.addChild(kvpSlot("account", leaf("slot:value", realAccountGuid.rawValue, attributes: ["type": "guid"])))
        frame.addChild(kvpSlot(
            "credit-formula",
            leaf("slot:value", credit, attributes: ["type": "string"])
        ))
        frame.addChild(kvpSlot(
            "credit-numeric",
            leaf("slot:value", isDebit ? "0/1" : numericText, attributes: ["type": "numeric"])
        ))
        frame.addChild(kvpSlot(
            "debit-formula",
            leaf("slot:value", debit, attributes: ["type": "string"])
        ))
        frame.addChild(kvpSlot(
            "debit-numeric",
            leaf("slot:value", isDebit ? numericText : "0/1", attributes: ["type": "numeric"])
        ))

        let splitSlots = XNode(name: "split:slots")
        splitSlots.addChild(kvpSlot("sched-xaction", frame))
        node.addChild(splitSlots)
        return node
    }

    private static func kvpSlot(_ key: String, _ value: XNode) -> XNode {
        let slot = XNode(name: "slot")
        slot.addChild(leaf("slot:key", key))
        slot.addChild(value)
        return slot
    }

    /// A schedule's template transaction: dated and described from the
    /// schedule itself (`start`/`name`), never from "today" -- it is never
    /// posted on its own, only copied from when a due instance is approved.
    private static func templateTransactionNode(
        guid: Guid,
        currencyCode: String,
        start: String,
        name: String,
        splitNodes: [XNode]
    ) -> XNode {
        let node = XNode(name: "gnc:transaction", attributes: ["version": "2.0.0"])
        node.addChild(leaf("trn:id", guid.rawValue, attributes: ["type": "guid"]))
        let currency = XNode(name: "trn:currency")
        currency.addChild(leaf("cmdty:space", "CURRENCY"))
        currency.addChild(leaf("cmdty:id", currencyCode))
        node.addChild(currency)
        let posted = XNode(name: "trn:date-posted")
        posted.addChild(leaf("ts:date", Self.timestamp(start)))
        node.addChild(posted)
        let entered = XNode(name: "trn:date-entered")
        entered.addChild(leaf("ts:date", Self.timestamp(start)))
        node.addChild(entered)
        node.addChild(leaf("trn:description", name))
        let splits = XNode(name: "trn:splits")
        for splitNode in splitNodes { splits.addChild(splitNode) }
        node.addChild(splits)
        return node
    }

    /// `<tag><gdate>YYYY-MM-DD</gdate></tag>` -- GnuCash's date-only
    /// wrapper, used by `sx:start`/`sx:last`/`sx:end`/`recurrence:start`.
    private static func gdateNode(tag: String, date: String) -> XNode {
        let node = XNode(name: tag)
        node.addChild(leaf("gdate", date))
        return node
    }

    /// `<gnc:schedxaction version="2.0.0">` in the web's exact child
    /// order: id, name, enabled, autoCreate, autoCreateNotify,
    /// advanceCreateDays, advanceRemindDays, instanceCount, start,
    /// [num-occur+rem-occur OR end -- mutually exclusive, omitted if no
    /// end], templ-acct, schedule > gnc:recurrence.
    private static func schedxactionNode(
        guid: Guid,
        name: String,
        enabled: Bool,
        autoCreate: Bool,
        autoCreateNotify: Bool,
        advanceCreateDays: Int,
        advanceRemindDays: Int,
        start: String,
        end: ScheduledEnd?,
        templateAccountGuid: Guid,
        recurrences: [Recurrence]
    ) -> XNode {
        let node = XNode(name: "gnc:schedxaction", attributes: ["version": "2.0.0"])
        node.addChild(leaf("sx:id", guid.rawValue, attributes: ["type": "guid"]))
        node.addChild(leaf("sx:name", name))
        node.addChild(leaf("sx:enabled", enabled ? "y" : "n"))
        node.addChild(leaf("sx:autoCreate", autoCreate ? "y" : "n"))
        node.addChild(leaf("sx:autoCreateNotify", autoCreateNotify ? "y" : "n"))
        node.addChild(leaf("sx:advanceCreateDays", String(advanceCreateDays)))
        node.addChild(leaf("sx:advanceRemindDays", String(advanceRemindDays)))
        node.addChild(leaf("sx:instanceCount", "0"))
        node.addChild(gdateNode(tag: "sx:start", date: start))
        for one in endNodes(end) { node.addChild(one) }
        node.addChild(leaf("sx:templ-acct", templateAccountGuid.rawValue, attributes: ["type": "guid"]))

        node.addChild(scheduleNode(recurrences))
        return node
    }

    private static func endNodes(_ end: ScheduledEnd?) -> [XNode] {
        switch end {
        case .occurrences(let count): [leaf("sx:num-occur", String(count)), leaf("sx:rem-occur", String(count))]
        case .date(let date): [gdateNode(tag: "sx:end", date: date)]
        case nil: []
        }
    }

    private static func scheduleNode(_ recurrences: [Recurrence]) -> XNode {
        let schedule = XNode(name: "sx:schedule")
        for one in recurrences {
            let node = XNode(name: "gnc:recurrence", attributes: ["version": "1.0.0"])
            node.addChild(leaf("recurrence:mult", String(one.multiplier)))
            node.addChild(leaf("recurrence:period_type", one.periodType.xmlValue))
            node.addChild(gdateNode(tag: "recurrence:start", date: one.start))
            if one.weekendAdjust != .none { node.addChild(leaf("recurrence:weekend_adj", one.weekendAdjust.rawValue)) }
            schedule.addChild(node)
        }
        return schedule
    }

    // MARK: - Tree helpers

    private func children(_ node: XNode, localName name: String) -> [XNode] {
        node.children.filter { $0.local == name }
    }

    private func firstChild(_ node: XNode, localName name: String) -> XNode? {
        node.children.first { $0.local == name }
    }

    private func decodedText(_ node: XNode) -> String {
        decodeXmlEntities(node.text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func guidValue(_ node: XNode, localName name: String) -> Guid? {
        firstChild(node, localName: name).flatMap { Guid(decodedText($0)) }
    }

    private func rational(_ text: String) -> Money? { parseRational(text) }
}

private func findDescendant(_ node: XNode, localName name: String) -> XNode? {
    for child in node.children {
        if child.local == name { return child }
        if let found = findDescendant(child, localName: name) { return found }
    }
    return nil
}

private func leaf(_ name: String, _ value: String, attributes: [String: String] = [:]) -> XNode {
    let node = XNode(name: name, attributes: attributes)
    node.text = escapeXml(value)
    return node
}

// MARK: - What a transaction list leaves out

/// An account kept in something else than the book's currency, such as euros or
/// shares, with each split's amount in that unit.
public struct ForeignAccount: Equatable, Sendable {
    public let code: String
    public let isCurrency: Bool
    public internal(set) var amounts: [Guid: Money]
}

extension XMLBookDocument {
    func foreignAccounts() -> [Guid: ForeignAccount] {
        guard let own = currency()?.code else { return [:] }
        var found: [Guid: ForeignAccount] = [:]
        for node in children(book, localName: "account") {
            guard let guid = guidValue(node, localName: "id"),
                  let commodity = firstChild(node, localName: "commodity"),
                  let space = firstChild(commodity, localName: "space").map(decodedText),
                  let code = firstChild(commodity, localName: "id").map(decodedText)
            else { continue }
            // GnuCash 4 and older wrote ISO4217 for what is now CURRENCY.
            let isCurrency = space == "CURRENCY" || space == "ISO4217"
            if !isCurrency || code != own {
                found[guid] = ForeignAccount(code: code, isCurrency: isCurrency, amounts: [:])
            }
        }
        guard !found.isEmpty else { return found }
        for transaction in transactions() {
            for split in transaction.splits where found[split.accountGuid] != nil {
                guard let guid = split.guid, let quantity = split.quantity else { continue }
                found[split.accountGuid]?.amounts[guid] = quantity
            }
        }
        return found
    }

    /// The book's own currency first, and then whatever else an account is kept in, with the names of shares.
    func unitsInUse() -> [(ref: CommodityRef, name: String)] {
        guard let code = currency()?.code else { return [] }
        func ref(_ node: XNode) -> CommodityRef? {
            firstChild(node, localName: "id").map { CommodityRef(space: firstChild(node, localName: "space").map(decodedText) ?? "", id: decodedText($0)).today }
        }
        var names: [CommodityRef: String] = [:]
        for node in children(book, localName: "commodity") {
            if let ref = ref(node), ref.space != "CURRENCY" { names[ref] = firstChild(node, localName: "name").map(decodedText) ?? "" }
        }
        let base = CommodityRef(space: "CURRENCY", id: code)
        let others = Set(children(book, localName: "account").compactMap { firstChild($0, localName: "commodity").flatMap(ref) })
            .union(BusinessKind.allCases.flatMap(owners).compactMap(\.currency).map { CommodityRef(space: "CURRENCY", id: $0) }).subtracting([base]).filter { $0.space != "template" }
        // Currencies before shares.
        return [(base, "")] + others.sorted { ($0.space == "CURRENCY" ? 0 : 1, $0.id, $0.space) < ($1.space == "CURRENCY" ? 0 : 1, $1.id, $1.space) }.map { ($0, names[$0] ?? "") }
    }

    /// Nil when every account is in the book's own currency.
    func foreignUnits() -> ForeignUnits? {
        let foreign = foreignAccounts()
        guard !foreign.isEmpty, let code = currency()?.code else { return nil }
        let base = CommodityRef(space: "CURRENCY", id: code)
        func unit(_ node: XNode, _ name: String) -> CommodityRef? {
            guard let found = firstChild(node, localName: name), let id = firstChild(found, localName: "id") else { return nil }
            return CommodityRef(space: firstChild(found, localName: "space").map(decodedText) ?? "", id: decodedText(id)).today
        }
        var units: [Guid: CommodityRef] = [:], amounts: [Guid: Money] = [:], own: Set<Guid> = [], turned: [Guid: Money] = [:], currencies: [Guid: CommodityRef] = [:]
        for node in children(book, localName: "account") {
            if let guid = guidValue(node, localName: "id"), foreign[guid] != nil { units[guid] = unit(node, "commodity") }
        }
        for (id, account) in foreign where units[id] != nil { amounts.merge(account.amounts) { one, _ in one } }
        for transaction in transactions() {
            var touches = false
            for split in transaction.splits {
                if units[split.accountGuid] != nil {
                    touches = true
                } else if let guid = split.guid, let quantity = split.quantity, quantity != split.value, quantity.normalized() != split.value.normalized() {
                    turned[guid] = quantity
                }
            }
            guard touches || transaction.splits.contains(where: { $0.guid.map { turned[$0] != nil } ?? false }),
                  let currency = transactionIndex[transaction.guid].flatMap({ unit($0.peek, "currency") }) else { continue }
            if currency == base { own.insert(transaction.guid) } else { currencies[transaction.guid] = currency }
        }
        return ForeignUnits(base: base, units: units, amounts: amounts, own: own, turned: turned, currencies: currencies, exchange: Exchange(prices().map(BookStore.toPrice)))
    }

    /// The check number and the notes.
    func numberAndNotes(of transaction: Guid) -> (number: String, notes: String) {
        guard let node = transactionIndex[transaction]?.peek else { return ("", "") }
        return (number(of: node), slotText(node, key: "notes") ?? "")
    }

    /// All that a report file may see, taken out of the book.
    func schemeBook(now: Int) -> SchemeBook? {
        guard let root = accounts().first(where: { $0.type == "ROOT" && $0.parentGuid == nil && $0.name != "Template Root" })?.guid else { return nil }
        var templates: Set<Guid> = Set(accounts().filter { $0.type == "ROOT" && $0.guid != root }.map(\.guid))
        for account in accounts() where account.parentGuid.map(templates.contains) == true { templates.insert(account.guid) }
        let own = currency()?.code ?? "USD"
        let accounts = accounts().filter { !templates.contains($0.guid) }.map { row -> SchemeBook.Account in
            let node = accountIndex[row.guid]
            return SchemeBook.Account(
                guid: row.guid, name: row.name, type: row.type, parent: row.parentGuid, code: row.code, description: row.description, notes: notes(ofAccount: row.guid),
                color: node.flatMap { readStringSlot($0, key: "color") } ?? "", isHidden: row.hidden, isPlaceholder: row.placeholder,
                isTaxRelated: node.flatMap { readStringSlot($0, key: "tax-related") } == "1",
                commodity: node.flatMap { readCommodityRef($0, localName: "commodity") } ?? CommodityRef(space: "CURRENCY", id: own))
        }
        let entries = children(book, localName: "transaction").compactMap { node -> SchemeBook.Transaction? in
            guard let row = transactionRow(node) else { return nil }
            return SchemeBook.Transaction(row: row, more: node.folded.map { .bytes($0.bytes) } ?? .known(Self.rest(of: node)))
        }
        let prices = prices().map { SchemeBook.Price(guid: $0.guid, commodity: $0.commodity, currency: $0.currency, time: SchemeDates.time($0.date) ?? 0, value: $0.value) }
        return SchemeBook(root: root, accounts: accounts, transactions: entries, securities: securities(), prices: prices, currency: own, business: ownBusiness(), lots: schemeLots(), budgets: budgets().map { budget in
            let cells = budgetCells(budget.guid)
            let periods = (0..<budget.periodCount).compactMap { place in (try? periodRange(budget, periodIndex: place)).map { (from: $0.start, to: $0.end) } }
            return SchemeBook.Budget(guid: budget.guid, name: budget.name, description: budget.description, periods: periods, amounts: cells.amounts, notes: cells.notes)
        }, now: now)
    }

    private func schemeLots() -> [SchemeBook.Lot] {
        accounts().flatMap { account -> [SchemeBook.Lot] in
            guard let node = accountIndex[account.guid], let lots = firstChild(node, localName: "lots") else { return [] }
            return children(lots, localName: "lot").compactMap { lot in
                guard let id = guidValue(lot, localName: "id") else { return nil }
                func slot(_ key: String) -> String {
                    firstChild(lot, localName: "slots").flatMap { findSlot($0, key: key) }.flatMap { firstChild($0, localName: "value") }.map(decodedText) ?? ""
                }
                return SchemeBook.Lot(guid: id, account: account.guid, title: slot("title"), notes: slot("notes"))
            }
        }
    }

    static func rest(of bytes: Data) -> SchemeBook.Rest { (try? parseXMLTree(bytes, folding: false).children.first).map(rest) ?? .init() }

    private static func rest(of node: XNode) -> SchemeBook.Rest {
        func child(_ node: XNode, _ name: String) -> XNode? { node.children.first { $0.local == name } }
        func text(_ node: XNode?) -> String? { node.map { decodeXmlEntities($0.text).trimmingCharacters(in: .whitespacesAndNewlines) } }
        var rest = SchemeBook.Rest()
        rest.entered = text(child(node, "date-entered").flatMap { child($0, "date") }).flatMap(SchemeDates.time) ?? 0
        if let currency = child(node, "currency"), let space = text(child(currency, "space")), let id = text(child(currency, "id")) { rest.currency = CommodityRef(space: space, id: id) }
        rest.kind = text(child(node, "slots")?.children.first { text(child($0, "key")) == "trans-txn-type" }.flatMap { child($0, "value") }) ?? ""
        for split in child(node, "splits")?.children ?? [] {
            guard let guid = text(child(split, "id")).flatMap(Guid.init) else { continue }
            if let action = text(child(split, "action")), !action.isEmpty { rest.actions[guid] = action }
            if let lot = text(child(split, "lot")).flatMap(Guid.init) { rest.lots[guid] = lot }
        }
        return rest
    }

    func details(of transaction: Guid) -> TransactionDetails {
        guard let node = transactionIndex[transaction]?.peek else { return TransactionDetails() }
        let entered = firstChild(node, localName: "date-entered").flatMap { firstChild($0, localName: "date") }.map(decodedText) ?? ""
        return TransactionDetails(
            number: number(of: node), notes: slotText(node, key: "notes") ?? "", entered: ReportBook.localDay(entered))
    }

    /// Tells GnuCash and the reports that an entry closes the books.
    func markClosing(_ transaction: Guid) {
        guard let node = transactionIndex[transaction], let slots = firstChild(node, localName: "slots") else { return }
        invalidateTransactionsCache()
        slots.insertChild(Self.kvpSlot("book_closing", leaf("slot:value", "1", attributes: ["type": "integer"])), at: 0)
    }

    /// Entries that only move a finished year's profit into equity.
    func closingTransactions() -> Set<Guid> {
        Set(transactions().lazy.filter(\.isClosing).map(\.guid))
    }

    private func slotText(_ transaction: XNode, key: String) -> String? {
        firstChild(transaction, localName: "slots")
            .flatMap { children($0, localName: "slot").first { firstChild($0, localName: "key").map(decodedText) == key } }
            .flatMap { firstChild($0, localName: "value") }
            .map(decodedText)
    }
}

extension BookStore {
    public func foreignAccounts() throws -> [Guid: ForeignAccount] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.foreignAccounts()
    }

    /// What a transaction is in, where that is known.
    public func currency(of transaction: Guid) throws -> String? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.currency(of: transaction)
    }

    public func numberAndNotes(of transaction: Guid) throws -> (number: String, notes: String) {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.numberAndNotes(of: transaction)
    }

    public func closingTransactions() throws -> Set<Guid> {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.closingTransactions()
    }
}

// MARK: - Customers, vendors, invoices and bills

/// Written the way GnuCash 5.5 itself writes them, element by element.
extension XMLBookDocument {
    struct OwnerRow {
        let guid: Guid
        let kind: BusinessKind
        let fields: PartnerFields
        let number: String
        let terms: Guid?
        /// What new invoices are in.
        let currency: String?
    }

    struct DocumentRow {
        let guid: Guid
        let kind: BusinessKind
        let number: String
        let owner: Guid
        let job: Guid?
        let opened: String
        let posted: String?
        let reference: String
        let notes: String
        let currency: String
        let terms: Guid?
        /// What a person said, while it is not posted.
        let due: String?
        let isCreditNote: Bool
        let transaction: Guid?
        let lot: Guid?
        let account: Guid?
        /// The customer, or the job, who is to pay for what is on a bill or voucher.
        let chargeTo: Guid?
        /// A page on the web, or a file on a computer.
        let link: String
    }

    private static let ownerOrder = [
        "guid", "name", "id", "addr", "shipaddr", "notes", "terms", "taxincluded", "active", "discount", "credit",
        "currency", "use-tt", "taxtable", "slots",
    ]
    private static let employeeOrder = [
        "guid", "username", "id", "addr", "language", "acl", "active", "workday", "rate", "currency", "ccard", "slots",
    ]
    private static let addressOrder = ["name", "addr1", "addr2", "addr3", "addr4", "phone", "fax", "email"]
    private static let documentOrder = [
        "guid", "id", "owner", "opened", "posted", "terms", "billing_id", "notes", "active", "posttxn", "postlot",
        "postacc", "currency", "charge-amt", "billto", "slots",
    ]
    private static let entryOrder = [
        "guid", "date", "entered", "description", "action", "notes", "qty", "i-acct", "i-price", "i-discount", "invoice",
        "i-disc-type", "i-disc-how", "i-taxable", "i-taxincluded", "i-taxtable", "b-acct", "b-price", "bill",
        "billable", "billto", "b-taxable", "b-taxincluded", "b-taxtable", "b-pay",
    ]

    private static func ownerTag(_ kind: BusinessKind) -> (node: String, prefix: String) {
        kind.pick(("GncCustomer", "cust"), ("GncVendor", "vendor"), ("GncEmployee", "employee"))
    }

    /// Sets it where GnuCash puts it. Nothing takes it away.
    private func set(_ node: XNode, _ prefix: String, _ name: String, _ text: String, in order: [String], type: String? = nil) {
        let old = firstChild(node, localName: name)
        guard !text.isEmpty else {
            old?.detach()
            return
        }
        if let old {
            (old.children, old.text) = ([], escapeXml(text))
        } else {
            put(leaf("\(prefix):\(name)", text, attributes: type.map { ["type": $0] } ?? [:]), into: node, order)
        }
    }

    private func put(_ child: XNode, into node: XNode, _ order: [String]) {
        let place = order.firstIndex(of: child.local) ?? order.count
        let next = node.children.first { (order.firstIndex(of: $0.local) ?? order.count) > place }
        node.insertChild(child, at: next?.indexInParent ?? node.children.count)
    }

    private func setDay(_ node: XNode, _ prefix: String, _ name: String, _ day: String?, in order: [String]) {
        firstChild(node, localName: name)?.detach()
        guard let day else { return }
        let date = XNode(name: "\(prefix):\(name)")
        date.addChild(leaf("ts:date", Self.timestamp(day)))
        put(date, into: node, order)
    }

    /// GnuCash writes the midnight at which a day begins where the person is. East of
    /// Greenwich that is still the day before there.
    private func day(_ node: XNode, _ name: String) -> String? {
        firstChild(node, localName: name).flatMap { firstChild($0, localName: "date") }.map { Self.day(decodedText($0)) }
    }

    static func day(_ moment: String) -> String {
        let day = String(moment.prefix(10))
        guard moment.count == 25, moment.hasSuffix("+0000"), let hour = Int(moment.dropFirst(11).prefix(2)), hour >= 12,
              let next = try? addDays(day, 1) else { return day }
        return next
    }

    private func text(_ node: XNode, _ name: String) -> String { firstChild(node, localName: name).map(decodedText) ?? "" }

    // MARK: Customers and vendors

    func owners(_ kind: BusinessKind) -> [OwnerRow] {
        children(book, localName: Self.ownerTag(kind).node).compactMap { ownerRow($0, kind) }
    }

    private func ownerNode(_ guid: Guid) -> XNode? {
        BusinessKind.allCases.lazy.flatMap { self.children(self.book, localName: Self.ownerTag($0).node) }
            .first { self.guidValue($0, localName: "guid") == guid }
    }

    private func ownerRow(_ node: XNode, _ kind: BusinessKind) -> OwnerRow? {
        guard let guid = guidValue(node, localName: "guid") else { return nil }
        let address = firstChild(node, localName: "addr")
        func part(_ name: String) -> String { address.map { text($0, name) } ?? "" }
        // An employee has the name with the address, and another one to sign in with, which counts when that is empty.
        let isEmployee = kind == .voucher, name = isEmployee ? part("name") : text(node, "name")
        return OwnerRow(
            guid: guid, kind: kind,
            fields: PartnerFields(
                name: isEmployee && name.isEmpty ? text(node, "username") : name, contact: isEmployee ? "" : part("name"), address: (1...4).map { part("addr\($0)") },
                phone: part("phone"), email: part("email"), notes: text(node, "notes"), isActive: text(node, "active") != "0",
                card: guidValue(node, localName: "ccard"), extras: isEmployee ? nil : extras(of: node),
                rate: isEmployee ? rational(text(node, "rate"))?.normalized() ?? .zero : nil, hours: isEmployee ? rational(text(node, "workday"))?.normalized() ?? .zero : nil),
            number: text(node, "id"), terms: guidValue(node, localName: "terms"),
            currency: firstChild(node, localName: "currency").flatMap { firstChild($0, localName: "id") }.map(decodedText))
    }

    private func extras(of owner: XNode) -> PartnerExtras {
        var extras = PartnerExtras()
        if let address = firstChild(owner, localName: "addr") { extras.fax = text(address, "fax") }
        if let ship = firstChild(owner, localName: "shipaddr") {
            extras.shipName = text(ship, "name")
            extras.shipAddress = (1...4).map { text(ship, "addr\($0)") }
            while extras.shipAddress.last?.isEmpty == true { extras.shipAddress.removeLast() }
        }
        extras.discount = rational(text(owner, "discount"))?.normalized() ?? .zero
        extras.credit = rational(text(owner, "credit"))?.normalized() ?? .zero
        if ["1", "true"].contains(text(owner, "use-tt")) {
            extras.tax = guidValue(owner, localName: "taxtable")
            extras.isUntaxed = extras.tax == nil
        }
        extras.includesTax = text(owner, "taxincluded") == "YES"
        return extras
    }

    private func setExtras(_ new: PartnerExtras, of owner: XNode, _ prefix: String) {
        let old = extras(of: owner)
        guard new != old else { return }
        if new.fax != old.fax, let address = firstChild(owner, localName: "addr") { set(address, "addr", "fax", new.fax, in: Self.addressOrder) }
        if new.tax != old.tax || new.isUntaxed != old.isUntaxed {
            set(owner, prefix, "use-tt", new.tax == nil && !new.isUntaxed ? "0" : "1", in: Self.ownerOrder)
            set(owner, prefix, "taxtable", new.tax?.rawValue ?? "", in: Self.ownerOrder, type: "guid")
        }
        if new.includesTax != old.includesTax { set(owner, prefix, "taxincluded", new.includesTax ? "YES" : "NO", in: Self.ownerOrder) }
        guard prefix == "cust" else { return }
        func number(_ money: Money) -> String { "\(money.num)/\(money.denom)" }
        if new.discount != old.discount { set(owner, prefix, "discount", number(new.discount), in: Self.ownerOrder) }
        if new.credit != old.credit { set(owner, prefix, "credit", number(new.credit), in: Self.ownerOrder) }
        if new.shipName != old.shipName || new.shipAddress != old.shipAddress {
            let ship = firstChild(owner, localName: "shipaddr") ?? {
                let made = XNode(name: "cust:shipaddr", attributes: ["version": "2.0.0"])
                put(made, into: owner, Self.ownerOrder)
                return made
            }()
            set(ship, "addr", "name", new.shipName, in: Self.addressOrder)
            for place in 0..<4 { set(ship, "addr", "addr\(place + 1)", new.shipAddress.indices.contains(place) ? new.shipAddress[place] : "", in: Self.addressOrder) }
        }
    }

    func setCurrency(_ code: String, ofOwner guid: Guid) {
        guard let node = ownerNode(guid) else { return }
        let prefix = node.local == "GncCustomer" ? "cust" : node.local == "GncVendor" ? "vendor" : "employee"
        if let old = firstChild(node, localName: "currency"), let id = firstChild(old, localName: "id") { id.text = escapeXml(code) } else {
            node.addChild(Self.currencyNode("\(prefix):currency", code))
        }
    }

    func addOwner(_ guid: Guid, _ kind: BusinessKind, number: String, _ fields: PartnerFields, currency: String) {
        guard kind != .voucher else { return addEmployee(guid, number: number, fields, currency: currency) }
        let (name, prefix) = Self.ownerTag(kind)
        let node = XNode(name: "gnc:\(name)", attributes: ["version": "2.0.0"])
        node.addChild(leaf("\(prefix):guid", guid.rawValue, attributes: ["type": "guid"]))
        node.addChild(leaf("\(prefix):name", fields.name))
        node.addChild(leaf("\(prefix):id", number))
        node.addChild(XNode(name: "\(prefix):addr", attributes: ["version": "2.0.0"]))
        if kind == .invoice { node.addChild(XNode(name: "cust:shipaddr", attributes: ["version": "2.0.0"])) }
        node.addChild(leaf("\(prefix):taxincluded", "USEGLOBAL"))
        node.addChild(leaf("\(prefix):active", "1"))
        if kind == .invoice {
            node.addChild(leaf("cust:discount", "0/1"))
            node.addChild(leaf("cust:credit", "0/1"))
        }
        node.addChild(Self.currencyNode("\(prefix):currency", currency))
        node.addChild(leaf("\(prefix):use-tt", "0"))
        book.addChild(node)
        changeOwner(guid, number: number, fields)
    }

    private func addEmployee(_ guid: Guid, number: String, _ fields: PartnerFields, currency: String) {
        let node = XNode(name: "gnc:GncEmployee", attributes: ["version": "2.0.0"])
        node.addChild(leaf("employee:guid", guid.rawValue, attributes: ["type": "guid"]))
        node.addChild(leaf("employee:username", fields.name))
        node.addChild(leaf("employee:id", number))
        node.addChild(XNode(name: "employee:addr", attributes: ["version": "2.0.0"]))
        node.addChild(leaf("employee:active", "1"))
        node.addChild(leaf("employee:workday", "0/1"))
        node.addChild(leaf("employee:rate", "0/1"))
        node.addChild(Self.currencyNode("employee:currency", currency))
        book.addChild(node)
        changeOwner(guid, number: number, fields)
    }

    private func changeEmployee(_ node: XNode, number: String, _ fields: PartnerFields) {
        let old = ownerRow(node, .voucher)?.fields.name
        if text(node, "username").isEmpty || text(node, "username") == old { set(node, "employee", "username", fields.name, in: Self.employeeOrder) }
        set(node, "employee", "id", number, in: Self.employeeOrder)
        set(node, "employee", "active", fields.isActive ? "1" : "0", in: Self.employeeOrder)
        for (name, new) in [("workday", fields.hours), ("rate", fields.rate)] {
            if let new, new != rational(text(node, name))?.normalized() { set(node, "employee", name, "\(new.num)/\(new.denom)", in: Self.employeeOrder) }
        }
        set(node, "employee", "ccard", fields.card?.rawValue ?? "", in: Self.employeeOrder, type: "guid")
        setAddress(of: node, "employee", name: fields.name, fields, in: Self.employeeOrder)
    }

    func changeOwner(_ guid: Guid, number: String, _ fields: PartnerFields) {
        guard let node = ownerNode(guid) else { return }
        guard node.local != "GncEmployee" else { return changeEmployee(node, number: number, fields) }
        let prefix = node.local == "GncCustomer" ? "cust" : "vendor"
        set(node, prefix, "name", fields.name, in: Self.ownerOrder)
        set(node, prefix, "id", number, in: Self.ownerOrder)
        set(node, prefix, "notes", fields.notes, in: Self.ownerOrder)
        set(node, prefix, "active", fields.isActive ? "1" : "0", in: Self.ownerOrder)
        setAddress(of: node, prefix, name: fields.contact, fields, in: Self.ownerOrder)
        if let extras = fields.extras { counting { setExtras(extras, of: node, prefix) } }
    }

    private func setAddress(of node: XNode, _ prefix: String, name: String, _ fields: PartnerFields, in order: [String]) {
        let address = firstChild(node, localName: "addr") ?? {
            let new = XNode(name: "\(prefix):addr", attributes: ["version": "2.0.0"])
            put(new, into: node, order)
            return new
        }()
        set(address, "addr", "name", name, in: Self.addressOrder)
        for index in 0..<4 {
            let line = fields.address.indices.contains(index) ? fields.address[index] : ""
            set(address, "addr", "addr\(index + 1)", line, in: Self.addressOrder)
        }
        set(address, "addr", "phone", fields.phone, in: Self.addressOrder)
        set(address, "addr", "email", fields.email, in: Self.addressOrder)
    }

    /// The fax, and where a customer's goods go to. Nil, or a name that is not there, stays as it is.
    func setContacts(fax: String?, shipping: [String: String], ofOwner guid: Guid) {
        guard let node = ownerNode(guid) else { return }
        if let fax, let address = firstChild(node, localName: "addr") { set(address, "addr", "fax", fax, in: Self.addressOrder) }
        guard node.local == "GncCustomer", !shipping.isEmpty else { return }
        let address = firstChild(node, localName: "shipaddr") ?? {
            let new = XNode(name: "cust:shipaddr", attributes: ["version": "2.0.0"])
            put(new, into: node, Self.ownerOrder)
            return new
        }()
        for (name, value) in shipping { set(address, "addr", name, value, in: Self.addressOrder) }
    }

    func hasContacts(fax: String?, shipping: [String: String], ofOwner guid: Guid) -> Bool {
        guard let node = ownerNode(guid) else { return false }
        func value(_ part: String, _ name: String) -> String { firstChild(node, localName: part).map { text($0, name) } ?? "" }
        return fax.map { $0 == value("addr", "fax") } ?? true && shipping.allSatisfy { value("shipaddr", $0.key) == $0.value }
    }

    func deleteOwner(_ guid: Guid) { counting { ownerNode(guid)?.detach() } }

    /// What new invoices of this customer get.
    func setTerms(_ terms: Guid?, ofOwner guid: Guid) {
        // GnuCash has none for employees.
        guard let node = ownerNode(guid), node.local != "GncEmployee" else { return }
        counting { set(node, node.local == "GncCustomer" ? "cust" : "vendor", "terms", terms?.rawValue ?? "", in: Self.ownerOrder, type: "guid") }
    }

    func ownerInUse(_ guid: Guid) -> Bool {
        isNamed(guid, by: "GncJob", ["owner"]) || isNamed(guid, by: "GncInvoice", ["owner", "billto"]) || isNamed(guid, by: "GncEntry", ["billto"])
    }

    private func isNamed(_ guid: Guid, by name: String, _ parts: [String]) -> Bool {
        children(book, localName: name).contains { node in
            parts.contains { firstChild(node, localName: $0).flatMap { guidValue($0, localName: "id") } == guid }
        }
    }

    // MARK: Jobs

    private static let jobOrder = ["guid", "id", "name", "reference", "owner", "active", "slots"]

    private func jobNode(_ guid: Guid) -> XNode? {
        children(book, localName: "GncJob").first { guidValue($0, localName: "guid") == guid }
    }

    func jobs() -> [Job] {
        children(book, localName: "GncJob").compactMap { node in
            guard let guid = guidValue(node, localName: "guid"), let owner = firstChild(node, localName: "owner"),
                  let partner = guidValue(owner, localName: "id"),
                  let kind = BusinessKind.allCases.first(where: { Self.ownerType($0) == text(owner, "type") }) else { return nil }
            return Job(
                id: guid, kind: kind, partner: partner, number: text(node, "id"), name: text(node, "name"), reference: text(node, "reference"),
                isActive: text(node, "active") != "0",
                rate: firstChild(node, localName: "slots").flatMap { findSlot($0, key: "job-rate") }.flatMap { rational(text($0, "value")) }?.normalized() ?? .zero)
        }
    }

    func setJob(_ job: Job) {
        let node = jobNode(job.id) ?? {
            let new = XNode(name: "gnc:GncJob", attributes: ["version": "2.0.0"])
            new.addChild(leaf("job:guid", job.id.rawValue, attributes: ["type": "guid"]))
            book.addChild(new)
            return new
        }()
        set(node, "job", "id", job.number, in: Self.jobOrder)
        set(node, "job", "name", job.name, in: Self.jobOrder)
        set(node, "job", "reference", job.reference, in: Self.jobOrder)
        if firstChild(node, localName: "owner").flatMap({ guidValue($0, localName: "id") }) != job.partner {
            firstChild(node, localName: "owner")?.detach()
            put(Self.ownerNode("job", Self.ownerType(job.kind), job.partner), into: node, Self.jobOrder)
        }
        set(node, "job", "active", job.isActive ? "1" : "0", in: Self.jobOrder)
        let slots = findOrCreateSlots(node, tag: "job"), old = findSlot(slots, key: "job-rate")
        if old.flatMap({ rational(text($0, "value")) })?.normalized() ?? .zero != job.rate {
            old?.detach()
            if job.rate.num != 0 { slots.addChild(Self.kvpSlot("job-rate", leaf("slot:value", "\(job.rate.num)/\(job.rate.denom)", attributes: ["type": "numeric"]))) }
        }
        if children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    func deleteJob(_ guid: Guid) { jobNode(guid)?.detach() }

    // MARK: Invoices and bills

    func documents() -> [DocumentRow] {
        let jobs = Dictionary(
            children(book, localName: "GncJob").compactMap { node in guidValue(node, localName: "guid").map { ($0, node) } },
            uniquingKeysWith: { first, _ in first })
        return children(book, localName: "GncInvoice").compactMap { documentRow($0, jobs) }
    }

    private func documentRow(_ node: XNode, _ jobs: [Guid: XNode]) -> DocumentRow? {
        guard let guid = guidValue(node, localName: "guid"), var owner = firstChild(node, localName: "owner"),
              var id = guidValue(owner, localName: "id") else { return nil }
        // A job stands for whoever it is done for.
        let job = text(owner, "type") == "gncJob" ? id : nil
        if text(owner, "type") == "gncJob", let job = jobs[id], let real = firstChild(job, localName: "owner"),
           let realId = guidValue(real, localName: "id") { (owner, id) = (real, realId) }
        let kind: BusinessKind
        switch text(owner, "type") {
        case "gncCustomer": kind = .invoice
        case "gncVendor": kind = .bill
        case "gncEmployee": kind = .voucher
        default: return nil
        }
        let credit = firstChild(node, localName: "slots").flatMap { findSlot($0, key: "credit-note") }
            .flatMap { firstChild($0, localName: "value") }.map(decodedText)
        return DocumentRow(
            guid: guid, kind: kind, number: text(node, "id"), owner: id, job: job, opened: day(node, "opened") ?? "",
            posted: day(node, "posted"), reference: text(node, "billing_id"), notes: text(node, "notes"),
            currency: firstChild(node, localName: "currency").map { text($0, "id") } ?? "",
            terms: guidValue(node, localName: "terms"), due: readStringSlot(node, key: Self.dueKey), isCreditNote: credit != nil && credit != "0",
            transaction: guidValue(node, localName: "posttxn"), lot: guidValue(node, localName: "postlot"),
            account: guidValue(node, localName: "postacc"),
            chargeTo: kind == .invoice ? nil : firstChild(node, localName: "billto").flatMap { guidValue($0, localName: "id") },
            link: readStringSlot(node, key: "assoc_uri") ?? "")
    }

    private func documentNode(_ guid: Guid) -> XNode? {
        children(book, localName: "GncInvoice").first { guidValue($0, localName: "guid") == guid }
    }

    func addDocument(_ guid: Guid, _ kind: BusinessKind, owner: Guid, currency: String) {
        let node = XNode(name: "gnc:GncInvoice", attributes: ["version": "2.0.0"])
        node.addChild(leaf("invoice:guid", guid.rawValue, attributes: ["type": "guid"]))
        node.addChild(Self.ownerNode("invoice", Self.ownerType(kind), owner))
        node.addChild(leaf("invoice:active", "1"))
        node.addChild(Self.currencyNode("invoice:currency", currency))
        book.addChild(node)
    }

    /// Empty takes it off.
    func setLink(_ link: String, ofDocument guid: Guid) {
        guard let node = documentNode(guid), !link.isEmpty || firstChild(node, localName: "slots") != nil else { return }
        let slots = findOrCreateSlots(node, tag: "invoice")
        setStringSlot(slots, key: "assoc_uri", value: link.isEmpty ? nil : link)
        if children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    /// GnuCash keeps the quantities of a credit note negative, and shows them the other way round.
    func markCreditNote(_ guid: Guid) {
        guard let node = documentNode(guid) else { return }
        findOrCreateSlots(node, tag: "invoice").addChild(Self.kvpSlot("credit-note", leaf("slot:value", "1", attributes: ["type": "integer"])))
    }

    private static func ownerType(_ kind: BusinessKind) -> String { kind.pick("gncCustomer", "gncVendor", "gncEmployee") }

    private static func ownerNode(_ prefix: String, _ type: String, _ guid: Guid, as name: String = "owner") -> XNode {
        let owner = XNode(name: "\(prefix):\(name)", attributes: ["version": "2.0.0"])
        owner.addChild(leaf("owner:type", type))
        owner.addChild(leaf("owner:id", guid.rawValue, attributes: ["type": "guid"]))
        return owner
    }

    /// An owner that did not change stays as it is written, for it can be a job.
    func changeDocument(
        _ guid: Guid, number: String, owner: (kind: BusinessKind, guid: Guid, job: Guid?)?, opened: String, reference: String, notes: String,
        terms: Guid?, due: String?
    ) {
        guard let node = documentNode(guid) else { return }
        // GnuCash only knows it for a posted one, and keeps this as it is.
        if due != nil || firstChild(node, localName: "slots") != nil {
            let slots = findOrCreateSlots(node, tag: "invoice")
            setStringSlot(slots, key: Self.dueKey, value: due)
            if children(slots, localName: "slot").isEmpty { slots.detach() }
        }
        if let owner {
            firstChild(node, localName: "owner")?.detach()
            put(Self.ownerNode("invoice", owner.job == nil ? Self.ownerType(owner.kind) : "gncJob", owner.job ?? owner.guid), into: node, Self.documentOrder)
        }
        set(node, "invoice", "id", number, in: Self.documentOrder)
        if day(node, "opened") != opened { setDay(node, "invoice", "opened", opened, in: Self.documentOrder) }
        counting { set(node, "invoice", "terms", terms?.rawValue ?? "", in: Self.documentOrder, type: "guid") }
        set(node, "invoice", "billing_id", reference, in: Self.documentOrder)
        set(node, "invoice", "notes", notes, in: Self.documentOrder)
    }

    /// With its lines.
    func deleteDocument(_ guid: Guid) {
        counting {
            for line in entryNodes(of: guid) { takeOff(line, guid) }
            documentNode(guid)?.detach()
        }
    }

    // MARK: Lines

    private func entryNodes(of document: Guid) -> [XNode] {
        children(book, localName: "GncEntry").filter {
            guidValue($0, localName: "invoice") == document || guidValue($0, localName: "bill") == document
        }
    }

    /// The lines of all documents, in the order in which GnuCash shows them.
    func documentLines() -> [Guid: [DocumentLine]] {
        var found: [Guid: [(entered: String, line: DocumentLine)]] = [:]
        for node in children(book, localName: "GncEntry") {
            for isBill in [false, true] {
                guard let document = guidValue(node, localName: isBill ? "bill" : "invoice"), let guid = guidValue(node, localName: "guid")
                else { continue }
                let mark = isBill ? "b" : "i"
                let taxed = text(node, "\(mark)-taxable") == "1" && firstChild(node, localName: "\(mark)-taxtable") != nil
                let tax = taxed ? guidValue(node, localName: "\(mark)-taxtable").map {
                    LineTax(table: $0, isIncluded: text(node, "\(mark)-taxincluded") == "1")
                } : nil
                let off = isBill ? .zero : rational(text(node, "i-discount")) ?? .zero
                let discount = off.num == 0 ? nil : LineDiscount(
                    amount: off, isPercent: text(node, "i-disc-type") != "VALUE",
                    order: LineDiscount.Order(rawValue: text(node, "i-disc-how")) ?? .beforeTax)
                found[document, default: []].append((
                    firstChild(node, localName: "entered").flatMap { firstChild($0, localName: "date") }.map(decodedText) ?? "",
                    DocumentLine(
                        guid: guid, day: day(node, "date") ?? "", text: text(node, "description"), action: text(node, "action"),
                        quantity: rational(text(node, "qty")) ?? .zero, price: rational(text(node, "\(mark)-price")) ?? .zero,
                        account: guidValue(node, localName: "\(mark)-acct"), discount: discount, tax: tax,
                        isByCard: isBill && text(node, "b-pay") == "CARD", isCharged: isBill && text(node, "billable") == "1",
                        other: guidValue(node, localName: isBill ? "invoice" : "bill"))))
            }
        }
        return found.mapValues { lines in
            lines.sorted {
                ($0.line.day, $0.entered, $0.line.text, $0.line.guid?.rawValue ?? "")
                    < ($1.line.day, $1.entered, $1.line.text, $1.line.guid?.rawValue ?? "")
            }.map(\.line)
        }
    }

    /// Changes, adds and removes lines, so that these are left, in this order.
    func setLines(_ lines: [DocumentLine], of document: Guid, _ kind: BusinessKind, ids: any IDGenerator) {
        counting { writeLines(lines, of: document, kind, ids: ids) }
    }

    private func writeLines(_ lines: [DocumentLine], of document: Guid, _ kind: BusinessKind, ids: any IDGenerator) {
        let old = Dictionary(
            entryNodes(of: document).compactMap { node in guidValue(node, localName: "guid").map { ($0, node) } },
            uniquingKeysWith: { first, _ in first })
        for (guid, node) in old where !lines.contains(where: { $0.guid == guid }) { takeOff(node, document) }
        let payer = kind == .invoice ? nil : documentNode(document).flatMap { firstChild($0, localName: "billto") }
        let mark = kind == .invoice ? "i" : "b"
        for (index, line) in lines.enumerated() {
            let known = line.guid.flatMap { old[$0] ?? (kind == .invoice ? charged($0, on: document) : nil) }
            let node = known ?? newEntry(ids.guid(), of: document, kind)
            // What stands on the bill too is changed there.
            let isShared = kind == .invoice && firstChild(node, localName: "bill") != nil
            if !isShared {
                if known == nil || day(node, "date") != line.day { setDay(node, "entry", "date", line.day, in: Self.entryOrder) }
                // GnuCash sorts by the day, and then by when it was entered.
                firstChild(node, localName: "entered")?.detach()
                let entered = XNode(name: "entry:entered")
                let second = index % 60, minute = index / 60 % 60
                entered.addChild(leaf("ts:date", "\(line.day) 11:\(minute < 10 ? "0" : "")\(minute):\(second < 10 ? "0" : "")\(second) +0000"))
                put(entered, into: node, Self.entryOrder)
                set(node, "entry", "description", line.text, in: Self.entryOrder)
                set(node, "entry", "action", line.action, in: Self.entryOrder)
                set(node, "entry", "qty", "\(line.quantity.num)/\(line.quantity.denom)", in: Self.entryOrder)
            }
            set(node, "entry", "\(mark)-acct", line.account?.rawValue ?? "", in: Self.entryOrder, type: "guid")
            set(node, "entry", "\(mark)-price", "\(line.price.num)/\(line.price.denom)", in: Self.entryOrder)
            if kind == .invoice {
                set(node, "entry", "i-discount", line.discount.map { "\($0.amount.num)/\($0.amount.denom)" } ?? "", in: Self.entryOrder)
                if let discount = line.discount {
                    set(node, "entry", "i-disc-type", discount.isPercent ? "PERCENT" : "VALUE", in: Self.entryOrder)
                    set(node, "entry", "i-disc-how", discount.order.rawValue, in: Self.entryOrder)
                }
            }
            set(node, "entry", "\(mark)-taxable", line.tax == nil ? "0" : "1", in: Self.entryOrder)
            if let tax = line.tax { set(node, "entry", "\(mark)-taxincluded", tax.isIncluded ? "1" : "0", in: Self.entryOrder) }
            set(node, "entry", "\(mark)-taxtable", line.tax?.table.rawValue ?? "", in: Self.entryOrder, type: "guid")
            if kind != .invoice, line.other == nil { charge(node, to: line.isCharged ? payer : nil) }
            if kind == .voucher { set(node, "entry", "b-pay", line.isByCard ? "CARD" : "CASH", in: Self.entryOrder) }
        }
    }

    /// A line that a customer pays for has the price of the bill, until the invoice says another.
    private func charge(_ node: XNode, to owner: XNode?) {
        set(node, "entry", "billable", owner == nil ? "0" : "1", in: Self.entryOrder)
        firstChild(node, localName: "billto")?.detach()
        if let owner, let id = guidValue(owner, localName: "id") {
            put(Self.ownerNode("entry", text(owner, "type"), id, as: "billto"), into: node, Self.entryOrder)
        }
        set(node, "entry", "i-price", owner == nil ? "" : text(node, "b-price"), in: Self.entryOrder)
    }

    /// The line of a bill, if no invoice has it yet. Now this one has.
    private func charged(_ guid: Guid, on invoice: Guid) -> XNode? {
        guard let node = children(book, localName: "GncEntry").first(where: { guidValue($0, localName: "guid") == guid }),
              firstChild(node, localName: "bill") != nil, firstChild(node, localName: "invoice") == nil else { return nil }
        put(leaf("entry:invoice", invoice.rawValue, attributes: ["type": "guid"]), into: node, Self.entryOrder)
        for (name, value) in [("i-disc-type", "PERCENT"), ("i-disc-how", "PRETAX"), ("i-taxable", "0"), ("i-taxincluded", "0")] {
            set(node, "entry", name, value, in: Self.entryOrder)
        }
        return node
    }

    /// A line that is on a bill too stays there, and can go on another invoice.
    private func takeOff(_ node: XNode, _ document: Guid) {
        guard guidValue(node, localName: "invoice") == document, firstChild(node, localName: "bill") != nil else { return node.detach() }
        for name in ["invoice", "i-acct", "i-discount", "i-disc-type", "i-disc-how", "i-taxable", "i-taxincluded", "i-taxtable"] {
            firstChild(node, localName: name)?.detach()
        }
        set(node, "entry", "i-price", text(node, "b-price"), in: Self.entryOrder)
    }

    /// Who pays for the lines of a bill or voucher that say so.
    func setCharge(_ document: Guid, to owner: Guid?) {
        guard let node = documentNode(document) else { return }
        firstChild(node, localName: "billto")?.detach()
        guard let owner else { return }
        put(Self.ownerNode("invoice", jobNode(owner) == nil ? "gncCustomer" : "gncJob", owner, as: "billto"), into: node, Self.documentOrder)
    }

    private func newEntry(_ guid: Guid, of document: Guid, _ kind: BusinessKind) -> XNode {
        let node = XNode(name: "gnc:GncEntry", attributes: ["version": "2.0.0"])
        node.addChild(leaf("entry:guid", guid.rawValue, attributes: ["type": "guid"]))
        if kind == .invoice {
            node.addChild(leaf("entry:invoice", document.rawValue, attributes: ["type": "guid"]))
            node.addChild(leaf("entry:i-disc-type", "PERCENT"))
            node.addChild(leaf("entry:i-disc-how", "PRETAX"))
            node.addChild(leaf("entry:i-taxable", "0"))
            node.addChild(leaf("entry:i-taxincluded", "0"))
        } else {
            node.addChild(leaf("entry:bill", document.rawValue, attributes: ["type": "guid"]))
            node.addChild(leaf("entry:billable", "0"))
            node.addChild(leaf("entry:b-taxable", "0"))
            node.addChild(leaf("entry:b-taxincluded", "0"))
            node.addChild(leaf("entry:b-pay", "CASH"))
        }
        book.addChild(node)
        return node
    }

    // MARK: Posting

    /// The invoice's own transaction and its lot, tied together the way GnuCash does it.
    func markPosted(_ document: DocumentRow, day: String, due: String, transaction: Guid, side: Guid, lot: Guid, account: Guid, title: String) {
        guard let node = documentNode(document.guid), let posted = transactionIndex[transaction], let holder = accountIndex[account]
        else { return }
        invalidateTransactionsCache()
        setDay(node, "invoice", "posted", day, in: Self.documentOrder)
        set(node, "invoice", "posttxn", transaction.rawValue, in: Self.documentOrder, type: "guid")
        set(node, "invoice", "postlot", lot.rawValue, in: Self.documentOrder, type: "guid")
        set(node, "invoice", "postacc", account.rawValue, in: Self.documentOrder, type: "guid")

        let slots = findOrCreateSlots(posted, tag: "trn")
        slots.addChild(Self.invoiceSlot(document.guid))
        let moment = XNode(name: "slot:value", attributes: ["type": "timespec"])
        moment.addChild(leaf("ts:date", Self.timestamp(due)))
        slots.addChild(Self.kvpSlot("trans-date-due", moment))
        setStringSlot(slots, key: "trans-read-only", value: "This belongs to an invoice or a bill. Turn that back into a draft first.")
        setStringSlot(slots, key: "trans-txn-type", value: "I")
        join(side, of: posted, to: lot)

        let about = XNode(name: "lot:slots")
        about.addChild(Self.invoiceSlot(document.guid))
        setStringSlot(about, key: "title", value: title)
        addLot(lot, about, to: holder)
    }

    private func addLot(_ lot: Guid, _ about: XNode, to holder: XNode) {
        let lots = firstChild(holder, localName: "lots") ?? {
            let new = XNode(name: "act:lots")
            holder.addChild(new)
            return new
        }()
        let entry = XNode(name: "gnc:lot", attributes: ["version": "2.0.0"])
        entry.addChild(leaf("lot:id", lot.rawValue, attributes: ["type": "guid"]))
        entry.addChild(about)
        lots.addChild(entry)
    }

    func dropLot(_ lot: Guid?, of account: Guid) {
        guard let lot, let holder = accountIndex[account], let lots = firstChild(holder, localName: "lots") else { return }
        children(lots, localName: "lot").first { guidValue($0, localName: "id") == lot }?.detach()
        if children(lots, localName: "lot").isEmpty { lots.detach() }
    }

    func lotNodes(of account: Guid) -> [(id: Guid, node: XNode)] {
        guard let node = accountIndex[account], let lots = firstChild(node, localName: "lots") else { return [] }
        return children(lots, localName: "lot").compactMap { lot in guidValue(lot, localName: "id").map { ($0, lot) } }
    }

    /// What is written about a lot, by its keys. A frame has no text of its own.
    func lotWords(_ lot: XNode) -> [String: String] {
        guard let slots = firstChild(lot, localName: "slots") else { return [:] }
        var words: [String: String] = [:]
        for slot in children(slots, localName: "slot") { words[text(slot, "key")] = firstChild(slot, localName: "value").map(decodedText) ?? "" }
        return words
    }

    func setLot(_ lot: Guid, of account: Guid, title: String, notes: String) {
        guard let node = lotNodes(of: account).first(where: { $0.id == lot })?.node else { return }
        let slots = firstChild(node, localName: "slots") ?? {
            let new = XNode(name: "lot:slots")
            node.addChild(new)
            return new
        }()
        setStringSlot(slots, key: "title", value: title)
        setStringSlot(slots, key: "notes", value: notes.isEmpty ? nil : notes)
    }

    func put(_ side: Guid, of transaction: Guid, intoLot lot: Guid?) {
        guard let node = transactionIndex[transaction] else { return }
        invalidateTransactionsCache()
        if let lot { return join(side, of: node, to: lot) }
        firstChild(splitNodes(node).first { guidValue($0, localName: "id") == side } ?? XNode(name: ""), localName: "lot")?.detach()
    }

    /// The smallest part of a share is one of so many.
    func shareParts(of account: Guid) -> Int64 { accountIndex[account].flatMap { Int64(text($0, "commodity-scu")) }.map { max($0, 1) } ?? 1 }

    func addShareLot(_ lot: Guid, titled title: String, to account: Guid) {
        guard let holder = accountIndex[account] else { return }
        let about = XNode(name: "lot:slots")
        about.addChild(Self.kvpSlot("title", leaf("slot:value", title, attributes: ["type": "string"])))
        addLot(lot, about, to: holder)
    }

    /// One side becomes several, each in its lot. The first one stays what it was, with its part of the money and the shares.
    func divide(_ side: Guid, of transaction: Guid, into parts: [(id: Guid, value: Money, count: Money, lot: Guid)]) {
        guard let node = transactionIndex[transaction], let holder = firstChild(node, localName: "splits"),
              let split = splitNodes(node).first(where: { guidValue($0, localName: "id") == side }), var place = split.indexInParent else { return }
        invalidateTransactionsCache()
        for part in parts {
            var one = split
            if part.id != side {
                one = XNode(name: split.name, attributes: split.attributes)
                // Where it was imported from and the like belongs to the first one alone.
                for child in split.children where !["slots", "lot"].contains(child.local) {
                    let copy = XNode(name: child.name, attributes: child.attributes)
                    copy.text = child.text
                    for inner in child.children {
                        let leaf = XNode(name: inner.name, attributes: inner.attributes)
                        leaf.text = inner.text
                        copy.addChild(leaf)
                    }
                    one.addChild(copy)
                }
                firstChild(one, localName: "id")?.text = part.id.rawValue
                place += 1
                holder.insertChild(one, at: place)
            }
            firstChild(one, localName: "value")?.text = "\(part.value.num)/\(part.value.denom)"
            firstChild(one, localName: "quantity")?.text = "\(part.count.num)/\(part.count.denom)"
            firstChild(one, localName: "lot")?.detach()
            let lot = leaf("split:lot", part.lot.rawValue, attributes: ["type": "guid"])
            if let account = firstChild(one, localName: "account")?.indexInParent { one.insertChild(lot, at: account + 1) } else { one.addChild(lot) }
        }
    }

    /// What buying had cost, where the stock assistant of GnuCash writes it into the shares themselves.
    func feeSides(of account: Guid, word: String) -> Set<Guid> {
        var found: Set<Guid> = []
        for transaction in transactions() where transaction.splits.contains(where: { $0.accountGuid == account }) {
            guard let node = transactionIndex[transaction.guid] else { continue }
            for split in splitNodes(node) {
                if let id = guidValue(split, localName: "id"), guidValue(split, localName: "account") == account, text(split, "action") == word { found.insert(id) }
            }
        }
        return found
    }

    /// The lots of an account with shares, and which side is in which. The lot viewer of GnuCash makes them.
    func shareLots(of account: Guid) -> (titles: [(id: Guid, title: String)], sides: [Guid: Guid]) {
        guard let node = accountIndex[account], let lots = firstChild(node, localName: "lots") else { return ([], [:]) }
        let titles = children(lots, localName: "lot").compactMap { lot -> (id: Guid, title: String)? in
            guard let id = guidValue(lot, localName: "id") else { return nil }
            return (id, firstChild(lot, localName: "slots").flatMap { findSlot($0, key: "title") }.flatMap { firstChild($0, localName: "value") }.map(decodedText) ?? "")
        }
        var sides: [Guid: Guid] = [:]
        for transaction in transactions() where transaction.splits.contains(where: { $0.accountGuid == account }) {
            guard let node = transactionIndex[transaction.guid] else { continue }
            for split in splitNodes(node.peek) {
                if let id = guidValue(split, localName: "id"), guidValue(split, localName: "account") == account, let lot = guidValue(split, localName: "lot") { sides[id] = lot }
            }
        }
        return (titles, sides)
    }

    // MARK: Paid ahead

    /// Holds what a customer paid ahead, or what was paid ahead to a vendor.
    func addAheadLot(_ lot: Guid, _ kind: BusinessKind, partner: Guid, account: Guid) {
        guard let holder = accountIndex[account] else { return }
        let frame = XNode(name: "slot:value", attributes: ["type": "frame"])
        frame.addChild(Self.kvpSlot("owner-guid", leaf("slot:value", partner.rawValue, attributes: ["type": "guid"])))
        frame.addChild(Self.kvpSlot("owner-type", leaf("slot:value", kind.pick("2", "4", "5"), attributes: ["type": "integer"])))
        let about = XNode(name: "lot:slots")
        about.addChild(Self.kvpSlot("gncOwner", frame))
        addLot(lot, about, to: holder)
    }

    /// Whose money is in a lot that belongs to no invoice.
    func aheadLots() -> [Guid: (partner: Guid, account: Guid)] {
        var found: [Guid: (partner: Guid, account: Guid)] = [:]
        for (account, node) in accountIndex {
            guard ["RECEIVABLE", "PAYABLE"].contains(text(node, "type")), let lots = firstChild(node, localName: "lots") else { continue }
            for lot in children(lots, localName: "lot") {
                guard let guid = guidValue(lot, localName: "id"), let about = firstChild(lot, localName: "slots"), findSlot(about, key: "gncInvoice") == nil,
                      let frame = findSlot(about, key: "gncOwner").flatMap({ firstChild($0, localName: "value") }),
                      let partner = findSlot(frame, key: "owner-guid").flatMap({ guidValue($0, localName: "value") }) else { continue }
                found[guid] = (partner, account)
            }
        }
        return found
    }

    /// Gives this much of a side to an invoice, and the rest stays where it is.
    func moveAhead(_ transaction: Guid, from lot: Guid, _ amount: Money, to invoice: Guid, newSide: Guid) {
        guard let node = transactionIndex[transaction], let container = firstChild(node, localName: "splits"),
              let split = splitNodes(node).first(where: { guidValue($0, localName: "lot") == lot }), let side = guidValue(split, localName: "id"),
              let whole = rational(text(split, "value")) else { return }
        // Paid in another currency, the same part of what that came to moves along.
        let own = rational(text(split, "quantity")) ?? whole
        guard let rest = try? Money.subtract(own, amount), let share = Rate(amount.num < 0 ? amount.negated() : amount), let all = Rate(own.num < 0 ? own.negated() : own)?.inverse,
              let value = own.normalized() == whole.normalized() ? amount : try? share.times(all)?.of(whole, coins: whole.denom),
              let left = try? Money.subtract(whole, value) else { return }
        invalidateTransactionsCache()
        guard rest.num != 0 else { return join(side, of: node, to: invoice) }
        let new = XNode(name: "trn:split")
        new.addChild(leaf("split:id", newSide.rawValue, attributes: ["type": "guid"]))
        if firstChild(split, localName: "memo") != nil { new.addChild(leaf("split:memo", text(split, "memo"))) }
        new.addChild(leaf("split:action", "Payment"))
        new.addChild(leaf("split:reconciled-state", "n"))
        for (part, value, quantity) in [(new, value, amount), (split, left, rest)] {
            setChildText(part, localName: "value", tag: "split:value", value: "\(value.num)/\(value.denom)")
            setChildText(part, localName: "quantity", tag: "split:quantity", value: "\(quantity.num)/\(quantity.denom)")
        }
        new.addChild(leaf("split:account", text(split, "account"), attributes: ["type": "guid"]))
        container.addChild(new)
        join(newSide, of: node, to: invoice)
    }

    /// Lots that hold nothing any more.
    func dropEmptyAheadLots(_ used: Set<Guid>) {
        for (lot, owner) in aheadLots() where !used.contains(lot) { dropLot(lot, of: owner.account) }
    }

    private static func invoiceSlot(_ document: Guid) -> XNode {
        let frame = XNode(name: "slot:value", attributes: ["type": "frame"])
        frame.addChild(kvpSlot("invoice-guid", leaf("slot:value", document.rawValue, attributes: ["type": "guid"])))
        return kvpSlot("gncInvoice", frame)
    }

    private func splitNodes(_ transaction: XNode) -> [XNode] {
        firstChild(transaction, localName: "splits").map { children($0, localName: "split") } ?? []
    }

    private func join(_ side: Guid, of transaction: XNode, to lot: Guid) {
        guard let split = splitNodes(transaction).first(where: { guidValue($0, localName: "id") == side }) else { return }
        firstChild(split, localName: "lot")?.detach()
        split.addChild(leaf("split:lot", lot.rawValue, attributes: ["type": "guid"]))
    }

    /// "Invoice", "Bill", "Payment": GnuCash's action on every side.
    /// GnuCash puts what happened on one day in the order in which it was entered.
    func setEntered(_ moment: Date, of transaction: Guid) {
        guard let node = transactionIndex[transaction], let entered = firstChild(node, localName: "date-entered") else { return }
        invalidateTransactionsCache()
        let text = moment.formatted(.iso8601).prefix(19)
        setText("\(text.prefix(10)) \(text.suffix(8)) +0000", in: entered, localName: "date", tag: "ts:date", after: "date")
    }

    /// Transactions of one day: what was entered first, and for the same moment what the file has first.
    func entryOrder(of wanted: Set<Guid>) -> [Guid: Int] {
        var found: [(guid: Guid, entered: String)] = []
        for node in children(book, localName: "transaction") {
            guard let guid = transactionRow(node)?.guid, wanted.contains(guid) else { continue }
            let entered = transactionIndex[guid]?.peek
            found.append((guid, entered.flatMap { firstChild($0, localName: "date-entered") }.flatMap { firstChild($0, localName: "date") }.map(decodedText) ?? ""))
        }
        let sorted = found.enumerated().sorted { ($0.element.entered, $0.offset) < ($1.element.entered, $1.offset) }
        return Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($0.element.element.guid, $0.offset) })
    }

    func action(of side: Guid, in transaction: Guid) -> String { sides(of: transaction).first { $0.guid == side }?.action ?? "" }

    /// For all the sides, or for those in one account.
    func setAction(_ action: String, of transaction: Guid, in account: Guid? = nil) {
        guard let node = transactionIndex[transaction] else { return }
        for split in splitNodes(node) where account == nil || firstChild(split, localName: "account").map(decodedText) == account?.rawValue { setText(action, in: split, localName: "action", tag: "split:action", after: firstChild(split, localName: "memo") == nil ? "id" : "memo") }
    }

    func markPayment(_ transaction: Guid, side: Guid, lot: Guid) {
        guard let node = transactionIndex[transaction] else { return }
        invalidateTransactionsCache()
        setStringSlot(findOrCreateSlots(node, tag: "trn"), key: "trans-txn-type", value: "P")
        join(side, of: node, to: lot)
    }

    /// A credit note that pays for an invoice: GnuCash's own kind of transaction between the two.
    func markOffset(_ transaction: Guid, _ sides: [(guid: Guid, lot: Guid)]) {
        guard let node = transactionIndex[transaction] else { return }
        invalidateTransactionsCache()
        setStringSlot(findOrCreateSlots(node, tag: "trn"), key: "trans-txn-type", value: "L")
        for side in sides { join(side.guid, of: node, to: side.lot) }
    }

    // MARK: Repairs

    /// Every side, also one that says no account.
    func rawSides(of transaction: Guid) -> [(account: Guid?, value: Money)] {
        guard let node = transactionIndex[transaction] else { return [] }
        return splitNodes(node).map { (guidValue($0, localName: "account"), rational(text($0, "value")) ?? .zero) }
    }

    /// Without an amount, a word or a mark of any kind. GnuCash takes these out since 5.18, and leaves one that says something.
    func idleSides(of transaction: Guid, in accounts: Set<Guid>) -> [XNode] {
        guard let node = transactionIndex[transaction] else { return [] }
        let idle = splitNodes(node).filter { side in
            guard let account = guidValue(side, localName: "account"), accounts.contains(account), rational(text(side, "value"))?.num == 0, rational(text(side, "quantity"))?.num ?? 0 == 0 else { return false }
            return text(side, "memo").isEmpty && text(side, "action").isEmpty && text(side, "reconciled-state") != "y" && firstChild(side, localName: "lot") == nil
                && firstChild(side, localName: "slots") == nil
        }
        return idle
    }

    func removeSides(_ sides: [XNode]) {
        guard !sides.isEmpty else { return }
        invalidateTransactionsCache()
        sides.forEach { $0.detach() }
    }

    func place(_ sides: [Int], of transaction: Guid, in account: Guid) {
        guard let node = transactionIndex[transaction] else { return }
        invalidateTransactionsCache()
        let all = splitNodes(node)
        for side in sides {
            firstChild(all[side], localName: "account")?.detach()
            all[side].addChild(leaf("split:account", account.rawValue, attributes: ["type": "guid"]))
        }
    }

    /// The value counts, and the quantity becomes the same.
    func even(_ sides: Set<Guid>, of transaction: Guid) {
        guard let node = transactionIndex[transaction] else { return }
        invalidateTransactionsCache()
        for split in splitNodes(node) where guidValue(split, localName: "id").map(sides.contains) == true {
            setChildText(split, localName: "quantity", tag: "split:quantity", value: text(split, "value"))
        }
    }

    /// Adds a side, or changes the one that is there already. One that comes to nothing goes.
    func balance(_ transaction: Guid, with missing: Money, in account: Guid, coins: Int64, side: Guid) throws {
        guard let node = transactionIndex[transaction], let container = firstChild(node, localName: "splits") else { return }
        invalidateTransactionsCache()
        let there = splitNodes(node).first { guidValue($0, localName: "account") == account }
        var value = try Money.add(missing, there.flatMap { rational(text($0, "value")) } ?? .zero)
        if value.denom > 0, coins.isMultiple(of: value.denom), case let (num, isTooLarge) = value.num.multipliedReportingOverflow(by: coins / value.denom), !isTooLarge {
            value = try Money(num: num, denom: coins)
        }
        guard let there else { return container.addChild(Self.splitNode((side, account, value))) }
        guard value.num != 0 else { return there.detach() }
        for name in ["value", "quantity"] { setChildText(there, localName: name, tag: "split:\(name)", value: "\(value.num)/\(value.denom)") }
    }

    func unmarkPayment(_ transaction: Guid, side: Guid) {
        guard let node = transactionIndex[transaction] else { return }
        invalidateTransactionsCache()
        for split in splitNodes(node) {
            if guidValue(split, localName: "id") == side { firstChild(split, localName: "lot")?.detach() }
            if text(split, "action") == "Payment" { firstChild(split, localName: "action")?.detach() }
        }
        guard let slots = firstChild(node, localName: "slots") else { return }
        setStringSlot(slots, key: "trans-txn-type", value: nil)
        if children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    func sides(of transaction: Guid) -> [(guid: Guid, account: Guid, action: String, state: String, lot: Guid?)] {
        guard let node = transactionIndex[transaction] else { return [] }
        return splitNodes(node).compactMap { split in
            guard let guid = guidValue(split, localName: "id"), let account = guidValue(split, localName: "account") else { return nil }
            return (guid, account, text(split, "action"), text(split, "reconciled-state"), guidValue(split, localName: "lot"))
        }
    }

    func unpost(_ document: DocumentRow) {
        guard let node = documentNode(document.guid) else { return }
        for name in ["posted", "posttxn", "postlot", "postacc"] { firstChild(node, localName: name)?.detach() }
        thawTaxes(of: document.guid)
        thawTerms(of: node)
        if let transaction = document.transaction { deleteTransaction(transaction) }
        if let account = document.account { dropLot(document.lot, of: account) }
    }

    func dueDay(of transaction: Guid) -> String? {
        guard let node = transactionIndex[transaction]?.peek, let slots = firstChild(node, localName: "slots"),
              let value = findSlot(slots, key: "trans-date-due").flatMap({ firstChild($0, localName: "value") }) else { return nil }
        return firstChild(value, localName: "date").map { Self.day(decodedText($0)) } ?? gdateValue(value)
    }

    func number(of transaction: Guid) -> String { transactionIndex[transaction].map { text($0.peek, "num") } ?? "" }

    // MARK: Cash or accrual

    private static let cashBasisKey = "saldima/cash-basis"
    private static let dueKey = "saldima/due"

    var isCashBasis: Bool? {
        get {
            firstChild(book, localName: "slots").flatMap { findSlot($0, key: Self.cashBasisKey) }.map { text($0, "value") == "1" }
        }
        set {
            let slots = bookSlots()
            findSlot(slots, key: Self.cashBasisKey)?.detach()
            guard let newValue else { return }
            slots.addChild(Self.kvpSlot(Self.cashBasisKey, leaf("slot:value", newValue ? "1" : "0", attributes: ["type": "integer"])))
        }
    }

    // MARK: Whose book it is

    /// The settings of the book are frames within frames.
    private func frame(_ key: String, in slots: XNode) -> XNode? {
        findSlot(slots, key: key).flatMap { firstChild($0, localName: "value") }
    }

    func ownBusiness() -> [OwnBusinessPart: String] {
        guard let business = firstChild(book, localName: "slots").flatMap({ frame("options", in: $0) }).flatMap({ frame("Business", in: $0) }) else { return [:] }
        var parts: [OwnBusinessPart: String] = [:]
        for part in OwnBusinessPart.allCases {
            guard let slot = findSlot(business, key: part.rawValue) else { continue }
            let value = text(slot, "value")
            if !value.isEmpty { parts[part] = value }
        }
        return parts
    }

    func setOwnBusiness(_ parts: [OwnBusinessPart: String]) {
        let slots = bookSlots()
        let options = madeFrame("options", in: slots), business = madeFrame("Business", in: options)
        for part in OwnBusinessPart.allCases {
            findSlot(business, key: part.rawValue)?.detach()
            guard let value = parts[part], !value.isEmpty else { continue }
            business.addChild(Self.kvpSlot(part.rawValue, leaf("slot:value", value, attributes: ["type": "string"])))
        }
        if children(business, localName: "slot").isEmpty { findSlot(options, key: "Business")?.detach() }
        if children(options, localName: "slot").isEmpty { findSlot(slots, key: "options")?.detach() }
        if children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    // MARK: The American tax return

    func taxFiler() -> TaxFiler {
        guard let own = firstChild(book, localName: "slots").flatMap({ frame("tax_US", in: $0) }) else { return TaxFiler() }
        return TaxFiler(name: findSlot(own, key: "name").map { text($0, "value") } ?? "", kind: findSlot(own, key: "type").map { text($0, "value") } ?? "")
    }

    func setTaxFiler(_ filer: TaxFiler) {
        let slots = bookSlots(), own = madeFrame("tax_US", in: slots)
        setStringSlot(own, key: "name", value: filer.name.isEmpty ? nil : filer.name)
        setStringSlot(own, key: "type", value: filer.kind.isEmpty ? nil : filer.kind)
        if children(own, localName: "slot").isEmpty { findSlot(slots, key: "tax_US")?.detach() }
        if children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    func taxMarks() -> [Guid: TaxMark] {
        accountIndex.compactMapValues { node in
            // Older programs wrote a number.
            guard ["true", "1"].contains(readStringSlot(node, key: "tax-related")) else { return nil }
            guard let own = firstChild(node, localName: "slots").flatMap({ frame("tax-US", in: $0) }) else { return TaxMark(code: "") }
            func value(_ key: String) -> String { findSlot(own, key: key).map { text($0, "value") } ?? "" }
            let code = value("code")
            return TaxMark(code: code.hasPrefix("N") ? String(code.dropFirst()) : code, copy: Int(value("copy-number")) ?? 1, isFromParent: value("payer-name-source") == "parent")
        }
    }

    /// Nil takes the account off the return.
    func setTaxMark(_ mark: TaxMark?, of account: Guid) {
        guard let node = accountIndex[account] else { return }
        let slots = findOrCreateSlots(node, tag: "act")
        findSlot(slots, key: "tax-related")?.detach()
        if let mark {
            let own = madeFrame("tax-US", in: slots)
            setStringSlot(own, key: "code", value: mark.code.isEmpty ? nil : mark.code.first?.isLetter == true ? mark.code : "N" + mark.code)
            setStringSlot(own, key: "payer-name-source", value: mark.isFromParent ? "parent" : nil)
            findSlot(own, key: "copy-number")?.detach()
            if mark.copy != 1 { own.addChild(Self.kvpSlot("copy-number", leaf("slot:value", String(mark.copy), attributes: ["type": "integer"]))) }
            if children(own, localName: "slot").isEmpty { findSlot(slots, key: "tax-US")?.detach() }
            setStringSlot(slots, key: "tax-related", value: "true")
        } else {
            findSlot(slots, key: "tax-US")?.detach()
        }
        if children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    private func madeFrame(_ key: String, in outer: XNode) -> XNode {
        if let known = frame(key, in: outer) { return known }
        let new = XNode(name: "slot:value", attributes: ["type": "frame"])
        outer.addChild(Self.kvpSlot(key, new))
        return new
    }

    private func bookSlots() -> XNode {
        firstChild(book, localName: "slots") ?? {
            let new = XNode(name: "book:slots")
            book.insertChild(new, at: (firstChild(book, localName: "id")?.indexInParent ?? -1) + 1)
            return new
        }()
    }

    // MARK: Trading accounts

    // Found by letting GnuCash 5.16 put them into two books (scripts/make-trading-fixtures.py): in an entry that touches several currencies
    // or shares, each of these gets a side of its own in "Trading:CURRENCY:EUR" that makes up for what all other sides in it come to.

    private struct Unit: Hashable {
        let space: String, code: String
    }

    private func accountOption(_ key: String) -> String {
        firstChild(book, localName: "slots").flatMap { frame("options", in: $0) }.flatMap { frame("Accounts", in: $0) }.flatMap { findSlot($0, key: key) }.map { text($0, "value") } ?? ""
    }

    private func setAccountOption(_ key: String, _ value: String?, type: String = "string") {
        let slots = bookSlots(), options = madeFrame("options", in: slots), accounts = madeFrame("Accounts", in: options)
        findSlot(accounts, key: key)?.detach()
        if let value { accounts.addChild(Self.kvpSlot(key, leaf("slot:value", value, attributes: ["type": type]))) }
        if children(accounts, localName: "slot").isEmpty { findSlot(options, key: "Accounts")?.detach() }
        if children(options, localName: "slot").isEmpty { findSlot(slots, key: "options")?.detach() }
        if children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    private static let lockKey = "Day Threshold for Read-Only Transactions (red line)", numberKey = "Use Split Action Field for Number"

    var rules: BookRules {
        get { BookRules(lockDays: Int(accountOption(Self.lockKey).prefix { $0 != "." }) ?? 0, numbersSides: accountOption(Self.numberKey) == "t") }
        set {
            setAccountOption(Self.lockKey, newValue.lockDays > 0 ? String(newValue.lockDays) : nil, type: "double")
            setAccountOption(Self.numberKey, newValue.numbersSides ? "t" : nil)
        }
    }

    /// The side that carries the number: the one in the bank account, or the first.
    private func numberedSide(_ transaction: XNode) -> XNode? {
        let all = splitNodes(transaction)
        return all.first { side in
            guidValue(side, localName: "account").flatMap { accountIndex[$0] }.map { ["BANK", "CASH", "CREDIT"].contains(text($0, "type")) } ?? false
        } ?? all.first
    }

    private func number(of transaction: XNode) -> String {
        if accountOption(Self.numberKey) == "t" {
            let action = numberedSide(transaction).map { text($0, "action") } ?? ""
            if !action.isEmpty { return action }
        }
        return text(transaction, "num")
    }

    // GnuCash spells the third one like this.
    private static let limitKeys = (higher: "higher-value", lower: "lower-value", inside: "inlude-sub-accts")

    func balanceLimits() -> [Guid: BalanceLimits] {
        accountIndex.compactMapValues { node in
            guard let own = firstChild(node, localName: "slots").flatMap({ frame("balance-limit", in: $0) }) else { return nil }
            func money(_ key: String) -> Money? { findSlot(own, key: key).flatMap { rational(text($0, "value")) } }
            let limits = BalanceLimits(
                higher: money(Self.limitKeys.higher), lower: money(Self.limitKeys.lower),
                includesInside: findSlot(own, key: Self.limitKeys.inside).map { ["true", "1"].contains(text($0, "value")) } ?? false)
            return limits.isEmpty ? nil : limits
        }
    }

    func setBalanceLimits(_ limits: BalanceLimits?, ofAccount guid: Guid) {
        changeSlots(ofAccount: guid) { slots in
            findSlot(slots, key: "balance-limit")?.detach()
            guard let limits, !limits.isEmpty else { return }
            let own = madeFrame("balance-limit", in: slots)
            func add(_ key: String, _ money: Money?) {
                if let money { own.addChild(Self.kvpSlot(key, leaf("slot:value", "\(money.num)/\(money.denom)", attributes: ["type": "numeric"]))) }
            }
            add(Self.limitKeys.higher, limits.higher)
            if limits.includesInside { setStringSlot(own, key: Self.limitKeys.inside, value: "true") }
            add(Self.limitKeys.lower, limits.lower)
        }
    }

    /// Set by "Use Trading Accounts" in the settings of the book.
    var usesTrading: Bool {
        get {
            firstChild(book, localName: "slots").flatMap { frame("options", in: $0) }.flatMap { frame("Accounts", in: $0) }
                .flatMap { findSlot($0, key: "Use Trading Accounts") }.map { text($0, "value") == "t" } ?? false
        }
        set {
            let slots = bookSlots(), options = madeFrame("options", in: slots), accounts = madeFrame("Accounts", in: options)
            setStringSlot(accounts, key: "Use Trading Accounts", value: newValue ? "t" : nil)
            if children(accounts, localName: "slot").isEmpty { findSlot(options, key: "Accounts")?.detach() }
            if children(options, localName: "slot").isEmpty { findSlot(slots, key: "options")?.detach() }
            if children(slots, localName: "slot").isEmpty { slots.detach() }
        }
    }

    func tradingAccounts() -> Set<Guid> {
        if let cachedTrading { return cachedTrading }
        let found = Set(accountIndex.filter { text($0.value, "type") == "TRADING" }.keys)
        cachedTrading = found
        return found
    }

    /// Nobody enters these sides, and everything adds up without them.
    private func withoutTrading(_ row: TransactionRow) -> TransactionRow {
        let trading = tradingAccounts()
        guard !trading.isEmpty, row.splits.contains(where: { trading.contains($0.accountGuid) }) else { return row }
        return row.with(splits: row.splits.filter { !trading.contains($0.accountGuid) })
    }

    /// Makes the sides in trading accounts what they have to be: in all entries, or only in those that may have been changed. Without the
    /// setting it looks after entries that have such sides already.
    func balanceTrading(inAll: Bool = false) throws {
        let isOn = usesTrading, trading = tradingAccounts()
        guard isOn || !trading.isEmpty else { return }
        let units = accountIndex.compactMapValues { node in
            firstChild(node, localName: "commodity").map { Unit(space: text($0, "space") == "ISO4217" ? "CURRENCY" : text($0, "space"), code: text($0, "id")) }
        }
        for node in children(book, localName: "transaction") where inAll || node.folded == nil {
            guard let row = transactionRow(node), !row.voided else { continue }
            let had = row.splits.filter { trading.contains($0.accountGuid) }
            guard isOn || !had.isEmpty else { continue }
            var sums: [(unit: Unit, value: Money, amount: Money)] = [], isKnown = true
            for split in row.splits where !trading.contains(split.accountGuid) {
                guard let unit = units[split.accountGuid] else {
                    isKnown = false
                    break
                }
                let place = sums.firstIndex { $0.unit == unit } ?? sums.count
                if place == sums.count { sums.append((unit, .zero, .zero)) }
                sums[place].value = try Money.add(sums[place].value, split.value)
                sums[place].amount = try Money.add(sums[place].amount, split.quantity ?? split.value)
            }
            guard isKnown else { continue }
            sums.removeAll { $0.value.num == 0 && $0.amount.num == 0 }
            func isRight(_ sum: (unit: Unit, value: Money, amount: Money)) -> Bool {
                had.contains { units[$0.accountGuid] == sum.unit && $0.value.normalized() == sum.value.negated().normalized() && ($0.quantity ?? $0.value).normalized() == sum.amount.negated().normalized() }
            }
            if had.count == sums.count, sums.allSatisfy(isRight) { continue }
            invalidateTransactionsCache()
            let container = firstChild(node, localName: "splits") ?? node, coins = max(row.splits.map(\.value.denom).max() ?? 1, Money.coins(of: currency(of: row.guid) ?? currency()?.code ?? "USD"))
            for split in children(container, localName: "split") where guidValue(split, localName: "account").map(trading.contains) == true { split.detach() }
            for sum in sums {
                let account = tradingAccount(for: sum.unit), smallest = max(
                    row.splits.filter { units[$0.accountGuid] == sum.unit }.map { ($0.quantity ?? $0.value).denom }.max() ?? 1, accountIndex[account].flatMap { Int64(text($0, "commodity-scu")) } ?? 1)
                func written(_ money: Money, _ fraction: Int64) -> String {
                    let exact = money.negated().normalized()
                    return fraction % exact.denom == 0 ? "\(exact.num * (fraction / exact.denom))/\(fraction)" : "\(exact.num)/\(exact.denom)"
                }
                let side = XNode(name: "trn:split")
                side.addChild(leaf("split:id", Self.derived(row.guid.rawValue + account.rawValue).rawValue, attributes: ["type": "guid"]))
                side.addChild(leaf("split:reconciled-state", "n"))
                side.addChild(leaf("split:value", written(sum.value, coins)))
                side.addChild(leaf("split:quantity", written(sum.amount, smallest)))
                side.addChild(leaf("split:account", account.rawValue, attributes: ["type": "guid"]))
                container.addChild(side)
            }
        }
    }

    /// "Trading:CURRENCY:EUR", made when it is not there.
    private func tradingAccount(for unit: Unit) -> Guid {
        let trading = accounts().filter { $0.type == "TRADING" }
        let root = accounts().first { $0.type == "ROOT" && $0.parentGuid == nil && $0.name != "Template Root" }?.guid
        func made(_ name: String, in parent: Guid?, _ own: Unit?) -> Guid {
            if let known = accounts().first(where: { $0.type == "TRADING" && $0.name == name && $0.parentGuid == parent }) { return known.guid }
            let guid = Self.derived("trading" + name + (parent?.rawValue ?? ""))
            _ = createAccount(guid: guid, name: name, type: "TRADING", parentGuid: parent, code: "", description: "", hidden: false, placeholder: own == nil, commodityGuid: nil)
            // As an account that is kept in it says it.
            if let own, let node = accountIndex[guid], let same = children(book, localName: "account").first(where: { one in
                guidValue(one, localName: "id") != guid && firstChild(one, localName: "commodity").map { text($0, "space") == own.space && text($0, "id") == own.code } == true
            }) {
                firstChild(node, localName: "commodity")?.detach()
                firstChild(node, localName: "commodity-scu")?.detach()
                let place = (firstChild(node, localName: "type")?.indexInParent ?? 2) + 1, commodity = XNode(name: "act:commodity")
                commodity.addChild(leaf("cmdty:space", own.space))
                commodity.addChild(leaf("cmdty:id", own.code))
                node.insertChild(commodity, at: place)
                node.insertChild(leaf("act:commodity-scu", text(same, "commodity-scu")), at: place + 1)
            }
            return guid
        }
        // Each language of GnuCash has its own name for the first one.
        let top = trading.first { $0.parentGuid == root }?.guid ?? made("Trading", in: root, nil)
        return made(unit.code, in: made(unit.space, in: top, nil), unit)
    }

    /// Always the same one for the same words, so that nothing changes when nothing has changed.
    private static func derived(_ words: String) -> Guid {
        var parts: [UInt64] = [0xcbf2_9ce4_8422_2325, 0x6c62_272e_07bb_0142]
        for byte in words.utf8 { for index in parts.indices { parts[index] = (parts[index] ^ (UInt64(byte) &+ UInt64(index) &* 97)) &* 0x100_0000_01b3 } }
        let digits = parts.map { number in
            let text = String(number, radix: 16)
            return String(repeating: "0", count: 16 - text.count) + text
        }.joined()
        return Guid(digits)!
    }

    // MARK: Counters

    /// GnuCash counts customers, invoices and so on for the whole book.
    func counter(_ key: String) -> Int64 {
        counters()?.children.first { text($0, "key") == key }.flatMap { Int64(text($0, "value")) } ?? 0
    }

    func setCounter(_ key: String, _ value: Int64) {
        if let slot = counters()?.children.first(where: { text($0, "key") == key }) {
            firstChild(slot, localName: "value")?.text = String(value)
            return
        }
        let frame = counters() ?? {
            let new = XNode(name: "slot:value", attributes: ["type": "frame"])
            bookSlots().addChild(Self.kvpSlot("counters", new))
            return new
        }()
        frame.addChild(Self.kvpSlot(key, leaf("slot:value", String(value), attributes: ["type": "integer"])))
    }

    private func businessFrame() -> XNode? {
        firstChild(book, localName: "slots").flatMap { frame("options", in: $0) }.flatMap { frame("Business", in: $0) }
    }

    /// Puts something into the settings of the business, or takes it out.
    private func setBusinessSlot(_ key: String, _ value: XNode?) {
        guard value != nil || businessFrame() != nil else { return }
        let slots = bookSlots(), options = madeFrame("options", in: slots), business = madeFrame("Business", in: options)
        findSlot(business, key: key)?.detach()
        if let value { business.addChild(Self.kvpSlot(key, value)) }
        if children(business, localName: "slot").isEmpty { findSlot(options, key: "Business")?.detach() }
        if children(options, localName: "slot").isEmpty { findSlot(slots, key: "options")?.detach() }
        if children(slots, localName: "slot").isEmpty { slots.detach() }
    }

    private static func usualTaxKey(_ ofVendors: Bool) -> String { ofVendors ? "Default Vendor Tax Table" : "Default Customer Tax Table" }

    func usualTax(ofVendors: Bool) -> Guid? { businessFrame().flatMap { findSlot($0, key: Self.usualTaxKey(ofVendors)) }.flatMap { guidValue($0, localName: "value") } }

    func setUsualTax(_ tax: Guid?, ofVendors: Bool) {
        setBusinessSlot(Self.usualTaxKey(ofVendors), tax.map { leaf("slot:value", $0.rawValue, attributes: ["type": "guid"]) })
    }

    func fancyDates() -> (name: String, pattern: String)? {
        guard let dates = businessFrame().flatMap({ frame("Fancy Date Format", in: $0) }) else { return nil }
        func part(_ key: String) -> String { findSlot(dates, key: key).map { text($0, "value") } ?? "" }
        let pattern = part("custom")
        return pattern.isEmpty || part("fmt") == "unset" ? nil : (part("fmt"), pattern)
    }

    func setFancyDates(_ dates: (name: String, pattern: String)?) {
        setBusinessSlot("Fancy Date Format", dates.map { dates in
            let frame = XNode(name: "slot:value", attributes: ["type": "frame"])
            for (key, value, type) in [("custom", dates.pattern, "string"), ("fmt", dates.name, "string"), ("month", "number", "string"), ("years", "1", "integer")] {
                frame.addChild(Self.kvpSlot(key, leaf("slot:value", value, attributes: ["type": type])))
            }
            return frame
        })
    }

    func counterFormat(_ key: String) -> String {
        firstChild(book, localName: "slots").flatMap { frame("counter_formats", in: $0) }.flatMap { findSlot($0, key: key) }.map { text($0, "value") } ?? ""
    }

    func setCounterFormat(_ key: String, _ format: String) {
        let formats = madeFrame("counter_formats", in: bookSlots())
        findSlot(formats, key: key)?.detach()
        formats.addChild(Self.kvpSlot(key, leaf("slot:value", format, attributes: ["type": "string"])))
    }

    private func counters() -> XNode? {
        firstChild(book, localName: "slots").flatMap { findSlot($0, key: "counters") }.flatMap { firstChild($0, localName: "value") }
    }
}
