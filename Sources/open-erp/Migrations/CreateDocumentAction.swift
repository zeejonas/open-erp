import Fluent
import SQLKit

/// Who did what to one purchase order draft or revision. A machine write carries no duty.
struct CreateDocumentAction: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.requireSQL().raw("""
            CREATE TABLE document_actions (
                id uuid PRIMARY KEY,
                organization_id uuid NOT NULL REFERENCES organizations, company_id uuid NOT NULL,
                document_id uuid NOT NULL, revision_id uuid NOT NULL, edit integer NOT NULL CHECK (edit > 0),
                kind text NOT NULL CHECK (kind IN ('write', 'machine_write', 'adopt', 'approve')),
                duty text GENERATED ALWAYS AS (
                    CASE WHEN kind IN ('write', 'adopt') THEN 'po.write' WHEN kind = 'approve' THEN 'po.approve' END
                ) STORED,
                actor_id uuid NOT NULL REFERENCES users,
                approval_request_id uuid, approval_decision_id uuid UNIQUE REFERENCES approval_decisions, duty_rule_version integer,
                created_at timestamptz NOT NULL,
                FOREIGN KEY (organization_id, company_id, document_id, revision_id)
                    REFERENCES purchase_order_revisions(organization_id, company_id, purchase_order_id, id),
                FOREIGN KEY (organization_id, approval_request_id) REFERENCES approval_requests(organization_id, id),
                CHECK (num_nonnulls(approval_request_id, approval_decision_id, duty_rule_version)
                    = CASE WHEN kind = 'approve' THEN 3 ELSE 0 END)
            )
            """).run()
        try await db.createIndex("document_actions_revision_idx", on: "document_actions", columns: "organization_id", "document_id", "revision_id")
        try await db.createAppendOnlyTrigger(on: "document_actions")
        try await db.createChangeTrigger(on: "document_actions")
    }

    func revert(on db: any Database) async throws {
        try await db.schema("document_actions").delete()
        try await db.dropAppendOnlyTriggerFunction(on: "document_actions")
    }
}
