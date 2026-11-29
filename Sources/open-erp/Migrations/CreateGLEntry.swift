import Fluent
import FluentSQL
import SQLKit

struct CreateGLEntry: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.schema(GLEntry.schema)
            .field("id", .uuid, .identifier(auto: false), .sql(.default(SQLFunction("gen_random_uuid"))))
            .field("organization_id", .uuid, .required, .references("organizations", "id"))
            .field("company_id", .uuid, .required)
            .field("number", .int64)
            .field("source", .string, .required)
            .field("posting_date", .date, .required)
            .field("currency", .string, .required)
            .field("description", .string)
            .field("status", .string, .required)
            .field("revision", .int, .required)
            .field("posted_at", .datetime)
            .field("reverses_id", .uuid)
            .field("created_by", .uuid, .references("users", "id"))
            .field("updated_by", .uuid, .references("users", "id"))
            .field("deleted_by", .uuid, .references("users", "id"))
            .field("created_at", .datetime, .required)
            .field("updated_at", .datetime, .required)
            .field("deleted_at", .datetime)
            .tenantForeignKey("company_id", references: Company.schema)
            .unique(on: "organization_id", "id")
            .unique(on: "company_id", "id")
            .unique(on: "company_id", "number")
            .foreignKey(["company_id", "reverses_id"], references: GLEntry.schema, ["company_id", "id"], name: "reverses_company_fk")
            .constraint(.sql(unsafeRaw: "CHECK (revision >= 1 AND source = 'manual')"))
            .constraint(.sql(unsafeRaw: """
                CHECK (
                    (status = 'draft' AND number IS NULL AND posted_at IS NULL)
                    OR (status = 'posted' AND number IS NOT NULL AND number > 0 AND posted_at IS NOT NULL AND deleted_at IS NULL)
                )
                """))
            .create()
        try await db.createActiveUniqueIndex("gl_entries_active_reverses_idx", on: GLEntry.schema, columns: "reverses_id")
        try await db.createIndex("gl_entries_company_updated_idx", on: GLEntry.schema, columns: "company_id", "updated_at")
        let sql = try db.requireSQL()
        try await sql.raw(Self.periodCheck).run()
        try await sql.raw(Self.postingCheck).run()
        try await sql.raw(Self.entryGuard).run()
        try await sql.raw("""
            CREATE TRIGGER protect_gl_entry BEFORE INSERT OR UPDATE OR DELETE ON gl_entries
            FOR EACH ROW EXECUTE FUNCTION protect_gl_entry()
            """).run()
        try await sql.raw("""
            CREATE FUNCTION reject_ledger_truncate() RETURNS trigger
            LANGUAGE plpgsql AS $$
            BEGIN
                RAISE EXCEPTION '% cannot be truncated', TG_TABLE_NAME;
            END;
            $$
            """).run()
        try await sql.raw("""
            CREATE TRIGGER reject_truncate BEFORE TRUNCATE ON gl_entries
            FOR EACH STATEMENT EXECUTE FUNCTION reject_ledger_truncate()
            """).run()
        try await db.createChangeTrigger(on: GLEntry.schema)
    }

    func revert(on db: any Database) async throws {
        let sql = try db.requireSQL()
        try await sql.raw("DROP TRIGGER protect_gl_entry ON gl_entries").run()
        try await sql.raw("DROP FUNCTION protect_gl_entry()").run()
        try await sql.raw("DROP FUNCTION gl_posting_problem(gl_entries)").run()
        try await sql.raw("DROP FUNCTION gl_period_problem(uuid, date)").run()
        try await db.schema(GLEntry.schema).delete()
        try await sql.raw("DROP FUNCTION reject_ledger_truncate()").run()
    }

    /// Locks every covering period before evaluating its status.
    private static let periodCheck: SQLQueryString = """
        CREATE FUNCTION gl_period_problem(target_company uuid, posting_day date) RETURNS text
        LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
        DECLARE
            period_open boolean;
        BEGIN
            SELECT bool_and(status = 'open') INTO period_open
            FROM (
                SELECT status FROM public.fiscal_periods
                WHERE company_id = target_company AND posting_day BETWEEN start_date AND end_date
                FOR SHARE
            ) AS covering;
            RETURN CASE
                WHEN period_open IS NULL THEN 'No fiscal period covers the posting date'
                WHEN NOT period_open THEN 'Posting date is in a closed fiscal period'
            END;
        END;
        $$
        """

    /// Used both by the trigger and by approval submission/application for the conflict reason.
    private static let postingCheck: SQLQueryString = """
        CREATE FUNCTION gl_posting_problem(entry_row public.gl_entries) RETURNS text
        LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
        DECLARE
            base text;
            problem text;
            line_count bigint;
            balanced boolean;
            account record;
            original_date date;
        BEGIN
            IF entry_row.deleted_at IS NOT NULL THEN
                RETURN 'A deleted entry cannot be posted';
            END IF;
            SELECT base_currency INTO base FROM public.companies
            WHERE id = entry_row.company_id AND organization_id = entry_row.organization_id AND deleted_at IS NULL
            FOR NO KEY UPDATE;
            IF NOT FOUND THEN
                RETURN 'A deleted or missing company cannot post entries';
            END IF;
            IF entry_row.currency IS DISTINCT FROM base THEN
                RETURN 'Entry currency must match the company base currency';
            END IF;
            problem := public.gl_period_problem(entry_row.company_id, entry_row.posting_date);
            IF problem IS NOT NULL THEN
                RETURN problem;
            END IF;

            SELECT count(*), sum(debit) = sum(credit) INTO line_count, balanced
            FROM public.gl_entry_lines WHERE entry_id = entry_row.id;
            IF line_count = 0 THEN
                RETURN 'Entry has no lines';
            END IF;
            IF NOT balanced THEN
                RETURN 'Entry debits and credits do not balance';
            END IF;

            IF entry_row.reverses_id IS NULL THEN
                FOR account IN
                    SELECT active, is_control FROM public.gl_accounts
                    WHERE id IN (SELECT gl_account_id FROM public.gl_entry_lines WHERE entry_id = entry_row.id)
                    ORDER BY id FOR SHARE
                LOOP
                    IF NOT account.active THEN
                        RETURN 'Entry uses an inactive account';
                    END IF;
                    IF entry_row.source = 'manual' AND account.is_control THEN
                        RETURN 'Manual entries cannot use a control account';
                    END IF;
                END LOOP;
            ELSE
                SELECT posting_date INTO original_date FROM public.gl_entries
                WHERE id = entry_row.reverses_id AND company_id = entry_row.company_id
                    AND organization_id = entry_row.organization_id AND status = 'posted' AND reverses_id IS NULL;
                IF NOT FOUND THEN
                    RETURN 'A reversal requires a posted original entry in the same company';
                END IF;
                IF entry_row.posting_date < original_date THEN
                    RETURN 'Reversal date cannot precede the original posting date';
                END IF;
                IF EXISTS (
                    SELECT 1
                    FROM (SELECT * FROM public.gl_entry_lines WHERE entry_id = entry_row.id) AS reversal
                    FULL JOIN (SELECT * FROM public.gl_entry_lines WHERE entry_id = entry_row.reverses_id) AS original
                        USING (line_number)
                    WHERE reversal.id IS NULL OR original.id IS NULL
                        OR (reversal.gl_account_id, reversal.description, reversal.debit, reversal.credit)
                            IS DISTINCT FROM (original.gl_account_id, original.description, original.credit, original.debit)
                ) THEN
                    RETURN 'Reversal lines must mirror the original entry';
                END IF;
            END IF;
            RETURN NULL;
        END;
        $$
        """

    private static let entryGuard: SQLQueryString = """
        CREATE FUNCTION protect_gl_entry() RETURNS trigger
        LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
        DECLARE
            problem text;
        BEGIN
            IF TG_OP = 'INSERT' THEN
                IF NEW.status <> 'draft' THEN
                    RAISE EXCEPTION 'Entries must be inserted as drafts';
                END IF;
                RETURN NEW;
            END IF;
            IF OLD.status = 'posted' THEN
                RAISE EXCEPTION 'Posted entries are immutable';
            END IF;
            IF TG_OP = 'DELETE' THEN
                RETURN OLD;
            END IF;
            IF NEW.status = 'posted' THEN
                problem := public.gl_posting_problem(NEW);
                IF problem IS NOT NULL THEN
                    RAISE EXCEPTION '%', problem;
                END IF;
                SELECT coalesce(max(number), 0) + 1 INTO NEW.number
                FROM public.gl_entries WHERE company_id = NEW.company_id;
                NEW.posted_at := clock_timestamp();
            END IF;
            RETURN NEW;
        END;
        $$
        """
}
