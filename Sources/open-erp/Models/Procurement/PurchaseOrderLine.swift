import Fluent
import Vapor

enum PurchaseItemType: String, Codable, CaseIterable, Sendable {
    case goods, services
}

enum MatchBasis: String, Codable, CaseIterable, Sendable {
    case quantity, amount
}

enum MatchPolicy: String, Codable, CaseIterable, Sendable {
    case twoWay = "two_way"
    case threeWay = "three_way"
}

/// The stable identity of an order line across revisions.
final class PurchaseOrderLine: Model, @unchecked Sendable {
    static let schema = "purchase_order_lines"

    @ID(key: .id) var id: UUID?
    @Field(key: "organization_id") var organizationID: UUID
    @Field(key: "purchase_order_id") var purchaseOrderID: UUID
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?

    init() {}

    init(order: PurchaseOrder) throws {
        id = UUID()
        organizationID = order.organizationID
        purchaseOrderID = try order.requireID()
    }
}

/// One line's terms in one revision.
final class PurchaseOrderRevisionLine: Model, @unchecked Sendable {
    static let schema = "purchase_order_revision_lines"

    @ID(key: .id) var id: UUID?
    @Field(key: "organization_id") var organizationID: UUID
    @Field(key: "purchase_order_id") var purchaseOrderID: UUID
    @Field(key: "revision_id") var revisionID: UUID
    @Field(key: "line_id") var lineID: UUID
    @Field(key: "line_number") var lineNumber: Int
    @Field(key: "description") var lineDescription: String
    @Field(key: "item_type") var itemType: PurchaseItemType
    @Field(key: "gl_account_id") var glAccountID: UUID
    @Field(key: "match_basis") var matchBasis: MatchBasis
    @Field(key: "match_policy") var matchPolicy: MatchPolicy
    @OptionalField(key: "unit") var unit: String?
    @OptionalField(key: "quantity") var quantity: Decimal?
    @OptionalField(key: "unit_price") var unitPrice: Decimal?
    @OptionalField(key: "fee") var fee: Decimal?
    @Field(key: "tax") var tax: Decimal
    @Field(key: "freight") var freight: Decimal
    @Field(key: "total") var total: Decimal
    @OptionalField(key: "manufacturer") var manufacturer: String?
    @OptionalField(key: "part_number") var partNumber: String?
    @OptionalField(key: "vendor_sku") var vendorSKU: String?
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?

    init() {}
}
