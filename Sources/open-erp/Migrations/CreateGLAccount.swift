import Fluent
import FluentSQL
import SQLKit

struct CreateGLAccount: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.schema(GLAccount.schema)
            .field("id", .uuid, .identifier(auto: false), .sql(.default(SQLFunction("gen_random_uuid"))))
            .field("organization_id", .uuid, .required, .references("organizations", "id"))
            .field("code", .string, .required)
            .field("name", .string, .required)
            .field("type", .string, .required)
            .field("parent_id", .uuid)
            .field("is_control", .bool, .required)
            .field("active", .bool, .required)
            .field("created_by", .uuid, .references("users", "id"))
            .field("updated_by", .uuid, .references("users", "id"))
            .field("created_at", .datetime, .required)
            .field("updated_at", .datetime, .required)
            .unique(on: "organization_id", "id")
            .unique(on: "organization_id", "code")
            .tenantForeignKey("parent_id", references: GLAccount.schema)
            .constraint(.sql(unsafeRaw: "CHECK (type IN ('asset', 'liability', 'equity', 'revenue', 'expense'))"))
            .create()
        try await db.createIndex("gl_accounts_organization_updated_idx", on: GLAccount.schema, columns: "organization_id", "updated_at")
        try await db.createAppendOnlyTrigger(on: GLAccount.schema, protected: ["id", "organization_id", "type", "is_control", "parent_id"])
        try await db.createChangeTrigger(on: GLAccount.schema)
    }

    func revert(on db: any Database) async throws {
        try await db.schema(GLAccount.schema).delete()
        try await db.dropAppendOnlyTriggerFunction(on: GLAccount.schema)
    }
}
