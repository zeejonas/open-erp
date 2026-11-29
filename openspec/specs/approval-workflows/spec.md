# approval-workflows

## Purpose

Approval policies and versions, the approval catalog, matching writes to policies, approval requests and their lifecycle, approver eligibility, applying approved changes, master and operator override, and held invitations.
## Requirements
### Requirement: Approval catalog
The system SHALL define in code which permissions can require approval and which fields each exposes. Every permission SHALL have an approval mode of `never`, `optional`, or `required`, defined in code. A permission is gateable when its mode is `optional` or `required`. Every `create`, `update`, and `delete` permission in the catalog SHALL be `optional` except `approval_override:create`, `gl_entry:create` and `purchase_order:create`, which SHALL be `never`. `webhook_subscription:disable` SHALL NOT be gateable. A transition permission SHALL be `required`. Gateability SHALL be selected explicitly by supported mutation operations, not inferred from a permission merely lacking the `:read` suffix. Each gateable `update` permission SHALL list every field its endpoint can change, by API name:

| Permission | Fields |
|---|---|
| `organization:update` | `code`, `name` |
| `company:update` | `code`, `name` |
| `gl_account:update` | `code`, `name`, `active` |
| `vendor:update` | `code`, `legalName`, `dbaName`, `taxId`, `active`, `allowNewPurchasingTxns`, `allowNewBills`, `allowNewPayments` |
| `vendor_bank_account:update` | `label`, `method`, `accountNumber`, `routingCode`, `active` |
| `role:update` | `name`, `permissions` |
| `group:update` | `name` |
| `approval_policy:update` | `name`, `fields`, `companyId`, `currency`, `minAmount`, `maxAmount`, `stages`, `containsTwoWay` |
| `procurement_duty_rule:update` | `rules` |
| `webhook_subscription:update` | `name`, `url`, `eventTypes`, `companyIds`, `enabled`, `rotateSecret` |

`GET /approval-catalog` SHALL return every gateable permission, its approval mode, its fields, and whether it supports company scope. Company scope SHALL be supported exactly for every `required` permission and for `company:update`, `company:delete`, `group:update`, `group:delete`, `group_member:create`, `group_member:delete`, `group_role:create`, `group_role:delete`, `group_company:create`, `group_company:delete`, `fiscal_period:create`, and `procurement_duty_rule:update`.

#### Scenario: Read catalog
- **WHEN** a member with `approval_policy:read` calls `GET /approval-catalog`
- **THEN** the response lists `role:update` with fields `name` and `permissions`, and does not list `approval_override:create` or any `:read` permission

#### Scenario: Catalog requires permission
- **WHEN** a member without `approval_policy:read` calls `GET /approval-catalog`
- **THEN** the system responds `403 Forbidden`

#### Scenario: Integration changes are gateable
- **WHEN** an authorized member reads the approval catalog
- **THEN** it includes subscription create/update/delete, lists all subscription update fields, declares no company scope for these permissions, and excludes emergency disable

#### Scenario: Approval mode
- **WHEN** a member with `approval_policy:read` calls `GET /approval-catalog`
- **THEN** `company:update` is listed with mode `optional`

#### Scenario: Ledger modes
- **WHEN** a member with `approval_policy:read` calls `GET /approval-catalog`
- **THEN** `gl_entry:post`, `gl_entry:reverse`, `fiscal_period:close` and `fiscal_period:reopen` are `required`, `gl_account:create` is `optional`, and `gl_entry:create` is not listed

#### Scenario: Organization vendor policy
- **WHEN** a policy author reads the approval catalog
- **THEN** vendor and bank create/update are optional and support no company scope

#### Scenario: Purchase-order catalog
- **WHEN** a policy author reads the catalog
- **THEN** purchase_order:issue is required with company scope, procurement_duty_rule:update is optional with company scope and the rules field, and purchase_order:create is absent

### Requirement: Approval policies
Members with approval policy permissions SHALL be able to create, list, view, edit, and delete approval policies in their organization. A policy SHALL have a name unique among the organization's active policies, one gateable permission, an optional list of fields, an optional company, and one or more stages. A policy on a `required` permission MAY have no stages, meaning allowed without approval, and MAY name a currency together with a minimum amount, a maximum amount, or both. Each stage SHALL have one or more slots, and each slot SHALL name an active group in the organization and a required approval count of at least 1. A group SHALL appear at most once per stage. A currency SHALL be three uppercase letters. An amount SHALL be a string of at most 15 digits with at most 4 decimal places and no sign. When both bounds are given, the minimum SHALL be less than the maximum. The system SHALL respond `400 Bad Request` when the permission is not gateable, when a policy on an `optional` permission has no stages or names a currency or amount, when a currency or amount is malformed, when a currency is given without an amount or an amount without a currency, when fields are given for a permission that is not an `update`, when a field is not listed in the catalog for that permission, when a company is given for a permission without company scope, when the company is not an active company in the organization, when a group is not an active group in the organization, or when a slot's required count exceeds its group's active members. A policy's permission SHALL NOT change after creation.

Definitions and immutable versions SHALL accept optional Boolean `containsTwoWay` only for `purchase_order:issue`. Omitting it SHALL cover either kind of draft. Definitions saved before this capability SHALL decode with the condition absent. Updating the condition SHALL create a new policy version, participate in field-based approval of policy edits, and leave earlier requests pinned to their original versions.

#### Scenario: Create multi-stage policy
- **WHEN** a member with `approval_policy:create` creates "Role changes" on `role:update` with fields `permissions`, stage 1 needing 1 from "Security" and 1 from "IT", and stage 2 needing 1 from "CFO Office"
- **THEN** the policy is created as version 1 with `created_by` set

#### Scenario: Unknown field
- **WHEN** a policy on `company:update` lists field `company_code`
- **THEN** the system responds `400` and names the field

#### Scenario: Fields on a non-update permission
- **WHEN** a policy on `company:delete` lists any field
- **THEN** the system responds `400`

#### Scenario: Company on an unscoped permission
- **WHEN** a policy on `role:update` names a company
- **THEN** the system responds `400`

#### Scenario: Group from another organization
- **WHEN** a slot names a group belonging to organization A in a policy created in organization B
- **THEN** the system responds `400` and nothing is created

#### Scenario: Slot larger than its group
- **WHEN** a slot requires 3 approvals from a group with 2 active members
- **THEN** the system responds `400`

#### Scenario: Duplicate name
- **WHEN** a policy is created or renamed to a name used by an active policy in the organization
- **THEN** the system responds `409 Conflict`

#### Scenario: Policy from another organization
- **WHEN** a member of organization B reads, edits, or deletes a policy belonging to organization A by ID
- **THEN** the system responds `404 Not Found` and the policy is unchanged

#### Scenario: Missing permission
- **WHEN** a member without `approval_policy:create` creates a policy
- **THEN** the system responds `403 Forbidden`

#### Scenario: Amounts on an optional permission
- **WHEN** a policy on `role:update` names currency `USD` and minimum `1000`
- **THEN** the system responds `400` and nothing is created

#### Scenario: No stages on an optional permission
- **WHEN** a policy on `role:update` has no stages
- **THEN** the system responds `400` and nothing is created

#### Scenario: Malformed amount
- **WHEN** a policy on a `required` permission sends minimum `12abc`, `1e3`, `-1`, or a JSON number
- **THEN** the system responds `400` and names the amount

#### Scenario: Amount without a currency
- **WHEN** a policy on a `required` permission names a minimum and no currency
- **THEN** the system responds `400`

#### Scenario: Empty range
- **WHEN** a policy's minimum is equal to or greater than its maximum
- **THEN** the system responds `400`

#### Scenario: Invalid condition
- **WHEN** a policy for a ledger permission specifies containsTwoWay or a PO policy supplies a string for this condition
- **THEN** the system responds 400 and creates no version

### Requirement: Policy versions
Creating a policy SHALL record version 1. Every edit SHALL record the next version, an immutable snapshot of the full definition with `created_by` and `created_at`. Deleting a policy SHALL soft-delete it with `deleted_by` and keep its versions. `GET /approval-policies/:id/versions` SHALL list a policy's versions for members with `approval_policy:read`. No route SHALL change or remove a version.

#### Scenario: Edit records a version
- **WHEN** a member with `approval_policy:update` changes stage 2's group of policy "Role changes"
- **THEN** version 2 holds the new definition and version 1 is unchanged

#### Scenario: Deleted policy keeps history
- **WHEN** a policy with 3 versions is deleted
- **THEN** it no longer matches writes and its 3 versions remain readable by ID

### Requirement: Policy references
A group named by any slot of an active policy SHALL NOT be deletable. A company named by an active policy SHALL NOT be deletable.

#### Scenario: Delete approver group
- **WHEN** a member deletes a group that an active policy uses as an approver pool
- **THEN** the system responds `409 Conflict`

#### Scenario: Delete scoped company
- **WHEN** a member deletes a company that an active policy is scoped to
- **THEN** the system responds `409 Conflict`

### Requirement: Matching writes to policies
When a member calls a gateable write and holds its permission, the system SHALL validate the request as it does today and then find every active policy in the organization that matches it. A policy SHALL match when its permission equals the write's permission, when it lists no fields or the write changes at least one listed field to a different value, and when it names no company or the write's company context includes that company. The write's company context SHALL be the company itself for `company:update` and `company:delete`, the linked company for `group_company:*`, the period's company for `fiscal_period:create`, the rule set's company for `procurement_duty_rule:update`, the group's active eligible companies for `group:update`, `group:delete`, `group_member:*`, `group_role:*`, and an invitation into a group, and empty otherwise. An invitation into a group SHALL also be matched against `group_member:create` policies, because accepting it adds a group member. When no policy matches, a write on an `optional` permission SHALL apply immediately with today's response unless it is a controlled change, and a transition on a `required` permission SHALL be rejected. Controlled changes and transitions SHALL follow the transaction-controls capability. When one or more policies match a write on an `optional` permission, or the write is a controlled change, the system SHALL create an approval request with one track per matching policy, plus a second-person track for a controlled change, each policy track referencing that policy's current version, and SHALL respond `202 Accepted` with the request. Matching SHALL use the policies in force at submission, including for writes to approval policies themselves.

#### Scenario: No policies
- **WHEN** an organization has no approval policies and a member with `company:update` renames a company
- **THEN** the company is renamed and the system responds `200 OK`

#### Scenario: Matching write is held
- **WHEN** policy "Role changes" covers `role:update` field `permissions` and a member with `role:update` adds a permission to a role
- **THEN** the system responds `202` with a pending request, and the role's permissions are unchanged

#### Scenario: Unlisted field passes through
- **WHEN** the same member renames the role without changing its permissions
- **THEN** the role is renamed immediately

#### Scenario: Unchanged value does not match
- **WHEN** a `PATCH` sends the role's current permissions unchanged together with a new name
- **THEN** "Role changes" does not match and the rename applies immediately

#### Scenario: Several policies match
- **WHEN** an organization-wide policy and a policy scoped to company A both cover `company:update`, and a member renames company A
- **THEN** the request has two tracks, one per policy

#### Scenario: Company routing
- **WHEN** a policy scoped to company A covers `company:update` and a member renames company B
- **THEN** the rename applies immediately

#### Scenario: Group eligible at several companies
- **WHEN** group G is eligible at companies A and B, policies scoped to A and to B cover `group_member:create`, and a member adds a user to G
- **THEN** the request has a track for each policy

#### Scenario: Invitation into a gated group
- **WHEN** a policy covers `group_member:create` and a member with `organization_invitation:create` invites a user into a group
- **THEN** the system responds `202` with a pending request that has a track for that policy

#### Scenario: Missing permission still forbidden
- **WHEN** a member without `role:update` calls `PATCH /roles/:id`
- **THEN** the system responds `403 Forbidden` and no request is created

#### Scenario: Invalid write rejected before holding
- **WHEN** a held write would fail validation, for example a role permission not in the catalog
- **THEN** the system responds `400` and no request is created

#### Scenario: Loosening a policy
- **WHEN** policy P covers `approval_policy:update` and a member edits P to remove its own stage
- **THEN** the edit is held under P's current version and P is unchanged until approved

#### Scenario: Company-scoped period policy
- **WHEN** a policy scoped to company A covers `fiscal_period:create` and a member adds a period at company B
- **THEN** the period is created immediately

### Requirement: Approver eligibility and stages
Within each track, stages SHALL proceed in order, and only the current stage SHALL accept approvals. A member SHALL be eligible in a track when they belong, through an active group membership, to a group named by a slot of the track's current stage, they are not the requester or linked to the requester, and they have not already approved in that track. Eligibility in a second-person track SHALL follow the transaction-controls capability. A user is linked to the requester when the requester is a service account and the user owned it at submission or owns it now, or when the user is a service account currently owned by the requester or by a person linked to the requester. The owner at submission SHALL be recorded on the request and the database SHALL reject changing it. Group membership SHALL be evaluated at decision time. Approving SHALL record one decision in every pending track where the member is eligible, including the groups that qualified them, and SHALL respond `403 Forbidden` when they are eligible in none. A stage SHALL complete when its approvers can be assigned to its slots, one slot per approver, so that every slot reaches its required count. A track SHALL be approved when its last stage completes. The request SHALL apply when every track is approved.

For `purchase_order:issue`, an eligible approver SHALL also be a person whose prospective approval passes the procurement-duty-rules check for the exact revision. A person approving in multiple tracks SHALL have one effective PO approval duty. A service principal SHALL never provide a human approval slot for PO issue.

#### Scenario: Requester cannot approve
- **WHEN** the requester belongs to an approver group and approves their own request
- **THEN** the system responds `403 Forbidden` and no decision is recorded

#### Scenario: Parallel slots
- **WHEN** stage 1 needs 1 from "Security" and 1 from "IT", and only a Security member has approved
- **THEN** stage 1 is not complete, and it completes once an IT member approves

#### Scenario: One person cannot fill two slots
- **WHEN** a member of both "Security" and "IT" approves stage 1 and nobody else has
- **THEN** stage 1 is not complete

#### Scenario: Best slot assignment
- **WHEN** stage 1 needs 1 from "Security" and 1 from "IT", member X belongs to both, member Y belongs only to "Security", and X and Y have approved
- **THEN** stage 1 is complete

#### Scenario: Sequential stages
- **WHEN** a member of the stage 2 group approves while stage 1 is incomplete, and is not eligible for stage 1
- **THEN** the system responds `403 Forbidden`

#### Scenario: Count in several tracks
- **WHEN** a member belongs to an approver group in both tracks of a request and approves once
- **THEN** a decision is recorded in each track

#### Scenario: Removed approver
- **WHEN** a member is removed from the approver group after the request was submitted and then approves
- **THEN** the system responds `403 Forbidden`

#### Scenario: Request from another organization
- **WHEN** a member of organization B approves a request belonging to organization A
- **THEN** the system responds `404 Not Found`

#### Scenario: Owner of the requesting service account
- **WHEN** a service account submits a request and its owner belongs to the approver group and approves
- **THEN** the system responds `403 Forbidden` and no decision is recorded

#### Scenario: Service account of the requester
- **WHEN** a person submits a request and a service account they own belongs to the approver group and approves
- **THEN** the system responds `403 Forbidden` and no decision is recorded

#### Scenario: Owner reassigned after submission
- **WHEN** a service account submits a request, its ownership moves to another person, and the former owner approves
- **THEN** the system responds `403 Forbidden` and no decision is recorded

#### Scenario: Writer is a stage member
- **WHEN** a stage contains an otherwise eligible writer whose approval would violate a company duty rule
- **THEN** approving returns 403 without adding a decision or a duty action

### Requirement: Rejection and withdrawal
An eligible approver SHALL be able to reject a pending request with a required comment, which SHALL end the request as `rejected`. The requester SHALL be able to withdraw their own pending request, which SHALL end it as `withdrawn`. Only `pending` requests SHALL accept decisions or withdrawal, and other requests SHALL respond `409 Conflict`.

#### Scenario: Reject
- **WHEN** an eligible approver rejects a pending request with a comment
- **THEN** the request is `rejected` and the change is not applied

#### Scenario: Reject without comment
- **WHEN** an eligible approver rejects without a comment
- **THEN** the system responds `400`

#### Scenario: Withdraw
- **WHEN** the requester withdraws their pending request
- **THEN** the request is `withdrawn`

#### Scenario: Withdraw someone else's request
- **WHEN** a member who is not the requester withdraws a request
- **THEN** the system responds `403 Forbidden`

#### Scenario: Decide a closed request
- **WHEN** an approver approves a request that is already `applied`
- **THEN** the system responds `409 Conflict`

### Requirement: Applying approved changes
When a request's last track is approved, the system SHALL apply the change in the same transaction as the final decision, attribute it to the requester (`created_by`, `updated_by`, or `deleted_by`), and mark the request `applied`. Before applying, the system SHALL re-check that the requester is still an active member holding the permission, that every touched field still has the value recorded at submission, that the target still exists, and that today's uniqueness and delete rules hold. If any check fails, the change SHALL NOT apply, and the decision SHALL be recorded with the request marked `failed` and a reason. Concurrent final decisions SHALL apply a change at most once.

#### Scenario: Apply on final approval
- **WHEN** the last required approval is recorded on a request to rename company A
- **THEN** company A is renamed with `updated_by` set to the requester, and the request is `applied`

#### Scenario: Stale value
- **WHEN** company A was renamed directly after a held rename was submitted, and the held rename is then approved
- **THEN** the request is `failed`, the decision is recorded, and the direct rename stands

#### Scenario: Requester lost the permission
- **WHEN** the requester no longer holds `company:update` when the final approval is recorded
- **THEN** the request is `failed` and the company is unchanged

#### Scenario: Uniqueness at apply
- **WHEN** a held company create is approved after another company took its code
- **THEN** the request is `failed` and no company is created

#### Scenario: Concurrent final approvals
- **WHEN** two eligible approvers submit the final approval at the same time
- **THEN** the change applies once

### Requirement: Master override
A member holding `approval_override:create` SHALL be able to complete a pending request in one action with a required reason, regardless of stages and tracks, except on a request they made or whose requester they are linked to. The system SHALL respond `409 Conflict` to an override of a request that has a second-person track or is on a `required` permission. The override SHALL be recorded as a decision of kind `override` and SHALL apply the change under the same checks as a final approval.

#### Scenario: Override
- **WHEN** a member with `approval_override:create` overrides a request whose stage 1 is incomplete, with a reason
- **THEN** the change applies and one `override` decision is recorded

#### Scenario: Override own request
- **WHEN** the requester holds `approval_override:create` and overrides their own request
- **THEN** the system responds `403 Forbidden`

#### Scenario: Override without permission
- **WHEN** a member without `approval_override:create` overrides a request
- **THEN** the system responds `403 Forbidden`

#### Scenario: Override without reason
- **WHEN** an override has no reason
- **THEN** the system responds `400`

#### Scenario: Override by a linked owner
- **WHEN** the owner of the requesting service account holds `approval_override:create` and overrides the request
- **THEN** the system responds `403 Forbidden` and the change is not applied

#### Scenario: Override a controlled change
- **WHEN** a member with `approval_override:create` overrides a request that has a second-person track
- **THEN** the system responds `409 Conflict`, no decision is recorded, and the request stays pending

### Requirement: Operator override
The system SHALL provide an `approval-override` CLI command that, given a request ID, an operator name, and a reason, completes the pending request under the same checks as a final approval. It SHALL record an `override` decision with no deciding user, the operator name, and the reason, and SHALL log it. It SHALL NOT depend on the platform administrator flag. It SHALL fail without changes for a request that has a second-person track or is on a `required` permission.

#### Scenario: Stuck request
- **WHEN** an operator runs `approval-override` for a pending request with an operator name and reason
- **THEN** the change applies and the decision records the operator name and reason

#### Scenario: Closed request
- **WHEN** the request is not `pending`
- **THEN** the command fails without changes

#### Scenario: Controlled change
- **WHEN** an operator runs `approval-override` for a request that has a second-person track
- **THEN** the command fails, no decision is recorded, and the request stays pending

### Requirement: Approval requests
A request SHALL record its organization, permission, target, requester, proposed change with before and after values, status (`pending`, `applied`, `rejected`, `withdrawn`, or `failed`), failure reason, tracks, and decisions. Members with `approval_request:read` SHALL be able to list and view every request in their organization. The requester, members of a group named by the current stage of a pending track, and users eligible in a pending second-person track SHALL be able to view that request without `approval_request:read`. A request outside the caller's organization, or one that does not exist, SHALL respond `404 Not Found`. Vendor changes SHALL store and return the full tax and bank values so that approvers see what they authorize. Emitted approval events SHALL exclude the proposed change.

#### Scenario: Read requests
- **WHEN** a member with `approval_request:read` calls `GET /approval-requests?status=pending`
- **THEN** only the organization's pending requests are returned

#### Scenario: Requester views own request
- **WHEN** a requester without `approval_request:read` calls `GET /approval-requests/:id` for their request
- **THEN** the system responds `200 OK` with its tracks, decisions, and before and after values

#### Scenario: Unrelated member
- **WHEN** a member who lacks `approval_request:read`, did not make the request, and is not eligible on it views it
- **THEN** the system responds `403 Forbidden`

#### Scenario: Request from another organization
- **WHEN** a member of organization B views a request belonging to organization A
- **THEN** the system responds `404 Not Found`

#### Scenario: Approval reader inspects a bank request
- **WHEN** an organization-wide approval reader retrieves a pending or completed bank change
- **THEN** it shows every current and proposed bank value, including a change that keeps the last four digits

### Requirement: Requests awaiting the caller
The system SHALL expose `GET /approval-requests/awaiting-me` to any active member of the organization selected by `X-Organization-ID`, without requiring `approval_request:read`. It SHALL return only pending requests in that organization where the caller is eligible to approve at least one pending track, using the same rule as approving: the caller is not the requester or linked to the requester, belongs through an active group membership to a group named by a slot of the track's current stage or is eligible in the second-person track, and has not already approved in that track. Group membership and permissions SHALL be evaluated at request time. It SHALL use the standard paged envelope, accept only `page` and `per`, order by request `updatedAt`, and return the same item shape as `GET /approval-requests`.

For a PO issue the eligibility predicate and paged total SHALL also apply the human-only and prospective duty checks for that revision.

#### Scenario: Eligible approver without read permission
- **WHEN** a member without `approval_request:read` belongs to a group named by the current stage of a pending request
- **THEN** the request is listed, and `metadata.total` counts it

#### Scenario: Later stage
- **WHEN** a member belongs only to a group named by stage 2 of a request whose track is at stage 1
- **THEN** the request is not listed until the track reaches stage 2

#### Scenario: Requester excluded
- **WHEN** a member made a request and also belongs to a group named by its current stage
- **THEN** the request is not listed for them

#### Scenario: Already approved
- **WHEN** a member has approved in the only track they are eligible for and the stage is still incomplete
- **THEN** the request is not listed for them

#### Scenario: Eligible in one of several tracks
- **WHEN** a member has approved in one pending track and remains eligible in another pending track of the same request
- **THEN** the request is listed once

#### Scenario: Ended request
- **WHEN** a request is applied, rejected, withdrawn, or failed
- **THEN** it is not listed for any member

#### Scenario: Group membership removed
- **WHEN** a member loses the group membership that made them eligible
- **THEN** their next call does not list the request

#### Scenario: Paging and strict parameters
- **WHEN** a member with 30 awaiting requests calls `GET /approval-requests/awaiting-me?page=2&per=10`
- **THEN** the response holds requests 11 through 20 in list order with `total` 30, and a call with `status=pending` responds `400 Bad Request`

#### Scenario: Another organization
- **WHEN** a member of organizations A and B is eligible only on a request in A and selects B
- **THEN** the request is not listed

#### Scenario: Not a member
- **WHEN** a caller with no active membership in the selected organization calls the route
- **THEN** the system responds `403 Forbidden` without listing any request

#### Scenario: Missing credentials or organization
- **WHEN** a caller supplies no bearer token, or supplies one without `X-Organization-ID`
- **THEN** the system responds as other organization routes do, with `401 Unauthorized` or `400 Bad Request` respectively

#### Scenario: Second-person track
- **WHEN** a controlled change is pending and a member who could be its second person calls the route
- **THEN** the request is listed for them and not for the requester

#### Scenario: Duty-ineligible actor pages through results
- **WHEN** the caller belongs to the pending stage group but would violate a duty rule by approving
- **THEN** the PO request contributes neither an item nor a count to awaiting-me

### Requirement: Append-only decisions
Each decision SHALL record its request, track (none for an override), kind (`approve`, `reject`, or `override`), deciding user or operator name, the groups that qualified the decider, comment or reason, and time. No route SHALL change or remove a decision, a request's proposed change, or its tracks' policy versions. The database SHALL reject every update and delete of a decision or a policy version, every delete of a request or a track, every update that changes a request's organization, permission, target, proposed change, requester, or creation time, and every update that changes a track's request, policy version, or creation time, regardless of which code or login issues it. A request's status and failure reason, and a track's stage and status, SHALL remain writable. No foreign key SHALL cascade deletes into these tables.

#### Scenario: Evidence after a policy edit
- **WHEN** a request is applied and its policy is later edited and deleted
- **THEN** the request still shows the policy version it was approved under and every decision

#### Scenario: Direct edit of a decision
- **WHEN** any database session updates or deletes a row in `approval_decisions` or `approval_policy_versions`
- **THEN** the database raises an error and the row is unchanged

#### Scenario: Direct edit of a proposed change
- **WHEN** any database session changes the `change` or `requested_by` of an approval request, or deletes the request
- **THEN** the database raises an error and the row is unchanged

#### Scenario: Direct edit of a track's policy version
- **WHEN** any database session changes a track's `policy_version_id`, or deletes the track
- **THEN** the database raises an error and the row is unchanged

#### Scenario: Status still changes
- **WHEN** a request moves from `pending` to `applied`, including a write that resends its unchanged proposed change
- **THEN** the update succeeds

### Requirement: Held invitations
An invitation whose creation matches a policy or is a controlled change SHALL be created with its token returned to the requester in the `202` response, and SHALL NOT be acceptable until its request is applied. Its expiry SHALL start when the request is applied. If the request is rejected, withdrawn, or failed, the invitation SHALL be revoked.

#### Scenario: Accept before approval
- **WHEN** a user accepts an invitation whose request is pending
- **THEN** the system responds `409 Conflict` and no membership is created

#### Scenario: Accept after approval
- **WHEN** the invitation's request is applied, even after the invitation's original expiry, and the user accepts it
- **THEN** the membership and group membership are created

#### Scenario: Rejected invitation
- **WHEN** the invitation's request is rejected
- **THEN** the invitation is revoked and accepting it responds as a revoked invitation does today

#### Scenario: Invitation into a controlled group
- **WHEN** no policy covers `organization_invitation:create` and a member invites a person into a controlled group
- **THEN** the system responds `202`, and accepting before a second person approves responds `409 Conflict`

### Requirement: Policy satisfiability
Saving a policy SHALL respond `400 Bad Request` naming the stage when active group members cannot complete a stage under the one-slot-per-approver rule, or when they could not complete it without a member who could make the request and the users linked to that member. A member could make the request when they hold the policy's permission (for a company-level permission, at the policy's company, or at any company when the policy names none) or, for a policy on `group_member:create`, also `organization_invitation:create`. A policy with no stages SHALL always be satisfiable. Removing a member or group member SHALL respond `409 Conflict` when it would take an active policy from satisfiable to unsatisfiable. These rules SHALL run when a change is submitted and again when it is applied. They SHALL NOT be re-evaluated when access is granted, and they SHALL NOT apply to tracks already pending under an earlier policy version.

For PO issue policies the system SHALL count only people as prospective requesters and stage approvers. Submission of an actual order SHALL additionally apply the concrete staffing check defined by procurement-duty-rules.

#### Scenario: Sole approver could make the request
- **WHEN** a policy on `company:update` needs 1 approval from a group whose only member holds `company:update`
- **THEN** the system responds `400` and no policy is created

#### Scenario: One-person organization
- **WHEN** the only member of an organization creates a policy with themselves as the approver
- **THEN** the system responds `400`

#### Scenario: Approver cannot make the request
- **WHEN** a policy on `company:update` needs 1 approval from a group whose only member lacks `company:update`
- **THEN** the policy is created

#### Scenario: Two approvers who can both make the request
- **WHEN** a policy needs 1 approval from a group of two members who both hold the permission
- **THEN** the policy is created

#### Scenario: One person cannot fill two slots
- **WHEN** a stage needs 1 from "Security" and 1 from "IT", and one person is the only member of both
- **THEN** the system responds `400` naming the stage

#### Scenario: Removal breaks a policy
- **WHEN** removing a member from a group would leave an active policy's stage unable to complete
- **THEN** the system responds `409` and the member remains

#### Scenario: Removing the member from the organization
- **WHEN** removing a member from the organization would leave an active policy's stage unable to complete
- **THEN** the system responds `409` and the membership remains

#### Scenario: Policy already unsatisfiable
- **WHEN** an active policy is already unsatisfiable and a member is removed
- **THEN** this rule does not refuse the removal

#### Scenario: Group from another organization
- **WHEN** a slot names a group belonging to another organization
- **THEN** the system responds `400` and members of that group are not counted

#### Scenario: Held policy no longer satisfiable
- **WHEN** a held policy is approved after its approvers were removed
- **THEN** the request is `failed` with its reason and no policy is created

#### Scenario: Only other approver is the requester's service account
- **WHEN** a policy on `company:update` needs 1 approval from a group of Alice, who holds `company:update`, and a service account Alice owns
- **THEN** the system responds `400` and no policy is created

#### Scenario: Machine cannot complete a PO stage
- **WHEN** a PO issue policy requires two approvals from a group with one person and one integration
- **THEN** saving the policy returns 400 naming the stage

### Requirement: Webhook approval operations
Subscription create/update/delete SHALL enter the existing ProposedChange approval workflow, preserve API outcome contracts, and recheck tenant ownership, requester authority, source-read/payload grants where required, revision preconditions and current outbound authority at application. A held operation SHALL not generate secrets, export business data or mutate the active configuration. Existing approver eligibility, requester separation, concurrent final-approval protection and attributed master/operator override rules SHALL apply. Emergency disable, automatic pause and secret disclosure SHALL never create held requests. An override SHALL remain visible as a distinct recorded action and SHALL not bypass destination safety, tenant isolation or revision preconditions.

#### Scenario: Two final approvals
- **WHEN** two approvers concurrently finish a held subscription activation
- **THEN** exactly one configuration revision is applied

#### Scenario: Activation loses authority
- **WHEN** a held enablement loses its requester's payload/source grant before final approval
- **THEN** it ends failed with the decision retained and the subscription remains disabled

#### Scenario: Cross-tenant held reference
- **WHEN** a proposed webhook mutation contains a subscription from another organization
- **THEN** submission is rejected without disclosing its payload and nothing can be applied in that tenant

### Requirement: Service account approval gating
`service_account:create`, `service_account:update`, and `service_account:delete` SHALL be gateable, and the catalog SHALL list `service_account:update` with fields `name`, `description`, `ownerId`, `subject`, and `enabled`. None SHALL support company scope. `service_account:disable` SHALL NOT be gateable. A held registration SHALL re-check subject uniqueness and owner eligibility when applied, and SHALL end `failed` if either no longer holds. Service accounts SHALL be able to submit and withdraw requests and, through group membership, approve them under the same eligibility rules as people, except in a second-person track or a PO issue track, where only people are eligible. Only a person SHALL be able to submit PO issue.

#### Scenario: Held registration
- **WHEN** a policy covers `service_account:create` and a member registers a service account
- **THEN** the system responds `202` with a pending request and no account exists until it is approved

#### Scenario: Re-enable held
- **WHEN** a policy covers `service_account:update` field `enabled` and a member re-enables a disabled account
- **THEN** the system responds `202` and the account stays disabled until approved

#### Scenario: Subject taken before apply
- **WHEN** a held registration for subject `abc@clients` is approved after another account bound `abc@clients`
- **THEN** the request ends `failed` and no account is created

#### Scenario: Service account write held
- **WHEN** a policy covers `company:update` and a service account renames a company
- **THEN** the system responds `202` with a request whose requester is the service account, and the service account cannot approve it
