import Fluent
import Vapor

/// An amount paid out against one GL account, normally accounts payable. Invoice lines it settles are linked by `PaymentLinePayableLine`.
final class PaymentLine: Model, @unchecked Sendable {
    static let schema = "payment_lines"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "payment_id") var payment: Payment

    @Field(key: "line_number") var lineNumber: Int
    @Parent(key: "gl_account_id") var glAccount: GLAccount
    @Field(key: "amount") var amount: Decimal

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(
        organizationID: UUID,
        paymentID: UUID,
        lineNumber: Int,
        glAccountID: UUID,
        amount: Decimal,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$payment.id = paymentID
        self.lineNumber = lineNumber
        self.$glAccount.id = glAccountID
        self.amount = amount
        self.$createdBy.id = createdByID
    }
}
