import Fluent
import Vapor

final class Vendor: Model, @unchecked Sendable {
    static let schema = "vendors"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization

    @Field(key: "code") var code: String

    @Field(key: "legal_name") var legalName: String
    @OptionalField(key: "dba_name") var dbaName: String?

    @OptionalField(key: "tax_id") var taxId: String?

    @Field(key: "allow_new_purchasing_txns") var allowNewPurchasingTxns: Bool
    @Field(key: "allow_new_bills") var allowNewBills: Bool
    @Field(key: "allow_new_payments") var allowNewPayments: Bool

    @Field(key: "credit_limit") var creditLimit: Decimal
    // Payment Term
    // Preferred Payment Method check/ach/cash/wire etc.
    // Payment Information -- MUST SUPPORT MULTIPLE ACH/WIRE

    @OptionalParent(key: "parent_id") var parentVendor: Vendor?

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(
        organizationID: UUID,
        code: String,
        legalName: String,
        dbaName: String? = nil,
        taxId: String? = nil,
        parentVendorID: UUID? = nil,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.code = code
        self.legalName = legalName
        self.dbaName = dbaName
        self.taxId = taxId
        self.$parentVendor.id = parentVendorID
        self.$createdBy.id = createdByID
    }
}
