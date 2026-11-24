import Fluent
import Vapor

/// Matches an invoice line to the purchase order line it bills and, when known, the receipt line that delivered it.
/// `quantity` is the amount of the order line this invoice line covers, so one order line can be billed in parts.
final class PayableLinePurchasingLine: Model, @unchecked Sendable {
    static let schema = "payable_line_purchasing_lines"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "payable_line_id") var payableLine: PayableLine
    @Parent(key: "purchase_order_line_id") var purchaseOrderLine: PurchaseOrderLine
    @OptionalParent(key: "purchase_receipt_line_id") var purchaseReceiptLine: PurchaseReceiptLine?

    @Field(key: "quantity") var quantity: Decimal?
    @Field(key: "amount") var amount: Decimal?

    // Don't allow modifications. 
    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(
        organizationID: UUID,
        payableLineID: UUID,
        purchaseOrderLineID: UUID,
        purchaseReceiptLineID: UUID? = nil,
        quantity: Decimal,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$payableLine.id = payableLineID
        self.$purchaseOrderLine.id = purchaseOrderLineID
        self.$purchaseReceiptLine.id = purchaseReceiptLineID
        self.quantity = quantity
        self.$createdBy.id = createdByID
    }
}
