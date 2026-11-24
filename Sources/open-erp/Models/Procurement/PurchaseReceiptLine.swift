import Fluent
import Vapor

final class PurchaseReceiptLine: Model, @unchecked Sendable {
    static let schema = "purchase_receipt_lines"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "purchase_receipt_id") var purchaseReceipt: PurchaseReceipt
    @Parent(key: "purchase_order_line_id") var purchaseOrderLine: PurchaseOrderLine

    @Field(key: "line_number") var lineNumber: Int
    @Field(key: "quantity") var quantity: Decimal

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(
        organizationID: UUID,
        purchaseReceiptID: UUID,
        purchaseOrderLineID: UUID,
        lineNumber: Int,
        quantity: Decimal,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$purchaseReceipt.id = purchaseReceiptID
        self.$purchaseOrderLine.id = purchaseOrderLineID
        self.lineNumber = lineNumber
        self.quantity = quantity
        self.$createdBy.id = createdByID
    }
}
