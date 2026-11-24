## MODIFIED Requirements

### Requirement: Permission catalog
The system SHALL define permissions in code as `resource:action`, where action is one of `create`, `read`, `update`, `delete`, the explicitly defined emergency `disable`, or a transition verb defined by the capability that owns the document, and each permission has a level of `organization` or `company`. Every permission in the catalog SHALL be enforced by at least one route. The catalog SHALL contain the following organization-level permissions:

- `organization:read`, `organization:update`, `organization:delete`
- `company:create`, `company:read`, `company:update`, `company:delete`
- `organization_user:read`, `organization_user:delete`
- `organization_invitation:create`, `organization_invitation:read`, `organization_invitation:delete`
- `role:create`, `role:read`, `role:update`, `role:delete`
- `group:create`, `group:read`, `group:update`, `group:delete`
- `group_member:create`, `group_member:read`, `group_member:delete`
- `group_role:create`, `group_role:delete`
- `group_company:create`, `group_company:delete`
- `approval_policy:create`, `approval_policy:read`, `approval_policy:update`, `approval_policy:delete`
- `approval_request:read`
- `approval_override:create`
- `audit_event:read`
- `webhook_subscription:create`, `webhook_subscription:read`, `webhook_subscription:update`, `webhook_subscription:delete`, `webhook_subscription:disable`
- `webhook_event:read`, `webhook_payload:read`, `webhook_delivery:read`, `webhook_secret:read`
- `gl_account:create`, `gl_account:read`, `gl_account:update`

The catalog SHALL contain the following company-level permissions. A transition permission SHALL be company-level.

- `company_access:read`
- `fiscal_period:create`, `fiscal_period:read`, and the transitions `fiscal_period:close`, `fiscal_period:reopen`
- `gl_entry:create`, `gl_entry:read`, and the transitions `gl_entry:post`, `gl_entry:reverse`

#### Scenario: Unknown permission rejected
- **WHEN** a client creates or updates a role with a permission string not in the catalog
- **THEN** the system responds `400 Bad Request`

#### Scenario: Removed assignment permission rejected
- **WHEN** a client creates a role with `organization_role_assignment:create`
- **THEN** the system responds `400 Bad Request`

#### Scenario: Templates include approval permissions
- **WHEN** an organization is provisioned
- **THEN** "Organization Administrator" holds every approval permission including `approval_override:create`, and "Organization Viewer" holds `approval_policy:read` and `approval_request:read`

#### Scenario: Templates include audit read
- **WHEN** an organization is provisioned
- **THEN** "Organization Administrator" and "Organization Viewer" both hold `audit_event:read`

#### Scenario: Webhook permissions are explicit
- **WHEN** an authorized member reads the permission catalog
- **THEN** every webhook permission is listed at organization level and no permission implies another

#### Scenario: Company-level permission in an organization-level role
- **WHEN** a client creates an organization-level role with `company_access:read`
- **THEN** the system responds `400 Bad Request`

#### Scenario: Templates hold no company-level permission
- **WHEN** an organization is provisioned
- **THEN** no copied role holds any company-level permission, and "Organization Administrator" holds every `gl_account` permission

### Requirement: Route permissions
Organization-scoped routes SHALL require these permissions. A gateable write SHALL require its permission before it is matched to approval policies. Approving, rejecting, and withdrawing require no permission and are authorized by approver eligibility and by being the requester, as the approval-workflows capability defines.

| Route | Permission |
|---|---|
| `GET /me/access` | None; active membership |
| `GET /permissions` | `role:read` |
| `GET /organization` | `organization:read` |
| `PATCH /organization` | `organization:update` |
| `DELETE /organization` | `organization:delete` |
| `GET /companies`, `GET /companies/:id` | `company:read` |
| `POST /companies` | `company:create` |
| `PATCH /companies/:id` | `company:update` |
| `DELETE /companies/:id` | `company:delete` |
| `GET /users`, `GET /users/:id` | `organization_user:read` |
| `DELETE /organization-users/:userID` | `organization_user:delete` |
| `POST /organization-invitations` | `organization_invitation:create` |
| `GET /organization-invitations` | `organization_invitation:read` |
| `DELETE /organization-invitations/:id` | `organization_invitation:delete` |
| `POST /roles` | `role:create` |
| `GET /roles`, `GET /roles/:id` | `role:read` |
| `PATCH /roles/:id` | `role:update` |
| `DELETE /roles/:id` | `role:delete` |
| `POST /groups` | `group:create` |
| `GET /groups`, `GET /groups/:groupID` | `group:read` |
| `PATCH /groups/:groupID` | `group:update` |
| `DELETE /groups/:groupID` | `group:delete` |
| `POST /groups/:groupID/members` | `group_member:create` |
| `GET /groups/:groupID/members` | `group_member:read` |
| `DELETE /groups/:groupID/members/:userID` | `group_member:delete` |
| `POST /groups/:groupID/roles` | `group_role:create` |
| `DELETE /groups/:groupID/roles/:roleID` | `group_role:delete` |
| `POST /groups/:groupID/companies` | `group_company:create` |
| `DELETE /groups/:groupID/companies/:companyID` | `group_company:delete` |
| `GET /approval-catalog` | `approval_policy:read` |
| `POST /approval-policies` | `approval_policy:create` |
| `GET /approval-policies`, `GET /approval-policies/:id`, `GET /approval-policies/:id/versions` | `approval_policy:read` |
| `PATCH /approval-policies/:id` | `approval_policy:update` |
| `DELETE /approval-policies/:id` | `approval_policy:delete` |
| `GET /approval-requests` | `approval_request:read` |
| `GET /approval-requests/awaiting-me` | None; active membership, with results limited to requests the caller can approve |
| `GET /approval-requests/:id` | `approval_request:read`, or the requester, or a currently eligible approver |
| `POST /approval-requests/:id/override` | `approval_override:create` |
| `GET /gl-accounts`, `GET /gl-accounts/:id` | `gl_account:read` |
| `POST /gl-accounts` | `gl_account:create` |
| `PATCH /gl-accounts/:id` | `gl_account:update` |
| `GET /companies/:companyID/fiscal-periods` | `fiscal_period:read` at the company |
| `POST /companies/:companyID/fiscal-periods` | `fiscal_period:create` at the company |
| `POST /companies/:companyID/fiscal-periods/:id/close` | `fiscal_period:close` at the company |
| `POST /companies/:companyID/fiscal-periods/:id/reopen` | `fiscal_period:reopen` at the company |
| `GET /companies/:companyID/gl-entries`, `GET /companies/:companyID/gl-entries/:id` | `gl_entry:read` at the company |
| `POST /companies/:companyID/gl-entries` | `gl_entry:create` at the company |
| `PUT /companies/:companyID/gl-entries/:id` | `gl_entry:create` at the company, and being the draft's creator |
| `DELETE /companies/:companyID/gl-entries/:id` | `gl_entry:create` at the company |
| `POST /companies/:companyID/gl-entries/:id/post` | `gl_entry:post` at the company, and being the draft's creator |
| `POST /companies/:companyID/gl-entries/:id/reverse` | `gl_entry:reverse` at the company |

#### Scenario: Each route enforces its permission
- **WHEN** a member lacking the listed permission calls the route
- **THEN** the system responds `403 Forbidden`

#### Scenario: Role assignment routes removed
- **WHEN** a client calls `POST /organization-role-assignments`
- **THEN** the system responds `404 Not Found`
