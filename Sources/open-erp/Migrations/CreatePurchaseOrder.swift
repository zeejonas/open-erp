import Fluent
import SQLKit

struct CreatePurchaseOrder: AsyncMigration {
    func prepare(on db: any Database) async throws {
        let sql = try db.requireSQL()
        try await sql.raw("""
            CREATE TABLE purchase_orders (
                id uuid PRIMARY KEY,
                organization_id uuid NOT NULL REFERENCES organizations,
                company_id uuid NOT NULL, vendor_id uuid NOT NULL,
                number bigint CHECK (number > 0),
                status text NOT NULL CHECK (status IN ('draft', 'open', 'closed', 'discarded')),
                currency text NOT NULL,
                import_source text CHECK (btrim(import_source) <> ''),
                revision integer CHECK (revision > 0),
                created_by uuid NOT NULL REFERENCES users, updated_by uuid NOT NULL REFERENCES users,
                created_at timestamptz NOT NULL, updated_at timestamptz NOT NULL,
                UNIQUE (organization_id, id), UNIQUE (organization_id, company_id, vendor_id, id), UNIQUE (company_id, number),
                FOREIGN KEY (organization_id, company_id) REFERENCES companies(organization_id, id),
                FOREIGN KEY (organization_id, vendor_id) REFERENCES vendors(organization_id, id),
                CHECK ((status IN ('open', 'closed')) = (number IS NOT NULL) AND (number IS NULL) = (revision IS NULL))
            )
            """).run()
        try await db.createIndex("purchase_orders_company_updated_idx", on: "purchase_orders", columns: "company_id", "updated_at")
        try await db.createIndex("purchase_orders_vendor_idx", on: "purchase_orders", columns: "vendor_id", "company_id")
        try await sql.raw("""
            CREATE FUNCTION protect_purchase_order() RETURNS trigger
            LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
            BEGIN
                IF TG_OP = 'DELETE' THEN
                    RAISE EXCEPTION 'Purchase orders cannot be deleted';
                END IF;
                IF (NEW.id, NEW.organization_id, NEW.company_id, NEW.vendor_id, NEW.currency, NEW.import_source, NEW.created_by, NEW.created_at)
                    IS DISTINCT FROM
                   (OLD.id, OLD.organization_id, OLD.company_id, OLD.vendor_id, OLD.currency, OLD.import_source, OLD.created_by, OLD.created_at)
                   OR (OLD.number IS NOT NULL AND NEW.number IS DISTINCT FROM OLD.number) THEN
                    RAISE EXCEPTION 'Purchase order identity is permanent';
                END IF;
                IF NEW.revision IS DISTINCT FROM OLD.revision AND NEW.revision IS DISTINCT FROM coalesce(OLD.revision, 0) + 1 THEN
                    RAISE EXCEPTION 'Purchase order revisions advance by one';
                END IF;
                IF OLD.status IN ('closed', 'discarded') THEN
                    RAISE EXCEPTION 'A % purchase order cannot change', OLD.status;
                END IF;
                RETURN NEW;
            END;
            $$
            """).run()
        try await sql.raw("""
            CREATE TRIGGER protect_purchase_order BEFORE UPDATE OR DELETE ON purchase_orders
            FOR EACH ROW EXECUTE FUNCTION protect_purchase_order()
            """).run()
        try await sql.raw("""
            CREATE TRIGGER reject_truncate BEFORE TRUNCATE ON purchase_orders
            FOR EACH STATEMENT EXECUTE FUNCTION reject_ledger_truncate()
            """).run()
        try await db.createChangeTrigger(on: "purchase_orders")
    }

    func revert(on db: any Database) async throws {
        try await db.schema("purchase_orders").delete()
        try await db.requireSQL().raw("DROP FUNCTION protect_purchase_order()").run()
    }
}
