import Fluent
import SQLKit

/// A working draft, frozen in place when it is issued or discarded.
struct CreatePurchaseOrderRevision: AsyncMigration {
    func prepare(on db: any Database) async throws {
        let sql = try db.requireSQL()
        try await sql.raw("""
            CREATE TABLE purchase_order_revisions (
                id uuid PRIMARY KEY,
                organization_id uuid NOT NULL REFERENCES organizations,
                company_id uuid NOT NULL, vendor_id uuid NOT NULL, purchase_order_id uuid NOT NULL,
                status text NOT NULL CHECK (status IN ('draft', 'issued', 'discarded')),
                edit integer NOT NULL CHECK (edit > 0),
                base_revision integer, revision integer,
                issue_date date NOT NULL, expected_by_date date CHECK (expected_by_date >= issue_date),
                close_reason text CHECK (btrim(close_reason) <> ''),
                total numeric(19,4) NOT NULL CHECK (total >= 0 AND total < 1e15),
                vendor_version_id uuid, duty_evidence jsonb, approval_request_id uuid, issued_at timestamptz,
                created_by uuid NOT NULL REFERENCES users, updated_by uuid NOT NULL REFERENCES users,
                created_at timestamptz NOT NULL, updated_at timestamptz NOT NULL,
                UNIQUE (organization_id, purchase_order_id, id), UNIQUE (organization_id, purchase_order_id, revision),
                UNIQUE (organization_id, company_id, purchase_order_id, id),
                FOREIGN KEY (organization_id, company_id, vendor_id, purchase_order_id)
                    REFERENCES purchase_orders(organization_id, company_id, vendor_id, id),
                FOREIGN KEY (organization_id, purchase_order_id, base_revision)
                    REFERENCES purchase_order_revisions(organization_id, purchase_order_id, revision),
                FOREIGN KEY (organization_id, vendor_id, vendor_version_id) REFERENCES vendor_versions(organization_id, vendor_id, id),
                FOREIGN KEY (organization_id, approval_request_id) REFERENCES approval_requests(organization_id, id),
                CHECK (close_reason IS NULL OR base_revision IS NOT NULL),
                CHECK (status = 'issued' OR num_nonnulls(revision, vendor_version_id, duty_evidence, approval_request_id, issued_at) = 0),
                CHECK (status <> 'issued' OR (
                    num_nulls(revision, vendor_version_id, duty_evidence, approval_request_id, issued_at) = 0
                    AND revision = coalesce(base_revision, 0) + 1
                ))
            )
            """).run()
        try await sql.raw("""
            CREATE UNIQUE INDEX purchase_order_revisions_working_idx ON purchase_order_revisions (purchase_order_id) WHERE status = 'draft'
            """).run()
        try await sql.raw("""
            ALTER TABLE purchase_orders ADD CONSTRAINT purchase_orders_current_revision_fk
            FOREIGN KEY (organization_id, id, revision) REFERENCES purchase_order_revisions(organization_id, purchase_order_id, revision)
            """).run()
        try await sql.raw("""
            CREATE FUNCTION protect_purchase_order_revision() RETURNS trigger
            LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
            BEGIN
                IF TG_OP = 'INSERT' THEN
                    IF NEW.status <> 'draft' THEN
                        RAISE EXCEPTION 'Revisions must be inserted as drafts';
                    END IF;
                    RETURN NEW;
                END IF;
                IF OLD.status <> 'draft' OR TG_OP = 'DELETE' THEN
                    RAISE EXCEPTION 'Purchase order revisions cannot be deleted, and only a draft can change';
                END IF;
                IF (NEW.id, NEW.organization_id, NEW.company_id, NEW.vendor_id, NEW.purchase_order_id, NEW.base_revision, NEW.created_by, NEW.created_at)
                    IS DISTINCT FROM
                   (OLD.id, OLD.organization_id, OLD.company_id, OLD.vendor_id, OLD.purchase_order_id, OLD.base_revision, OLD.created_by, OLD.created_at)
                   OR NEW.edit < OLD.edit THEN
                    RAISE EXCEPTION 'Revision identity is permanent and edits only advance';
                END IF;
                IF NEW.status = 'issued' AND NOT EXISTS (
                    SELECT FROM public.purchase_order_revision_lines WHERE revision_id = NEW.id
                ) THEN
                    RAISE EXCEPTION 'An issued revision needs a line';
                END IF;
                RETURN NEW;
            END;
            $$
            """).run()
        try await sql.raw("""
            CREATE TRIGGER protect_purchase_order_revision BEFORE INSERT OR UPDATE OR DELETE ON purchase_order_revisions
            FOR EACH ROW EXECUTE FUNCTION protect_purchase_order_revision()
            """).run()
        try await sql.raw("""
            CREATE TRIGGER reject_truncate BEFORE TRUNCATE ON purchase_order_revisions
            FOR EACH STATEMENT EXECUTE FUNCTION reject_ledger_truncate()
            """).run()
        try await db.createChangeTrigger(on: "purchase_order_revisions")
    }

    func revert(on db: any Database) async throws {
        let sql = try db.requireSQL()
        try await sql.raw("ALTER TABLE purchase_orders DROP CONSTRAINT purchase_orders_current_revision_fk").run()
        try await db.schema("purchase_order_revisions").delete()
        try await sql.raw("DROP FUNCTION protect_purchase_order_revision()").run()
    }
}
