import Fluent
import FluentSQL
import SQLKit

struct CreateGLEntryLine: AsyncMigration {
    func prepare(on db: any Database) async throws {
        let amount = DatabaseSchema.DataType.sql(unsafeRaw: "numeric(19,4)")
        try await db.schema(GLEntryLine.schema)
            .field("id", .uuid, .identifier(auto: false), .sql(.default(SQLFunction("gen_random_uuid"))))
            .field("organization_id", .uuid, .required, .references("organizations", "id"))
            .field("entry_id", .uuid, .required)
            .field("line_number", .int, .required)
            .field("gl_account_id", .uuid, .required)
            .field("description", .string)
            .field("debit", amount, .required)
            .field("credit", amount, .required)
            .field("created_by", .uuid, .references("users", "id"))
            .field("updated_by", .uuid, .references("users", "id"))
            .field("created_at", .datetime, .required)
            .field("updated_at", .datetime, .required)
            .tenantForeignKey("entry_id", references: GLEntry.schema)
            .tenantForeignKey("gl_account_id", references: GLAccount.schema)
            .unique(on: "entry_id", "line_number")
            .constraint(.sql(unsafeRaw: """
                CHECK (line_number > 0 AND debit <> 'NaN'::numeric AND credit <> 'NaN'::numeric
                    AND ((debit > 0 AND credit = 0) OR (credit > 0 AND debit = 0)))
                """))
            .create()
        let sql = try db.requireSQL()
        try await sql.raw(Self.lineGuard).run()
        try await sql.raw("""
            CREATE TRIGGER protect_gl_entry_lines BEFORE INSERT OR UPDATE OR DELETE ON gl_entry_lines
            FOR EACH ROW EXECUTE FUNCTION protect_gl_entry_lines()
            """).run()
        try await sql.raw("""
            CREATE TRIGGER reject_truncate BEFORE TRUNCATE ON gl_entry_lines
            FOR EACH STATEMENT EXECUTE FUNCTION reject_ledger_truncate()
            """).run()
        try await db.createChangeTrigger(on: GLEntryLine.schema)
    }

    func revert(on db: any Database) async throws {
        try await db.schema(GLEntryLine.schema).delete()
        try await db.requireSQL().raw("DROP FUNCTION protect_gl_entry_lines()").run()
    }

    /// A no-op parent update, not just a lock, changes the tuple version,
    /// so a posting with an older PostgreSQL snapshot must retry.
    private static let lineGuard: SQLQueryString = """
        CREATE FUNCTION protect_gl_entry_lines() RETURNS trigger
        LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
        DECLARE
            parent uuid := coalesce(NEW.entry_id, OLD.entry_id);
        BEGIN
            IF TG_OP = 'UPDATE' AND NEW.entry_id <> OLD.entry_id THEN
                RAISE EXCEPTION 'Entry lines cannot move between entries';
            END IF;
            UPDATE public.gl_entries SET revision = revision
            WHERE id = parent AND status = 'draft' AND deleted_at IS NULL;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Entry lines may only be written on active drafts';
            END IF;
            RETURN coalesce(NEW, OLD);
        END;
        $$
        """
}
