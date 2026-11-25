## Context

The current Vendor model has no create migration or routes. Its initializer leaves three purchasing controls and a currencyless credit limit unset. The approval system persists the proposed change as JSON and audits that row.

## Goals / Non-Goals

Give procurement a stable organization-wide vendor, independently authorized remit-to destinations and reproducible writer evidence. Payment release, parent vendors, credit exposure, application-level encryption and external bank verification are deferred.

## Decisions

### Vendor identity and history

Keep one identity per organization, with a unique code retained through deactivation. Store the three allow flags with explicit model and database defaults. A vendor can be inactive or hold an individual type of transaction. Use tenant-composite foreign keys throughout. `tax_id` is an ordinary nullable vendor field that follows the same patch, approval and version rules as the others. Each applied change advances a vendor version. Historical lookups use the pinned version and survive deactivation. [Fluent models](https://docs.vapor.codes/fluent/model/) · [Fluent schema and constraints](https://docs.vapor.codes/fluent/schema/)

Record the authenticated requester on each applied write, with its approval request ID when present. Vendor writes require a person so every effective value has attributable authorship before a PO exists. For each vendor version, retain the creator and the distinct authors of the current values, including each field of every bank destination. Tracking bank fields separately stops a label edit from replacing the person who wrote the account number. Carry authorship forward for untouched or identical values. Store IDs and field names in this evidence. Historical versions retain their original contributors. A later PO can reference one version without scanning every past change or treating a bank approver as its writer. [Fluent relations](https://docs.vapor.codes/fluent/relations/)

### Show approvers the change and redact the copies

The approval request holds the full before and after values. The second person exists to catch a wrong or fraudulent destination, so they must see the account number and routing code being authorized. A masked suffix hides a changed account with the same last four digits. Vendor and bank reads return the stored values to holders of `vendor:read` and `vendor_bank_account:read`. [Approval request migration](../../../../Sources/open-erp/Migrations/CreateApprovalRequest.swift)

Audit capture omits `vendors.tax_id`, `vendor_versions.fields`, the bank version account number and routing code, and `approval_requests.change`, but still names each changed column. Each omitted value survives in its own protected row: vendor, bank and approval request evidence cannot be edited or deleted, and each vendor change appends a version. Approval events already exclude `change`. Test audit snapshots, business events and captured logs. [Audit capture](../../../../Sources/open-erp/Migrations/CreateAuditEvent.swift)

Rely on database storage encryption, which production already requires, for data at rest. [RDS encryption](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/Overview.Encryption.html) Application-level encryption adds key configuration, rotation and loss risks, while every reader and approver would still need the decrypted value. Decide on it before the first production release or payment work, checking the [Nacha data security rule](https://www.nacha.org/rules/supplementing-data-security-requirements) for account numbers used in ACH. If needed, use one key ring shared by all encrypted data, with key IDs and purpose binding, instead of a ring per feature.

### Activate a bank version for the organization

Each vendor can have several independently versioned ACH or wire destinations. Submit each change as a controlled change. The existing second-person track requires another person with the bank mutation permission in that organization, even on the first account. Ordinary policy tracks may add sign-offs. Application inserts an immutable bank version, moves the destination's current version pointer, attributes the change to the proposer, and advances the vendor version. Retirement follows the same path. Later payment preparation can pin the specific destination and version independently of the vendor version used at PO issue. [Controlled changes](../../../../Sources/open-erp/Approval/ControlledChanges.swift) · [Fluent transactions](https://docs.vapor.codes/fluent/transaction/)

Take the organization lock that other shared changes use, inside the established approval transaction. Recheck requester grants, tenant and the current destination at application. Two proposals against the same base can coexist. At most one can activate. The previous destination remains effective until its successor applies. A bank change is stale when the destination no longer matches the values shown as before, and a vendor change when a field it edits has moved, so an unrelated vendor name change cannot invalidate a bank review. [PostgreSQL row locking](https://www.postgresql.org/docs/18/explicit-locking.html)

### Alternatives considered

- Per-company bank activation duplicates review and contradicts the organization's authorization decision.
- Encrypting candidates in a staging table hides the change from its approver and needs its own keys, versions and endpoints.
- A separate tax endpoint with a presence flag duplicates the vendor patch, approval and staleness rules.
- Soft-deleting a vendor makes normal historical relation loading depend on special query options.

## Risks / Trade-offs

- Reading a vendor exposes its tax ID, and reading bank accounts or any approval request exposes account numbers. Grant `vendor:read`, `vendor_bank_account:read` and `approval_request:read` accordingly.
- Seeing the destination does not prove who owns it. Establishing that the destination belongs to the supplier is a separate business process.
- A change to one bank relationship must never retire another. Bind every proposal and pointer to a specific destination.

## Migration Plan

Use one pre-release create migration per table, with composite constraints, evidence protection and audit triggers in the owning migration. Apply to a freshly bootstrapped development database and check a full revert. A rollback of the pre-release schema uses a development rebuild. [Fluent migrations](https://docs.vapor.codes/fluent/migration/)
