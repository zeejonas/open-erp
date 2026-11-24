import Fluent
import Vapor

/// A vendor invoice owed by one company. Its total is the sum of its lines.
final class Payable: Model, @unchecked Sendable {
    static let schema = "payables"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "company_id") var company: Company
    @Parent(key: "vendor_id") var vendor: Vendor

    @Field(key: "number") var number: String
    /// The vendor's own invoice number. A vendor should not bill the same number twice.
    @Field(key: "vendor_invoice_number") var vendorInvoiceNumber: String

    @Field(key: "invoice_date") var invoiceDate: Date
    @Field(key: "due_date") var dueDate: Date
    @Field(key: "status") var status: DocumentStatus

    @Children(for: \.$payable)
    var lines: [PayableLine]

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
        vendorInvoiceNumber: String,
        invoiceDate: Date,
        dueDate: Date,
        status: DocumentStatus = .draft,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$company.id = companyID
        self.$vendor.id = vendorID
        self.number = number
        self.vendorInvoiceNumber = vendorInvoiceNumber
        self.invoiceDate = invoiceDate
        self.dueDate = dueDate
        self.status = status
        self.$createdBy.id = createdByID
    }
}
