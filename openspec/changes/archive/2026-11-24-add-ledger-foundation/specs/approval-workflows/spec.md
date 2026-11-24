## MODIFIED Requirements

### Requirement: Approval catalog
The system SHALL define in code which permissions can require approval and which fields each exposes. Every permission SHALL have an approval mode of `never`, `optional`, or `required`, defined in code. A permission is gateable when its mode is `optional` or `required`. Every `create`, `update`, and `delete` permission in the catalog SHALL be `optional` except `approval_override:create` and `gl_entry:create`, which SHALL be `never`. `webhook_subscription:disable` SHALL NOT be gateable. A transition permission SHALL be `required`. Gateability SHALL be selected explicitly by supported mutation operations, not inferred from a permission merely lacking the `:read` suffix. Each gateable `update` permission SHALL list every field its endpoint can change, by API name:

| Permission | Fields |
|---|---|
| `organization:update` | `code`, `name` |
| `company:update` | `code`, `name` |
| `gl_account:update` | `code`, `name`, `active` |
| `role:update` | `name`, `permissions` |
| `group:update` | `name` |
| `approval_policy:update` | `name`, `fields`, `companyId`, `currency`, `minAmount`, `maxAmount`, `stages` |
| `webhook_subscription:update` | `name`, `url`, `eventTypes`, `companyIds`, `enabled`, `rotateSecret` |

`GET /approval-catalog` SHALL return every gateable permission, its approval mode, its fields, and whether it supports company scope. Company scope SHALL be supported exactly for every `required` permission and for `company:update`, `company:delete`, `group:update`, `group:delete`, `group_member:create`, `group_member:delete`, `group_role:create`, `group_role:delete`, `group_company:create`, `group_company:delete`, and `fiscal_period:create`.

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

### Requirement: Matching writes to policies
When a member calls a gateable write and holds its permission, the system SHALL validate the request as it does today and then find every active policy in the organization that matches it. A policy SHALL match when its permission equals the write's permission, when it lists no fields or the write changes at least one listed field to a different value, and when it names no company or the write's company context includes that company. The write's company context SHALL be the company itself for `company:update` and `company:delete`, the linked company for `group_company:*`, the period's company for `fiscal_period:create`, the group's active eligible companies for `group:update`, `group:delete`, `group_member:*`, `group_role:*`, and an invitation into a group, and empty otherwise. An invitation into a group SHALL also be matched against `group_member:create` policies, because accepting it adds a group member. When no policy matches, a write on an `optional` permission SHALL apply immediately with today's response unless it is a controlled change, and a transition on a `required` permission SHALL be rejected. Controlled changes and transitions SHALL follow the transaction-controls capability. When one or more policies match a write on an `optional` permission, or the write is a controlled change, the system SHALL create an approval request with one track per matching policy, plus a second-person track for a controlled change, each policy track referencing that policy's current version, and SHALL respond `202 Accepted` with the request. Matching SHALL use the policies in force at submission, including for writes to approval policies themselves.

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
