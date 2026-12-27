// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

// Customers, vendors, invoices and bills. Only the book on the phone answers these.

/// What can be said about a customer or a vendor.
public struct PartnerCard: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var contact: String
    /// Up to four lines.
    public var address: [String]
    public var phone: String
    public var email: String
    public var notes: String

    public init(name: String = "", contact: String = "", address: [String] = [], phone: String = "", email: String = "", notes: String = "") {
        self.name = name
        self.contact = contact
        self.address = address
        self.phone = phone
        self.email = email
        self.notes = notes
    }
}

/// Taken off a line of an invoice.
public struct DiscountText: Codable, Equatable, Hashable, Sendable {
    public enum Order: String, Codable, CaseIterable, Sendable {
        case beforeTax, together, afterTax
    }

    /// "10", of a hundred or in money.
    public var amount: String
    public var isPercent: Bool
    public var order: Order

    public init(amount: String, isPercent: Bool, order: Order = .beforeTax) {
        self.amount = amount
        self.isPercent = isPercent
        self.order = order
    }
}

/// Sales tax on a line.
public struct TaxChoice: Codable, Equatable, Hashable, Sendable {
    public var id: Guid
    /// The price has it in it.
    public var isIncluded: Bool

    public init(id: Guid, isIncluded: Bool) {
        self.id = id
        self.isIncluded = isIncluded
    }
}

/// A sales tax, which can have several parts.
public struct TaxRate: Codable, Equatable, Identifiable, Sendable {
    public struct Part: Codable, Equatable, Hashable, Sendable {
        /// "8.25", of a hundred or in money.
        public var amount: String
        public var isPercent: Bool
        /// Where it waits until it is paid to the state. Nil for the app's own choice.
        public var accountId: Guid?

        public init(amount: String, isPercent: Bool, accountId: Guid?) {
            self.amount = amount
            self.isPercent = isPercent
            self.accountId = accountId
        }
    }

    public let id: Guid
    public let name: String
    public let parts: [Part]
    /// Only on posted invoices, from which a new rate is kept away.
    public let isHidden: Bool

    public init(id: Guid, name: String, parts: [Part], isHidden: Bool = false) {
        self.id = id
        self.name = name
        self.parts = parts
        self.isHidden = isHidden
    }
}

/// A new sales tax, a changed one, or none any more.
public struct SaveTaxRate: ToolCall, Equatable {
    public static let name = "save_tax_rate"

    public let id: Guid
    public let title: String
    /// Nil deletes it.
    public let parts: [TaxRate.Part]?

    public init(id: Guid, title: String, parts: [TaxRate.Part]?) {
        self.id = id
        self.title = title
        self.parts = parts
    }

    public typealias Reply = BusinessDone
}

public struct ListBusiness: ToolCall, Equatable {
    public static let name = "list_business"

    public let kind: BusinessKind

    public init(kind: BusinessKind) { self.kind = kind }

    public struct Partner: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let number: String
        public let card: PartnerCard
        public let isActive: Bool

        public init(id: Guid, number: String, card: PartnerCard, isActive: Bool) {
            self.id = id
            self.number = number
            self.card = card
            self.isActive = isActive
        }
    }

    public struct Line: Codable, Equatable, Sendable {
        public let id: Guid?
        public let date: Day
        public let text: String
        /// "1.5"
        public let quantity: String
        public let price: String
        /// After the discount, and without the tax.
        public let amount: Amount
        public let accountId: Guid?
        public let discount: DiscountText?
        public let tax: TaxChoice?

        public init(
            id: Guid?, date: Day, text: String, quantity: String, price: String, amount: Amount, accountId: Guid?,
            discount: DiscountText? = nil, tax: TaxChoice? = nil
        ) {
            self.discount = discount
            self.tax = tax
            self.id = id
            self.date = date
            self.text = text
            self.quantity = quantity
            self.price = price
            self.amount = amount
            self.accountId = accountId
        }
    }

    /// What a sales tax comes to on one invoice.
    public struct Tax: Codable, Equatable, Sendable {
        public let account: String
        public let amount: Amount

        public init(account: String, amount: Amount) {
            self.account = account
            self.amount = amount
        }
    }

    public struct Payment: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let date: Day
        public let amount: Amount
        public let account: String

        public init(id: Guid, date: Day, amount: Amount, account: String) {
            self.id = id
            self.date = date
            self.amount = amount
            self.account = account
        }
    }

    public struct Document: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let number: String
        public let partnerId: Guid
        public let partnerName: String
        public let opened: Day
        /// Nil while it is a draft, which no account knows of.
        public let posted: Day?
        /// On the cash basis, one that waits for money always has it.
        public let due: Day?
        public let reference: String
        public let notes: String
        public let isCreditNote: Bool
        /// Nil for a draft that cannot be worked out, because its sales tax is not in the book.
        public let total: Amount?
        /// Still to be paid. Negative for a credit. Zero for a draft, unless the book counts
        /// only what is paid: then a draft is an invoice that waits for its money.
        public let open: Amount
        public let lines: [Line]
        public let payments: [Payment]
        /// Its lines can be changed here.
        public let canEdit: Bool
        public let taxes: [Tax]

        public init(
            id: Guid, number: String, partnerId: Guid, partnerName: String, opened: Day, posted: Day?, due: Day?, reference: String,
            notes: String, isCreditNote: Bool, total: Amount?, open: Amount, lines: [Line], payments: [Payment], canEdit: Bool,
            taxes: [Tax] = []
        ) {
            self.taxes = taxes
            self.id = id
            self.number = number
            self.partnerId = partnerId
            self.partnerName = partnerName
            self.opened = opened
            self.posted = posted
            self.due = due
            self.reference = reference
            self.notes = notes
            self.isCreditNote = isCreditNote
            self.total = total
            self.open = open
            self.lines = lines
            self.payments = payments
            self.canEdit = canEdit
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let documents: [Document]
        public let partners: [Partner]
        /// True: they count once they are paid. False: on their own date. Nil: nobody has said.
        public let isCash: Bool?
        public let taxRates: [TaxRate]

        public init(currency: String, documents: [Document], partners: [Partner], isCash: Bool? = nil, taxRates: [TaxRate] = []) {
            self.taxRates = taxRates
            self.isCash = isCash
            self.currency = currency
            self.documents = documents
            self.partners = partners
        }
    }
}

public enum PartnerChoice: Codable, Equatable, Sendable {
    case known(Guid)
    case new(PartnerCard, number: String)
}

/// A new draft, or a changed one.
public struct SaveDocument: ToolCall, Equatable {
    public static let name = "save_document"

    public struct Line: Codable, Equatable, Sendable {
        public let id: Guid?
        public let date: Day
        public let text: String
        public let action: String
        public let quantity: String
        public let price: String
        public let accountId: Guid?
        public let discount: DiscountText?
        public let tax: TaxChoice?

        public init(
            id: Guid? = nil, date: Day, text: String, action: String = "", quantity: String, price: String, accountId: Guid?,
            discount: DiscountText? = nil, tax: TaxChoice? = nil
        ) {
            self.discount = discount
            self.tax = tax
            self.id = id
            self.date = date
            self.text = text
            self.action = action
            self.quantity = quantity
            self.price = price
            self.accountId = accountId
        }
    }

    public let kind: BusinessKind
    /// Chosen by the caller, so that trying again makes no second one.
    public let id: Guid
    public let partner: PartnerChoice
    /// Empty for the next one.
    public let number: String
    public let opened: Day
    /// Nil keeps what it has.
    public let due: Day?
    public let reference: String
    public let notes: String
    public let lines: [Line]

    public init(
        kind: BusinessKind, id: Guid, partner: PartnerChoice, number: String, opened: Day, due: Day? = nil, reference: String, notes: String,
        lines: [Line]
    ) {
        self.due = due
        self.kind = kind
        self.id = id
        self.partner = partner
        self.number = number
        self.opened = opened
        self.reference = reference
        self.notes = notes
        self.lines = lines
    }

    public typealias Reply = BusinessDone
}

public struct BusinessDone: Codable, Equatable, Sendable {
    public let id: Guid

    public init(id: Guid) { self.id = id }
}

/// Posts a draft, takes that back, or deletes a draft.
public struct MoveDocument: ToolCall, Equatable {
    public static let name = "move_document"

    public enum Step: Codable, Equatable, Sendable {
        case post(on: Day, due: Day)
        case unpost
        case delete
    }

    public let id: Guid
    public let step: Step

    public init(id: Guid, step: Step) {
        self.id = id
        self.step = step
    }

    public typealias Reply = BusinessDone
}

public struct PayDocument: ToolCall, Equatable {
    public static let name = "pay_document"

    public let id: Guid
    public let paymentId: Guid
    public let amount: Amount
    public let date: Day
    /// The bank account, say.
    public let accountId: Guid
    public let number: String
    public let memo: String
    /// It is this transaction, which is in the book already. Its own amount, day and
    /// account count then.
    public let existing: Guid?

    public init(
        id: Guid, paymentId: Guid, amount: Amount, date: Day, accountId: Guid, number: String = "", memo: String = "", existing: Guid? = nil
    ) {
        self.existing = existing
        self.id = id
        self.paymentId = paymentId
        self.amount = amount
        self.date = date
        self.accountId = accountId
        self.number = number
        self.memo = memo
    }

    public typealias Reply = BusinessDone
}

/// Changes a customer or a vendor, or deletes one that nothing belongs to.
public struct SavePartner: ToolCall, Equatable {
    public static let name = "save_partner"

    public let id: Guid
    /// Nil deletes it.
    public let card: PartnerCard?

    public init(id: Guid, card: PartnerCard?) {
        self.id = id
        self.card = card
    }

    public typealias Reply = BusinessDone
}

/// Many at once, from a file: all of them or none.
public struct ImportDocuments: ToolCall, Equatable {
    public static let name = "import_documents"

    public struct Item: Encodable, Equatable, Sendable {
        public let document: SaveDocument
        /// Nil for a draft.
        public let posting: Posting?

        public struct Posting: Codable, Equatable, Sendable {
            public let on: Day
            public let due: Day

            public init(on: Day, due: Day) {
                self.on = on
                self.due = due
            }
        }

        public init(document: SaveDocument, posting: Posting?) {
            self.document = document
            self.posting = posting
        }
    }

    public let kind: BusinessKind
    public let items: [Item]

    public init(kind: BusinessKind, items: [Item]) {
        self.kind = kind
        self.items = items
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let count: Int

        public init(count: Int) { self.count = count }
    }
}

/// The invoice or bill is open again. What came from the bank goes back to Review,
/// and what was in the book before stays there.
public struct TakeBackPayment: ToolCall, Equatable {
    public static let name = "take_back_payment"

    public let paymentId: Guid

    public init(paymentId: Guid) { self.paymentId = paymentId }

    public typealias Reply = BusinessDone
}

/// Whether invoices and bills count when they are paid, or on their own date.
public struct SetCashBasis: ToolCall, Equatable {
    public static let name = "set_cash_basis"

    public let isCash: Bool

    public init(isCash: Bool) { self.isCash = isCash }

    public struct Reply: Codable, Equatable, Sendable {
        public init() {}
    }
}

/// What is in the book already and may be the payment of an invoice or bill.
public struct ListPossiblePayments: ToolCall, Equatable {
    public static let name = "list_possible_payments"

    public let documentId: Guid

    public init(documentId: Guid) { self.documentId = documentId }

    public struct Reply: Codable, Equatable, Sendable {
        /// The most likely first.
        public let items: [Item]

        public init(items: [Item]) { self.items = items }
    }

    public struct Item: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let date: Day
        public let description: String
        public let amount: Amount
        public let accountId: Guid

        public init(id: Guid, date: Day, description: String, amount: Amount, accountId: Guid) {
            self.id = id
            self.date = date
            self.description = description
            self.amount = amount
            self.accountId = accountId
        }
    }
}
