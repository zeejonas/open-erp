## MODIFIED Requirements

### Requirement: Default list order
Unless an endpoint declares a sort parameter and the request supplies it, every list backed by timestamped rows SHALL be ordered newest first by the listed model's `updatedAt`, or by `createdAt` when the model has no `updatedAt`, and then by `id` ascending. An endpoint that does not declare a sort parameter SHALL reject one as an undeclared parameter.

| Endpoint | Order |
|---|---|
| `GET /companies` | company `updatedAt` |
| `GET /users` | user `updatedAt` |
| `GET /roles` | role `updatedAt` |
| `GET /permissions` | `permission` ascending |
| `GET /groups` | group `updatedAt` |
| `GET /me/organizations` | organization `updatedAt` |
| `GET /groups/:groupID/members` | group membership `createdAt` |
| `GET /organization-invitations` | invitation `createdAt` |
| `GET /approval-policies` | policy `updatedAt` |
| `GET /approval-policies/:id/versions` | version `createdAt` |
| `GET /approval-requests` | request `updatedAt` |
| `GET /gl-accounts` | account `updatedAt` |
| `GET /companies/:companyID/fiscal-periods` | period `updatedAt` |
| `GET /companies/:companyID/gl-entries` | entry `updatedAt` |

#### Scenario: Recently edited first
- **WHEN** company "B" was created after company "A", "A" is then renamed, and a member calls `GET /companies`
- **THEN** "A" is listed before "B"

#### Scenario: Stable across pages
- **WHEN** a member reads every page of `GET /roles?per=1` while no role changes
- **THEN** each role appears exactly once

#### Scenario: Undeclared sort parameter rejected
- **WHEN** a member calls `GET /roles?sort=name`
- **THEN** the system responds `400` and names `sort`
