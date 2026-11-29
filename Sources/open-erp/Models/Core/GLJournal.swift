import Fluent
import Vapor

/// A named book of entries, such as general or payables.
/// Accounts Payable Accrual (APA), Accounts Payable (AP), General Ledger (GL), etc.
final class GLJournal: Model, @unchecked Sendable {
    static let schema = "gl_journals"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization

    @Field(key: "code") var code: String
    @Field(key: "name") var name: String

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(organizationID: UUID, code: String, name: String, createdByID: UUID? = nil) {
        self.$organization.id = organizationID
        self.code = code
        self.name = name
        self.$createdBy.id = createdByID
    }
}
