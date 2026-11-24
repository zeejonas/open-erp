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
    @Field(key: "is_control") var isControl: Bool
    @Field(key: "active") var active: Bool

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?

    init() {}

    init(organizationID: UUID, draft: GLAccountDraft, createdByID: UUID? = nil) {
        $organization.id = organizationID
        code = draft.code
        name = draft.name
        type = draft.type
        $parentAccount.id = draft.parentId
        isControl = draft.isControl
        active = true
        $createdBy.id = createdByID
    }

    static func query(on db: any Database, organizationID: UUID) -> QueryBuilder<GLAccount> {
        query(on: db).filter(\.$organization.$id == organizationID)
    }
}

struct GLAccountDraft: Content, Equatable {
    var code: String
    var name: String
    var type: AccountType
    var parentId: UUID?
    var isControl: Bool
}
