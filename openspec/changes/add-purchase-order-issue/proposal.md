## Why

A company needs to establish exactly what it agreed to buy, which revision it approved, and who contributed to that decision. The existing transition engine handles approval policies, but a requester check alone lets a drafter approve an order submitted by someone else.

## What Changes

- Persist editable PO drafts and issue immutable, numbered revisions in company base currency. Support amendments and closing the unfulfilled remainder with a reason.
- Distinguish quantity-based goods and services from amount-based fixed-fee services. Set two-way or three-way matching per issued line and retain stable line identities.
- Add the required company transition `purchase_order:issue`. Let a company route orders containing a two-way line through an additional approval policy.
- Add configurable company duty rules and append-only evidence for `vendor.write`, `po.write` and `po.approve`. Apply the rules to each revision, including when the submitter and drafter differ. Require independent approval to change the rules.

## Capabilities

### New Capabilities

- `purchase-orders` covers drafts, calculations, issue, amendments, close and history.
- `procurement-duty-rules` covers company rules, human attribution, eligibility and evaluation of the vendor and PO evidence.

### Modified Capabilities

- `organization-rbac` adds company purchase-order and duty-rule route permissions.
- `approval-workflows` extends the catalog, policy definitions and approver eligibility for these operations.
- `transaction-controls` adds a PO matching condition and company-scoped second-person rule governance.

## Non-goals

Receipts, bills, payments, GL posting, automatic completion, a purchasing catalog, unit conversion, a bulk import API and removal of service-account ownership from existing workflows belong to other changes.

## Impact

Apply after [vendor master data](../archive/2026-11-24-add-vendor-master-data/proposal.md). This second part of Change 3 affects procurement tables, company RBAC, policy versioning, the approval inbox, and the generated API contract. Older policy definitions keep their existing meaning when the new PO condition is absent.

**SOX/SOC controls.** The issue route checks the company's grant before submission. Each issued revision identifies its exact approved content, vendor evidence, applicable rules and policy versions. A person who would complete a forbidden combination cannot approve, including through another policy track.
