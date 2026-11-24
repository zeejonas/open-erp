import Fluent
import Vapor

/// Applies part of a payment line to an invoice line. A payable line is paid in full once its applications sum to its total.
final class PaymentLinePayableLine: Model, @unchecked Sendable {
    static let schema = "payment_line_payable_lines"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "payment_line_id") var paymentLine: PaymentLine
    @Parent(key: "payable_line_id") var payableLine: PayableLine

    @Field(key: "amount") var amount: Decimal

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(
        organizationID: UUID,
        paymentLineID: UUID,
        payableLineID: UUID,
        amount: Decimal,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$paymentLine.id = paymentLineID
        self.$payableLine.id = payableLineID
        self.amount = amount
        self.$createdBy.id = createdByID
    }
}
