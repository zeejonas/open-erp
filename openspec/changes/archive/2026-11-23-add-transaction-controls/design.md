## Context

This is the first of six changes toward procure-to-pay. Later changes add the ledger, vendors and purchase orders, receipts, bills with matching, and payments. What exists today:

- `RoleLevel.company` and `group_companies` exist, but every permission is organization-level and `AccessSnapshot` loads only organization-level roles. A company-level role can hold nothing.
- `submitOrHold` applies a write immediately when no policy matches.
- `ApprovalPolicyDefinition` has no amount and needs at least one stage.
- `eligibleTracks` excludes only the requester's own user ID. A service account can approve its owner's request, and its owner can approve the account's.
- One administrator can add a member to an approver group, or edit a role or policy, alone.

No financial document exists, so nothing can submit a transition yet. Company access and second-person control are reachable over HTTP in this change. Transition evaluation is not reachable until the purchase order change registers `purchase_order:issue`.

## Goals / Non-Goals

**Goals:**
- Company-level permissions that are enforced and reviewable.
- No single person can make a transaction grant or approver effective.
- One policy model for optional and required approval.
- Works for two people and for thousands.

**Non-Goals:** see proposal.md.

## Decisions

### 1. P2P permissions are company-level only

Transition permissions have level `company`. A shared-service team gets every company by making its group eligible at each one. Organization administrators therefore hold no transaction duty by default.

`Request.require(_:at:)` checks one permission at one company through a single joined query over the same path as `loadPermissions`, plus `group_companies` and an active company. See [Fluent query: join](https://docs.vapor.codes/fluent/query/#join). It throws `403` through [`Abort`](https://docs.vapor.codes/basics/errors/) whether the company is missing, in another organization, or ungranted, so existence is not disclosed.

`AccessSnapshot` also loads company-level roles and each group's companies, and gains `permissions(for:at:)`. `administrators` still counts organization-level permissions only.

Rejected:
- Permissions grantable at both levels: every full administrator would also hold every transaction duty.
- `company_users`: a second grant path beside groups, with no audit of which permissions it carries.

### 2. The first company-level permission is an access review

`company_access:read` on `GET /companies/:companyID/access` gives the enforcement a real route, and gives auditors who-can-do-what per company. It pages over the organization's active members who hold at least one company-level permission there, ordered by membership `createdAt`, then ID.

Rejected:
- Enforcement with no route: the catalog requires every permission to be enforced by a route, and it could only be tested indirectly.

### 3. One approval mode per permission

`Permission.approvalMode` replaces `ApprovalCatalog.isGateable`:

| Mode | No policy matches | Zero stages | Amounts | Used by |
|---|---|---|---|---|
| `never` | applies | n/a | n/a | reads, emergency disable, override |
| `optional` | applies | no | no | every permission gateable today |
| `required` | rejected, `409` | yes | yes | transitions |

Whether a change also needs a second person depends on its target rather than its permission, so that is a separate check (decision 4).

Rejected:
- An organization setting for fail-closed: turning it off would be an unreviewed control change.

### 4. A second person, decided by effect

A group is *controlled* when it holds a company-level role or is named by an active policy on a `required` permission. These changes are controlled:

- `group_member:*`, `group_role:*` and `group_company:*` on a controlled group, and an invitation into one
- `group_role:create` attaching a company-level role to any group
- `role:update` on a company-level role
- `service_account:update` of `subject`, `ownerId` or `enabled` when the account belongs to a controlled group
- `approval_policy:*` on a `required` permission

The invariant is that **the step that makes a grant effective is always controlled**. Adding members to an ordinary group is free, and attaching the company-level role to it later is what gets reviewed.

Access that only leaves is not delayed. `organization_user:delete`, `service_account:disable`, `service_account:delete`, `group:delete` and `company:delete` stay immediate, and satisfiability still blocks removals that break a policy.

A controlled change gets one extra track with no policy version, alongside any matching policy tracks. An eligible approver is an active **person** other than the requester who holds the request's permission. One approval completes the track, and the decision records the groups that granted the permission. If no such person exists when the change is submitted, the response is `409`.

Rejected:
- A built-in, locked policy row: it would need a group, and choosing that group is itself the control.
- Requiring a policy on these permissions first: whoever writes the first policy is unreviewed.
- Controlling every role and group write: routine access would need two people with no transaction at stake.

### 5. Closing the timing gaps

A group may become controlled after something was prepared for it.

- An invitation that carries no approved second-person track cannot be accepted into a controlled group. It responds `409` and must be reissued.
- A held change that is controlled when it applies, but has no second-person track, ends `failed`.
- Every change to roles, groups, memberships, eligibility, service accounts and policies takes `lockOrganization` before it evaluates whether it is controlled. Two changes that are each harmless alone therefore cannot combine. Locks and writes share one [Fluent transaction](https://docs.vapor.codes/fluent/transaction/).

Rejected:
- Locking only the group: a policy naming the group and a membership change would take different locks.

### 6. A person and their service accounts are one requester

`approval_requests.requester_owner_id` records the owner when a service account submits, and the append-only trigger protects it. A user is ineligible on a request when they are the requester, the requester's owner at submission, the requester's current owner, or a service account owned by the requester or by that owner. The rule applies to all requests, and to master override. `canComplete` removes the same set when it simulates a requester.

Rejected:
- Checking only the current owner: reassigning the account would let the old owner approve.

### 7. Amounts

A policy on a `required` permission may set `currency` (three uppercase letters) with `minAmount` (inclusive), `maxAmount` (exclusive), or both. It matches a transition in that currency whose amount is in range. A policy with no amounts matches any amount in any currency.

Every matching policy applies, so a zero-stage policy never loosens another. A gap between bands is rejected because nothing matches.

Amounts travel as JSON strings matching `^\d{1,15}(\.\d{1,4})?$` and are compared as `Decimal`. The columns are `numeric(19,4)`, declared with FluentSQL's `DataType.sql(unsafeRaw:)`, because the [Fluent field types](https://docs.vapor.codes/fluent/schema/#field) list has no decimal type. PostgresNIO decodes `numeric` to `Decimal` (`Decimal+PostgresCodable.swift`). The pattern is needed because a demo showed `Decimal(string:)` reading `"12abc"` as 12, `" 5"` as 5, and `"1e3"` as 1000.

Rejected:
- Amounts in the company's base currency: companies have no currency until the ledger change, and an organization-wide policy would be ambiguous.
- JSON numbers: clients that parse them as IEEE doubles lose precision.
- First matching band wins: order would silently decide the control.

### 8. Evaluating a transition

The caller supplies `permission`, `companyID`, `amount` and `currency`. Evaluation is a pure function over active policies:

```
matches = policies.filter(matches)
matches.isEmpty            -> rejected (409, nothing written)
all matches have no stages -> allowed
otherwise                  -> held; zero-stage tracks start approved
```

An allowed transition still writes a request with status `applied` and one approved track per policy version, so evidence has one shape. A zero-stage track has `current_stage` 0. At apply, the requester's permission is rechecked at the document's company. `ProposedChange` gains no case here: each document change adds its own, along with a revision check.

Rejected:
- A separate automatic-approval table: a second evidence source for auditors to reconcile.

### 9. No override of transaction controls

Requests with a second-person track, and requests on a `required` permission, refuse both master and operator override with a conflict. The remedy is another approver, or withdrawal. Optional requests keep both.

Rejected:
- Operator override for lockouts: an untracked identity would complete a control change.

## Risks / Trade-offs

- [Transition evaluation has no HTTP caller until the purchase order change] → It stays in this change so the purchase order change starts from a settled policy model. Evaluation is a pure function, and it and its evidence are tested with an existing permission passed in as a stand-in. The purchase order change must test both through its own route.
- [Two colluding people] → Two people is the stated minimum. Audit events and access reviews are the detective control.
- [One person with two verified identities] → Identity proofing belongs to the identity provider.
- [One administrator left] → They can still invite a second into Organization Administrators, which is not controlled. Control changes respond `409` until then.
- [Locking the organization serializes access administration] → These writes are rare, and `FOR NO KEY UPDATE` does not block foreign-key checks from ordinary writes.
- [Removing a member outright remains a one-person action] → Offboarding must be immediate. It can only reduce approvers, and satisfiability limits that.
- [A person could count twice through their service account in a multi-approval stage] → Addressed with the segregation-of-duties change.

## Migration Plan

Pre-release: edit the create migrations in place and recreate development databases. Rollback is a revert of the change.

## Open Questions

None block this change.
