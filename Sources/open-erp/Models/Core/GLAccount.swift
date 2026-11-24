import Fluent
import Vapor

enum AccountType: String, Codable, CaseIterable, Sendable {
    case asset
    case liability
    case equity
    case revenue
    case expense
}

/// One account in the organization's chart of accounts.
final class GLAccount: Model, @unchecked Sendable {
    static let schema = "gl_accounts"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization

    @Field(key: "code") var code: String
    @Field(key: "name") var name: String
    @Field(key: "type") var type: AccountType
    @OptionalParent(key: "parent_id") var parentAccount: GLAccount?

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(organizationID: UUID, code: String, name: String, type: AccountType, parentAccountID: UUID? = nil, createdByID: UUID? = nil) {
        self.$organization.id = organizationID
        self.code = code
        self.name = name
        self.type = type
        self.$parentAccount.id = parentAccountID
        self.$createdBy.id = createdByID
    }
}
