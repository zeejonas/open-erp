import Fluent
import FluentSQL
import SQLKit

struct CreateCompany: AsyncMigration {
    /// The ICU root collation sorts the same on every PostgreSQL build; libc locales depend on the OS.
    private static let sortableText = DatabaseSchema.DataType.sql(unsafeRaw: #"TEXT COLLATE "und-x-icu""#)

    func prepare(on database: any Database) async throws {
        try await database.schema("companies")
            .field("id", .uuid, .identifier(auto: false), .sql(.default(SQLFunction("gen_random_uuid"))))
            .field("code", Self.sortableText, .required)
            .field("name", Self.sortableText, .required)
            .field("base_currency", .string, .required)
            .field("organization_id", .uuid, .required, .references("organizations", "id"))
            .field("created_by", .uuid, .references("users", "id"))
            .field("updated_by", .uuid, .references("users", "id"))
            .field("deleted_by", .uuid, .references("users", "id"))
            .field("created_at", .datetime, .required)
            .field("updated_at", .datetime, .required)
            .field("deleted_at", .datetime)
            .unique(on: "organization_id", "code")
            .unique(on: "organization_id", "id")
            .create()
        // `(organization_id, code)` is already indexed by the unique constraint.
        for column in ["name", "updated_at"] {
            try await database.createIndex("companies_organization_id_\(column)_idx", on: "companies", columns: "organization_id", column)
        }
        let sql = try database.requireSQL()
        try await sql.raw("""
            CREATE FUNCTION protect_company_currency() RETURNS trigger
            LANGUAGE plpgsql AS $$
            BEGIN
                RAISE EXCEPTION 'Company base currency cannot change';
            END;
            $$
            """).run()
        try await sql.raw("""
            CREATE TRIGGER protect_company_currency
            BEFORE UPDATE ON companies FOR EACH ROW
            WHEN (NEW.base_currency IS DISTINCT FROM OLD.base_currency)
            EXECUTE FUNCTION protect_company_currency()
            """).run()
        try await database.createChangeTrigger(on: "companies")
    }

    func revert(on database: any Database) async throws {
        try await database.schema("companies").delete()
        try await database.requireSQL().raw("DROP FUNCTION protect_company_currency()").run()
    }
}