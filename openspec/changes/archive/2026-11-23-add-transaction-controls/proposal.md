## Why

Purchase orders, receipts, bills and payments need preventive controls that the platform does not have. Company-level roles can be created but nothing enforces them, approval policies cannot route by amount, a write with no matching policy applies immediately, and one administrator can change who holds access or who approves. These controls must exist before the first financial document does.

## What Changes

Enforced on routes by this change:

- **Company-level permissions are enforced.** A group's company-level roles apply at exactly its eligible companies. `GET /me/access` reports them per company.
- **Company access review.** `GET /companies/:companyID/access` lists who holds which company-level permissions at a company, for periodic access reviews. It requires `company_access:read`, the first company-level permission.
- **Control changes need a second person.** Changes that decide who holds company-level permissions, or who approves transactions, are always held until another person approves them. No policy has to exist first, and neither master nor operator override can complete them.
- **A person and their service accounts count as one requester.** Neither can approve the other's request, on any approval request. **BREAKING**
- `GET /approval-catalog` states each permission's approval mode: `optional` or `required`. **BREAKING**: entries gain a field.

Built here, first reached when a document capability registers a transition:

- **Amount routing.** A policy on a transition may name a currency with a minimum, a maximum, or both.
- **Explicit zero-approval tier.** A policy on a transition may have no stages, meaning "allowed without approval".
- **Fail-closed transitions.** A transition that no policy matches is rejected. Every transition leaves an approval request naming the policy versions that allowed or held it.

## Capabilities

### New Capabilities

- `transaction-controls`: company-scoped authorization, company access review, second-person control changes, and the policy rules every financial transition follows.

### Modified Capabilities

- `organization-rbac`: adds `company_access:read` and transition verbs to the catalog; caller access includes company-level permissions.
- `organization-groups`: company-level roles are now enforced at eligible companies.
- `approval-workflows`: approval modes, amount and zero-stage policies, service account owner separation, override limits, and satisfiability for company-level requesters.
- `organization-membership`: an invitation that was not approved by a second person cannot be accepted into a controlled group.

## Non-goals

- Purchase orders, receipts, bills, payments, vendors, or any ledger posting. Each later change registers its own transitions and permissions.
- Configurable segregation-of-duties rules and duty history. They arrive with the first document that has duties.
- Counting a person and their service accounts as one approver when a stage needs several approvals.
- Detecting documents split to stay under an amount limit.
- Second-person control over organization-level roles that no transaction depends on.
- Currency conversion. An amount is compared only with policies in its own currency.
- Removing the unused `company_users` table.

## SOX/SOC impact

- **Access control:** company-level access is explicit, enforced, and reviewable per company. Nothing is implied by a missing or default value.
- **Change management of controls:** one person cannot grant transaction access or choose transaction approvers alone.
- **Authorization:** transactions fail closed, and "no approval needed" is a versioned decision rather than an absent rule.
- **Segregation of duties:** a person can no longer approve their own service account's request, or the reverse.
- **Audit trail:** automatic approvals, holds and second-person approvals all leave the same append-only request, track and decision evidence. Rejections leave none, because nothing happened.

## Impact

- Code: `Auth/` (permission levels, access snapshot, request checks), `Approval/` (catalog, policy rules, service), `GroupController`, `InvitationController`, `MeController`, a new company access route, and the published OpenAPI contract.
- Tables edited in place: `approval_policies` (currency and amount bounds), `approval_requests` (requesting service account's owner), and `approval_request_tracks` (a nullable policy version).
- Organizations need two people holding a control permission to change transaction controls. One administrator can still invite the second.
- No new dependencies.
