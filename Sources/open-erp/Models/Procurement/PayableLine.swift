import Fluent
import Vapor

final class PayableLine: Model, @unchecked Sendable {
    static let schema = "payable_lines"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "payable_id") var payable: Payable

    @Field(key: "line_number") var lineNumber: Int

    @Parent(key: "gl_account_id") var glAccount: GLAccount
    @Field(key: "product") var product: String

    @Field(key: "quantity") var quantity: Decimal
    @Field(key: "unit_price") var unitPrice: Decimal
    @Field(key: "tax") var tax: Decimal
    @Field(key: "freight") var freight: Decimal
    @Field(key: "total") var total: Decimal

    @OptionalField(key: "service_date_start") var serviceDateStart: Date?
    @OptionalField(key: "service_date_end") var serviceDateEnd: Date?

    @OptionalParent(key: "department_id") var department: Department?
    @OptionalParent(key: "location_id") var location: Location?
    @OptionalParent(key: "project_id") var project: Project?

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(
        organizationID: UUID,
        payableID: UUID,
        lineNumber: Int,
        glAccountID: UUID,
        product: String,
        quantity: Decimal,
        unitPrice: Decimal,
        tax: Decimal = 0,
        freight: Decimal = 0,
        total: Decimal,
        serviceDateStart: Date? = nil,
        serviceDateEnd: Date? = nil,
        departmentID: UUID? = nil,
        locationID: UUID? = nil,
        projectID: UUID? = nil,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$payable.id = payableID
        self.lineNumber = lineNumber
        self.$glAccount.id = glAccountID
        self.product = product
        self.quantity = quantity
        self.unitPrice = unitPrice
        self.tax = tax
        self.freight = freight
        self.total = total
        self.serviceDateStart = serviceDateStart
        self.serviceDateEnd = serviceDateEnd
        self.$department.id = departmentID
        self.$location.id = locationID
        self.$project.id = projectID
        self.$createdBy.id = createdByID
    }
}
