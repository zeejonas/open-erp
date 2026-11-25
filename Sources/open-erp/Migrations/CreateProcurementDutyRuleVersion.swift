import Fluent
import SQLKit

/// A company's highest version is its effective rule set. No version means no rules.
struct CreateProcurementDutyRuleVersion: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.requireSQL().raw("""
            CREATE TABLE procurement_duty_rule_versions (
                id uuid PRIMARY KEY, organization_id uuid NOT NULL REFERENCES organizations, company_id uuid NOT NULL,
                version integer NOT NULL CHECK (version > 0),
                rule_set jsonb NOT NULL CHECK ((rule_set ->> 'version')::integer = version),
                created_by uuid NOT NULL REFERENCES users,
                approval_request_id uuid NOT NULL DEFAULT (nullif(current_setting('audit.context', true), '')::jsonb ->> 'approval_request_id')::uuid,
                created_at timestamptz NOT NULL, UNIQUE (company_id, version),
                FOREIGN KEY (organization_id, company_id) REFERENCES companies(organization_id, id),
                FOREIGN KEY (organization_id, approval_request_id) REFERENCES approval_requests(organization_id, id)
            )
            """).run()
        try await db.createAppendOnlyTrigger(on: "procurement_duty_rule_versions")
        try await db.createChangeTrigger(on: "procurement_duty_rule_versions")
    }

    func revert(on db: any Database) async throws {
        try await db.schema("procurement_duty_rule_versions").delete()
        try await db.dropAppendOnlyTriggerFunction(on: "procurement_duty_rule_versions")
    }
}
