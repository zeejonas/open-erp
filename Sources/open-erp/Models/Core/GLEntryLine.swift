import Fluent
import Vapor

/// One side of a journal entry: an amount in either `debit` or `credit`, never both.
final class GLEntryLine: Model, @unchecked Sendable {
    static let schema = "gl_entry_lines"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "entry_id") var entry: GLEntry

    @Field(key: "line_number") var lineNumber: Int
    @Parent(key: "gl_account_id") var glAccount: GLAccount
    @OptionalField(key: "description") var description: String?

    @Field(key: "debit") var debit: Decimal
    @Field(key: "credit") var credit: Decimal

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
        entryID: UUID,
        lineNumber: Int,
        glAccountID: UUID,
        description: String? = nil,
        debit: Decimal = 0,
        credit: Decimal = 0,
        departmentID: UUID? = nil,
        locationID: UUID? = nil,
        projectID: UUID? = nil,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$entry.id = entryID
        self.lineNumber = lineNumber
        self.$glAccount.id = glAccountID
        self.description = description
        self.debit = debit
        self.credit = credit
        self.$department.id = departmentID
        self.$location.id = locationID
        self.$project.id = projectID
        self.$createdBy.id = createdByID
    }
}
