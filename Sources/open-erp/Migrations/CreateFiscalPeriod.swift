import Fluent
import FluentSQL
import SQLKit

struct CreateFiscalPeriod: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.schema(FiscalPeriod.schema)
            .field("id", .uuid, .identifier(auto: false), .sql(.default(SQLFunction("gen_random_uuid"))))
            .field("organization_id", .uuid, .required, .references("organizations", "id"))
            .field("company_id", .uuid, .required)
            .field("name", .string, .required)
            .field("start_date", .date, .required)
            .field("end_date", .date, .required)
            .field("status", .string, .required)
            .field("created_by", .uuid, .references("users", "id"))
            .field("updated_by", .uuid, .references("users", "id"))
            .field("created_at", .datetime, .required)
            .field("updated_at", .datetime, .required)
            .tenantForeignKey("company_id", references: Company.schema)
            .unique(on: "company_id", "name")
            .constraint(.sql(unsafeRaw: "CHECK (status IN ('open', 'closed'))"))
            .constraint(.sql(unsafeRaw: "CHECK (end_date >= start_date)"))
            .create()
        try await db.createIndex("fiscal_periods_company_end_idx", on: FiscalPeriod.schema, columns: "company_id", "end_date")
        try await db.createIndex("fiscal_periods_company_updated_idx", on: FiscalPeriod.schema, columns: "company_id", "updated_at")
        try await db.createAppendOnlyTrigger(on: FiscalPeriod.schema, protected: ["id", "organization_id", "company_id", "start_date", "end_date"])
        try await db.createChangeTrigger(on: FiscalPeriod.schema)
    }

    func revert(on db: any Database) async throws {
        try await db.schema(FiscalPeriod.schema).delete()
        try await db.dropAppendOnlyTriggerFunction(on: FiscalPeriod.schema)
    }
}
