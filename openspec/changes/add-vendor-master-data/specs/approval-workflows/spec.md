## MODIFIED Requirements

### Requirement: Approval catalog
The system SHALL define in code which permissions can require approval and which fields each exposes. Every permission SHALL have an approval mode of `never`, `optional`, or `required`, defined in code. A permission is gateable when its mode is `optional` or `required`. Every `create`, `update`, and `delete` permission in the catalog SHALL be `optional` except `approval_override:create` and `gl_entry:create`, which SHALL be `never`. `webhook_subscription:disable` SHALL NOT be gateable. A transition permission SHALL be `required`. Gateability SHALL be selected explicitly by supported mutation operations, not inferred from a permission merely lacking the `:read` suffix. Each gateable `update` permission SHALL list every field its endpoint can change, by API name:

| Permission | Fields |
|---|---|
| `organization:update` | `code`, `name` |
| `company:update` | `code`, `name` |
| `gl_account:update` | `code`, `name`, `active` |
| `vendor:update` | `code`, `legalName`, `dbaName`, `taxId`, `active`, `allowNewPurchasingTxns`, `allowNewBills`, `allowNewPayments` |
| `vendor_bank_account:update` | `label`, `method`, `accountNumber`, `routingCode`, `active` |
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

#### Scenario: Organization vendor policy
- **WHEN** a policy author reads the approval catalog
- **THEN** vendor and bank create/update are optional and support no company scope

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
