import Fluent
import SQLKit

struct CreateVendorVersion: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.requireSQL().raw("""
            CREATE TABLE vendor_versions (
                id uuid PRIMARY KEY, organization_id uuid NOT NULL REFERENCES organizations, vendor_id uuid NOT NULL,
                revision integer NOT NULL CHECK (revision > 0), fields jsonb NOT NULL, field_writers jsonb NOT NULL,
                created_by uuid NOT NULL REFERENCES users,
                approval_request_id uuid DEFAULT (nullif(current_setting('audit.context', true), '')::jsonb ->> 'approval_request_id')::uuid,
                created_at timestamptz NOT NULL, UNIQUE (organization_id, vendor_id, revision),
                UNIQUE (organization_id, vendor_id, id),
                FOREIGN KEY (organization_id, vendor_id) REFERENCES vendors(organization_id, id),
                FOREIGN KEY (organization_id, approval_request_id) REFERENCES approval_requests(organization_id, id)
            )
            """).run()
        try await db.createAppendOnlyTrigger(on: "vendor_versions")
        try await db.createChangeTrigger(on: "vendor_versions", redact: ["fields"])
    }

    func revert(on db: any Database) async throws {
        try await db.schema("vendor_versions").delete()
        try await db.dropAppendOnlyTriggerFunction(on: "vendor_versions")
    }
}
