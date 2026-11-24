import Fluent
import Vapor

enum PurchaseOrderStatus: String, Codable, CaseIterable, Sendable {
    case draft
    case open
    case closed
    case cancelled
}

final class PurchaseOrder: Model, @unchecked Sendable {
    static let schema = "purchase_orders"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "company_id") var company: Company
    @Parent(key: "vendor_id") var vendor: Vendor

    @Field(key: "number") var number: String
    @Field(key: "status") var status: PurchaseOrderStatus

    @Field(key: "issue_date") var issueDate: Date
    @Field(key: "expected_by_date") var expectedByDate: Date

    @Children(for: \.$purchaseOrder)
    var lines: [PurchaseOrderLine]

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
        vendorID: UUID,
        number: String,
        status: PurchaseOrderStatus = .draft,
        issueDate: Date,
        expectedByDate: Date,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$company.id = companyID
        self.$vendor.id = vendorID
        self.number = number
        self.status = status
        self.issueDate = issueDate
        self.expectedByDate = expectedByDate
        self.$createdBy.id = createdByID
    }
}
