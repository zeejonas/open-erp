import Fluent
import SQLKit

/// The stable identity of an order line. Its terms live in one snapshot per revision.
struct CreatePurchaseOrderLine: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.requireSQL().raw("""
            CREATE TABLE purchase_order_lines (
                id uuid PRIMARY KEY, organization_id uuid NOT NULL REFERENCES organizations,
                purchase_order_id uuid NOT NULL, created_at timestamptz NOT NULL,
                UNIQUE (organization_id, purchase_order_id, id),
                FOREIGN KEY (organization_id, purchase_order_id) REFERENCES purchase_orders(organization_id, id)
            )
            """).run()
        try await db.createAppendOnlyTrigger(on: "purchase_order_lines")
        try await db.createChangeTrigger(on: "purchase_order_lines")
    }

    func revert(on db: any Database) async throws {
        try await db.schema("purchase_order_lines").delete()
        try await db.dropAppendOnlyTriggerFunction(on: "purchase_order_lines")
    }
}
