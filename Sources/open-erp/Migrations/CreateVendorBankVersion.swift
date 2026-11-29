import Fluent
import SQLKit

struct CreateVendorBankVersion: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.requireSQL().raw("""
            CREATE TABLE vendor_bank_versions (
                id uuid PRIMARY KEY, organization_id uuid NOT NULL REFERENCES organizations,
                vendor_id uuid NOT NULL, account_id uuid NOT NULL,
                label text NOT NULL, method text NOT NULL CHECK (method IN ('ach', 'wire')),
                account_number text NOT NULL, routing_code text NOT NULL, active boolean NOT NULL,
                created_by uuid NOT NULL REFERENCES users,
                approval_request_id uuid DEFAULT (nullif(current_setting('audit.context', true), '')::jsonb ->> 'approval_request_id')::uuid,
                created_at timestamptz NOT NULL, UNIQUE (organization_id, vendor_id, account_id, id),
                FOREIGN KEY (organization_id, vendor_id) REFERENCES vendors(organization_id, id),
                FOREIGN KEY (organization_id, approval_request_id) REFERENCES approval_requests(organization_id, id)
            )
            """).run()
        try await db.createAppendOnlyTrigger(on: "vendor_bank_versions")
        try await db.createChangeTrigger(on: "vendor_bank_versions", redact: ["account_number", "routing_code"])
    }

    func revert(on db: any Database) async throws {
        try await db.schema("vendor_bank_versions").delete()
        try await db.dropAppendOnlyTriggerFunction(on: "vendor_bank_versions")
    }
}
