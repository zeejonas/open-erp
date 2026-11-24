import Fluent
import Vapor

/// Goods or services received against a purchase order.
final class PurchaseReceipt: Model, @unchecked Sendable {
    static let schema = "purchase_receipts"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "company_id") var company: Company
    @Parent(key: "purchase_order_id") var purchaseOrder: PurchaseOrder

    @Field(key: "number") var number: String
    @Field(key: "received_date") var receivedDate: Date
    @Field(key: "status") var status: DocumentStatus

    @Children(for: \.$purchaseReceipt)
    var lines: [PurchaseReceiptLine]

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(
        organizationID: UUID,
        companyID: UUID,
        purchaseOrderID: UUID,
        number: String,
        receivedDate: Date,
        status: DocumentStatus = .draft,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$company.id = companyID
        self.$purchaseOrder.id = purchaseOrderID
        self.number = number
        self.receivedDate = receivedDate
        self.status = status
        self.$createdBy.id = createdByID
    }
}
