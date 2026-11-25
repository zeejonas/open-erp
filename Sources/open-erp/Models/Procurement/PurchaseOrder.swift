import Fluent
import Vapor

enum PurchaseOrderStatus: String, Codable, CaseIterable, Sendable {
    case draft, open, closed, discarded
}

/// The permanent identity of an order. Its terms live in its revisions.
final class PurchaseOrder: Model, @unchecked Sendable {
    static let schema = "purchase_orders"

    @ID(key: .id) var id: UUID?
    @Field(key: "organization_id") var organizationID: UUID
    @Field(key: "company_id") var companyID: UUID
    @Field(key: "vendor_id") var vendorID: UUID
    /// Assigned when the order is first issued.
    @OptionalField(key: "number") var number: Int64?
    @Field(key: "status") var status: PurchaseOrderStatus
    @Field(key: "currency") var currency: String
    /// Where an order opened outside this system came from.
    @OptionalField(key: "import_source") var importSource: String?
    /// The current issued revision.
    @OptionalField(key: "revision") var revision: Int?
    @Field(key: "created_by") var createdBy: UUID
    @Field(key: "updated_by") var updatedBy: UUID
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?

    init() {}

    init(company: Company, vendorID: UUID, importSource: String?, actorID: UUID) throws {
        id = UUID()
        organizationID = company.$organization.id
        companyID = try company.requireID()
        self.vendorID = vendorID
        status = .draft
        currency = company.baseCurrency
        self.importSource = importSource
        createdBy = actorID
        updatedBy = actorID
    }

    static func scoped(_ organizationID: UUID, companyID: UUID, on db: any Database) -> QueryBuilder<PurchaseOrder> {
        query(on: db).filter(\.$organizationID == organizationID).filter(\.$companyID == companyID)
    }
}
