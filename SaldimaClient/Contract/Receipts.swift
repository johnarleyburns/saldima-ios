// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A receipt. The picture itself arrives beside this reply.
public struct GetReceipt: ToolCall, Equatable {
    public static let name = "get_receipt"

    public let transactionId: Guid

    public init(transactionId: Guid) {
        self.transactionId = transactionId
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let transactionId: Guid
        public let mimeType: String
        public let sizeBytes: Int

        public init(transactionId: Guid, mimeType: String, sizeBytes: Int) {
            self.transactionId = transactionId
            self.mimeType = mimeType
            self.sizeBytes = sizeBytes
        }
    }
}

/// A picture to send.
public struct ReceiptImage: Encodable, Equatable, Sendable {
    public enum MimeType: String, Encodable, Sendable {
        case jpeg = "image/jpeg"
        case png = "image/png"
    }

    public let mimeType: MimeType
    public let dataBase64: String

    public init(_ data: Data, mimeType: MimeType) {
        self.mimeType = mimeType
        self.dataBase64 = data.base64EncodedString()
    }
}

/// Posts an expense with its receipt, or, as a dry run, looks for one already there.
public struct CreateReceipt: ToolCall, Equatable {
    public static let name = "create_receipt"

    /// The same for every retry of one receipt, so it is posted once.
    public let idempotencyKey: String
    public let image: ReceiptImage?
    public let date: Day
    public let description: String
    public let amount: Amount
    public let expenseAccountId: Guid
    public let paymentAccountId: Guid
    public let dryRun: Bool?

    public init(
        idempotencyKey: String,
        image: ReceiptImage? = nil,
        date: Day,
        description: String,
        amount: Amount,
        expenseAccountId: Guid,
        paymentAccountId: Guid,
        dryRun: Bool? = nil
    ) {
        self.idempotencyKey = idempotencyKey
        self.image = image
        self.date = date
        self.description = description
        self.amount = amount
        self.expenseAccountId = expenseAccountId
        self.paymentAccountId = paymentAccountId
        self.dryRun = dryRun
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let transactionId: Guid?
        public let possibleMatches: [PossibleMatch]
        public let dryRun: Bool

        public init(transactionId: Guid? = nil, possibleMatches: [PossibleMatch], dryRun: Bool) {
            self.transactionId = transactionId
            self.possibleMatches = possibleMatches
            self.dryRun = dryRun
        }

        public struct PossibleMatch: Codable, Equatable, Sendable, Identifiable {
            public let transactionId: Guid
            public let date: Day
            public let description: String
            public let amount: Amount
            public let hasReceipt: Bool

            public init(
                transactionId: Guid,
                date: Day,
                description: String,
                amount: Amount,
                hasReceipt: Bool
            ) {
                self.transactionId = transactionId
                self.date = date
                self.description = description
                self.amount = amount
                self.hasReceipt = hasReceipt
            }

            public var id: Guid { transactionId }
        }
    }
}

/// Adds a picture to a transaction that is already in the book.
public struct AttachReceipt: ToolCall, Equatable {
    public static let name = "attach_receipt"

    public let idempotencyKey: String
    public let transactionId: Guid
    public let image: ReceiptImage
    public let replace: Bool?

    public init(idempotencyKey: String, transactionId: Guid, image: ReceiptImage, replace: Bool? = nil) {
        self.idempotencyKey = idempotencyKey
        self.transactionId = transactionId
        self.image = image
        self.replace = replace
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let transactionId: Guid
        public let replaced: Bool

        public init(transactionId: Guid, replaced: Bool) {
            self.transactionId = transactionId
            self.replaced = replaced
        }
    }
}
