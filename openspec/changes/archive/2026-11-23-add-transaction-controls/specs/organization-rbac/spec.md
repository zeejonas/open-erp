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

The catalog SHALL contain the company-level permission `company_access:read`. A transition permission SHALL be company-level.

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
- **THEN** no copied role holds `company_access:read`

### Requirement: Caller access
The system SHALL expose `GET /me/access` to any active member of the organization selected by `X-Organization-ID`, returning that organization's ID and the caller's effective organization-level permissions, sorted, and a `companies` list holding each company where the caller has at least one company-level permission, with those permissions sorted. The list SHALL be sorted by company ID. The result SHALL be computed by the same rule that enforces permissions. It SHALL be a complete single resource and SHALL NOT be paged. It SHALL be advisory for clients and SHALL grant nothing.

#### Scenario: Administrator
- **WHEN** an administrator calls `GET /me/access`
- **THEN** the response lists every organization-level permission

#### Scenario: Member with no group
- **WHEN** a member with no group calls `GET /me/access`
- **THEN** the system responds `200` with empty `permissions` and `companies` lists

#### Scenario: Access differs per organization
- **WHEN** a person is an administrator of organization A and a viewer of organization B, and calls with B selected
- **THEN** only the viewer's permissions are returned

#### Scenario: Not a member
- **WHEN** a person calls with an organization they do not belong to
- **THEN** the system responds `403 Forbidden` and does not reveal whether it exists

#### Scenario: Removed member
- **WHEN** a member is removed and then calls `GET /me/access`
- **THEN** the system responds `403 Forbidden`

#### Scenario: Missing organization
- **WHEN** a person calls without `X-Organization-ID`
- **THEN** the system responds `400 Bad Request`

#### Scenario: Company-level permissions
- **WHEN** a member's group holds a company-level role with `company_access:read` and is eligible only at Acme East
- **THEN** `companies` lists Acme East with `company_access:read`, and no other company

#### Scenario: Deleted company
- **WHEN** that company is deleted and the member calls `GET /me/access`
- **THEN** `companies` is empty
