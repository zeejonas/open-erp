import Fluent
import SQLKit

struct CreateVendorBankAccount: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.requireSQL().raw("""
            CREATE TABLE vendor_bank_accounts (
                id uuid PRIMARY KEY, organization_id uuid NOT NULL REFERENCES organizations,
                vendor_id uuid NOT NULL, version_id uuid NOT NULL,
                updated_at timestamptz NOT NULL,
                FOREIGN KEY (organization_id, vendor_id) REFERENCES vendors(organization_id, id),
                FOREIGN KEY (organization_id, vendor_id, id, version_id)
                    REFERENCES vendor_bank_versions(organization_id, vendor_id, account_id, id)
            )
            """).run()
        try await db.createAppendOnlyTrigger(on: "vendor_bank_accounts", protected: ["organization_id", "vendor_id", "id"])
        try await db.createChangeTrigger(on: "vendor_bank_accounts")
    }

    func revert(on db: any Database) async throws {
        try await db.schema("vendor_bank_accounts").delete()
        try await db.dropAppendOnlyTriggerFunction(on: "vendor_bank_accounts")
    }
}
