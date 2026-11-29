## Why

Purchasing needs a vendor identity that survives deactivation. Accounts payable needs evidence of who authorized a bank destination before any company can use it.

## What Changes

- Add organization-scoped vendors, tax identifiers, and purchasing, billing and payment holds.
- Support multiple bank destinations per vendor. A second authorized person activates the first version, a replacement, or a retirement. One approval authorizes the destination for **every company in that organization**.
- Show the approver the full proposed bank and tax values, and keep those values out of audit copies, events and logs. Record each applied vendor change and the people responsible for the effective vendor data, so purchasing can pin that evidence.

## Capabilities

### New Capabilities

- `vendor-master-data` covers vendor identity, eligibility, tax identifiers, bank versions and vendor writer evidence.

### Modified Capabilities

- `organization-rbac` adds vendor and bank permissions and their routes.
- `approval-workflows` defines vendor approval fields.
- `transaction-controls` adds controlled bank mutations.
- `audit-trail` excludes vendor bank and tax values, and proposed changes, from audit values.

## Non-goals

Company-specific bank activation, bank verification services, payment preparation or release, parent vendors, vendor credit limits, currency conversion and application-level encryption of vendor data are outside this change.

## Impact

This is the first part of Change 3. It supplies the vendor identifiers and evidence required by the [purchase-order proposal](../2026-11-25-add-purchase-order-issue/proposal.md). It affects procurement models, migrations, permissions, approvals, audit capture and the generated API contract.

**SOX/SOC controls.** Organization grants govern access. Bank activation requires independent authorization. Approvers see exactly what they authorize. Audit evidence identifies actors, changed fields, versions and decisions while excluding bank and tax values.
