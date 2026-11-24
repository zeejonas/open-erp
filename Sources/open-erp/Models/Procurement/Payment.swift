import Fluent
import Vapor

enum PaymentMethod: String, Codable, CaseIterable, Sendable {
    case check
    case ach
    case wire
    case card
}

/// Money paid to a vendor from a bank account. Its amount is the sum of its lines.
final class Payment: Model, @unchecked Sendable {
    static let schema = "payments"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "company_id") var company: Company
    @Parent(key: "vendor_id") var vendor: Vendor
    /// The account the money leaves.
    @Parent(key: "bank_account_id") var bankAccount: GLAccount

    @Field(key: "number") var number: String
    @Field(key: "payment_date") var paymentDate: Date
    @Field(key: "method") var method: PaymentMethod
    /// A check number, wire trace, or similar external reference.
    @OptionalField(key: "reference") var reference: String?
    @Field(key: "status") var status: DocumentStatus

    @Children(for: \.$payment)
    var lines: [PaymentLine]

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
        bankAccountID: UUID,
        number: String,
        paymentDate: Date,
        method: PaymentMethod,
        reference: String? = nil,
        status: DocumentStatus = .draft,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$company.id = companyID
        self.$vendor.id = vendorID
        self.$bankAccount.id = bankAccountID
        self.number = number
        self.paymentDate = paymentDate
        self.method = method
        self.reference = reference
        self.status = status
        self.$createdBy.id = createdByID
    }
}
