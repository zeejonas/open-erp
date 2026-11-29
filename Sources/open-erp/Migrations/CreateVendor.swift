import Fluent
import SQLKit

struct CreateVendor: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.requireSQL().raw("""
            CREATE TABLE vendors (
                id uuid PRIMARY KEY,
                organization_id uuid NOT NULL REFERENCES organizations,
                code text NOT NULL CHECK (btrim(code) <> ''),
                legal_name text NOT NULL CHECK (btrim(legal_name) <> ''),
                dba_name text,
                tax_id text CHECK (btrim(tax_id) <> ''),
                active boolean NOT NULL DEFAULT true,
                allow_new_purchasing_txns boolean NOT NULL DEFAULT true,
                allow_new_bills boolean NOT NULL DEFAULT true,
                allow_new_payments boolean NOT NULL DEFAULT true,
                revision integer NOT NULL CHECK (revision > 0),
                created_by uuid NOT NULL REFERENCES users,
                created_at timestamptz NOT NULL, updated_at timestamptz NOT NULL,
                UNIQUE (organization_id, id), UNIQUE (organization_id, code)
            )
            """).run()
        try await db.createIndex("vendors_organization_updated_idx", on: "vendors", columns: "organization_id", "updated_at")
        try await db.createAppendOnlyTrigger(on: "vendors", protected: ["organization_id", "id", "created_by"])
        try await db.createChangeTrigger(on: "vendors", redact: ["tax_id"])
    }

    func revert(on db: any Database) async throws {
        try await db.schema("vendors").delete()
        try await db.dropAppendOnlyTriggerFunction(on: "vendors")
    }
}
