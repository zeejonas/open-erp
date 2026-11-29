import Fluent
import SQLKit

/// One line's terms in one revision, written only while that revision is a draft.
struct CreatePurchaseOrderRevisionLine: AsyncMigration {
    func prepare(on db: any Database) async throws {
        let sql = try db.requireSQL()
        try await sql.raw("""
            CREATE TABLE purchase_order_revision_lines (
                id uuid PRIMARY KEY,
                organization_id uuid NOT NULL REFERENCES organizations,
                purchase_order_id uuid NOT NULL, revision_id uuid NOT NULL, line_id uuid NOT NULL,
                line_number integer NOT NULL CHECK (line_number > 0),
                description text NOT NULL CHECK (btrim(description) <> ''),
                item_type text NOT NULL CHECK (item_type IN ('goods', 'services')),
                gl_account_id uuid NOT NULL,
                match_basis text NOT NULL CHECK (match_basis IN ('quantity', 'amount')),
                match_policy text NOT NULL CHECK (match_policy IN ('two_way', 'three_way')),
                unit text, quantity numeric(19,4), unit_price numeric(19,4), fee numeric(19,4),
                tax numeric(19,4) NOT NULL CHECK (tax >= 0), freight numeric(19,4) NOT NULL CHECK (freight >= 0),
                total numeric(19,4) NOT NULL,
                manufacturer text, part_number text, vendor_sku text,
                created_at timestamptz NOT NULL,
                UNIQUE (organization_id, purchase_order_id, revision_id, line_id), UNIQUE (revision_id, line_number),
                FOREIGN KEY (organization_id, purchase_order_id, revision_id)
                    REFERENCES purchase_order_revisions(organization_id, purchase_order_id, id),
                FOREIGN KEY (organization_id, purchase_order_id, line_id)
                    REFERENCES purchase_order_lines(organization_id, purchase_order_id, id),
                FOREIGN KEY (organization_id, gl_account_id) REFERENCES gl_accounts(organization_id, id),
                CHECK (item_type = 'services' OR match_basis = 'quantity'),
                CHECK (match_basis = 'amount' OR (num_nulls(unit, quantity, unit_price) = 0 AND fee IS NULL AND btrim(unit) <> '' AND quantity > 0 AND unit_price > 0)),
                CHECK (match_basis = 'quantity' OR (num_nonnulls(unit, quantity, unit_price) = 0 AND fee IS NOT NULL AND fee > 0))
            )
            """).run()
        // Like gl_entry_lines, a no-op parent update makes a concurrent issue see the line write.
        try await sql.raw("""
            CREATE FUNCTION protect_purchase_order_revision_lines() RETURNS trigger
            LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
            DECLARE
                parent uuid := coalesce(NEW.revision_id, OLD.revision_id);
            BEGIN
                IF TG_OP = 'UPDATE' THEN
                    RAISE EXCEPTION 'Revision lines are replaced, not updated';
                END IF;
                UPDATE public.purchase_order_revisions SET edit = edit WHERE id = parent AND status = 'draft';
                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Revision lines may only be written on a draft';
                END IF;
                RETURN coalesce(NEW, OLD);
            END;
            $$
            """).run()
        try await sql.raw("""
            CREATE TRIGGER protect_purchase_order_revision_lines BEFORE INSERT OR UPDATE OR DELETE ON purchase_order_revision_lines
            FOR EACH ROW EXECUTE FUNCTION protect_purchase_order_revision_lines()
            """).run()
        try await sql.raw("""
            CREATE TRIGGER reject_truncate BEFORE TRUNCATE ON purchase_order_revision_lines
            FOR EACH STATEMENT EXECUTE FUNCTION reject_ledger_truncate()
            """).run()
        try await db.createChangeTrigger(on: "purchase_order_revision_lines")
    }

    func revert(on db: any Database) async throws {
        try await db.schema("purchase_order_revision_lines").delete()
        try await db.requireSQL().raw("DROP FUNCTION protect_purchase_order_revision_lines()").run()
    }
}
