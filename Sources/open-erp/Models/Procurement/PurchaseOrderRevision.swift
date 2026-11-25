import Fluent
import Vapor

enum PurchaseOrderRevisionStatus: String, Codable, CaseIterable, Sendable {
    case draft, issued, discarded
}

/// A working draft of an order, frozen in place when it is issued or discarded.
final class PurchaseOrderRevision: Model, @unchecked Sendable {
    static let schema = "purchase_order_revisions"

    @ID(key: .id) var id: UUID?
    @Field(key: "organization_id") var organizationID: UUID
    @Field(key: "company_id") var companyID: UUID
    @Field(key: "vendor_id") var vendorID: UUID
    @Field(key: "purchase_order_id") var purchaseOrderID: UUID
    @Field(key: "status") var status: PurchaseOrderRevisionStatus
    @Field(key: "edit") var edit: Int
    /// The issued revision this draft amends.
    @OptionalField(key: "base_revision") var baseRevision: Int?
    @OptionalField(key: "revision") var revision: Int?
    @Field(key: "issue_date") var issueDate: CalendarDate
    @OptionalField(key: "expected_by_date") var expectedByDate: CalendarDate?
    /// Set when the revision closes the remaining commitment instead of changing terms.
    @OptionalField(key: "close_reason") var closeReason: String?
    @Field(key: "total") var total: Decimal
    @OptionalField(key: "vendor_version_id") var vendorVersionID: UUID?
    @OptionalField(key: "duty_evidence") var dutyEvidence: DutyEvidence?
    @OptionalField(key: "approval_request_id") var approvalRequestID: UUID?
    @OptionalField(key: "issued_at") var issuedAt: Date?
    @Field(key: "created_by") var createdBy: UUID
    @Field(key: "updated_by") var updatedBy: UUID
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?

    init() {}

    init(order: PurchaseOrder, issueDate: CalendarDate, expectedByDate: CalendarDate?, closeReason: String? = nil, actorID: UUID) throws {
        id = UUID()
        organizationID = order.organizationID
        companyID = order.companyID
        vendorID = order.vendorID
        purchaseOrderID = try order.requireID()
        status = .draft
        edit = 1
        baseRevision = order.revision
        self.issueDate = issueDate
        self.expectedByDate = expectedByDate
        self.closeReason = closeReason
        total = 0
        createdBy = actorID
        updatedBy = actorID
    }

    static func working(_ orderID: UUID, on db: any Database) -> QueryBuilder<PurchaseOrderRevision> {
        query(on: db).filter(\.$purchaseOrderID == orderID).filter(\.$status == .draft)
    }

    static func issued(_ orderID: UUID, on db: any Database) -> QueryBuilder<PurchaseOrderRevision> {
        query(on: db).filter(\.$purchaseOrderID == orderID).filter(\.$status == .issued)
    }

    func lines(on db: any Database) async throws -> [PurchaseOrderRevisionLine] {
        try await PurchaseOrderRevisionLine.query(on: db)
            .filter(\.$organizationID == organizationID).filter(\.$purchaseOrderID == purchaseOrderID)
            .filter(\.$revisionID == requireID()).sort(\.$lineNumber).all()
    }
}
