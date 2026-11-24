import Fluent
import Vapor

/// One side of a journal entry: an amount in either `debit` or `credit`.
final class GLEntryLine: Model, @unchecked Sendable {
    static let schema = "gl_entry_lines"

    @ID(custom: .id, generatedBy: .database) var id: UUID?
    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "entry_id") var entry: GLEntry
    @Field(key: "line_number") var lineNumber: Int
    @Parent(key: "gl_account_id") var glAccount: GLAccount
    @OptionalField(key: "description") var description: String?
    @Field(key: "debit") var debit: Decimal
    @Field(key: "credit") var credit: Decimal

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?

    init() {}

    init(
        organizationID: UUID,
        entryID: UUID,
        lineNumber: Int,
        glAccountID: UUID,
        description: String? = nil,
        debit: Decimal = 0,
        credit: Decimal = 0,
        createdByID: UUID? = nil
    ) {
        $organization.id = organizationID
        $entry.id = entryID
        self.lineNumber = lineNumber
        $glAccount.id = glAccountID
        self.description = description
        self.debit = debit
        self.credit = credit
        $createdBy.id = createdByID
    }
}
