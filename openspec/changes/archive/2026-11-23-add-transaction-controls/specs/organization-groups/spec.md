## MODIFIED Requirements

### Requirement: Group roles
Members with `group_role:create` SHALL be able to attach a role from their organization to a group, and members with `group_role:delete` SHALL be able to detach it by soft delete with `deleted_by`. A group SHALL be able to hold both organization-level and company-level roles. Attaching a role from another organization SHALL be rejected. Duplicate active attachments SHALL be rejected.

#### Scenario: Attach role
- **WHEN** a member with `group_role:create` attaches "Organization Viewer" to a group
- **THEN** every active member of the group holds the role's permissions on their next request

#### Scenario: Mixed levels
- **WHEN** a group already holds an organization-level role and a company-level role is attached and approved by a second person, as transaction-controls defines
- **THEN** the attachment is created

#### Scenario: Role from another organization
- **WHEN** the role belongs to another organization
- **THEN** the system responds `400 Bad Request` and nothing is created

#### Scenario: Duplicate role
- **WHEN** the group already holds the role
- **THEN** the system responds `409 Conflict`

#### Scenario: Detach role
- **WHEN** a member with `group_role:delete` detaches a role from a group
- **THEN** the attachment is soft-deleted with `deleted_by` set, and members lose its permissions on their next request

### Requirement: Company eligibility
Members with `group_company:create` SHALL be able to make a group eligible at a company in their organization, and members with `group_company:delete` SHALL be able to remove that eligibility by soft delete with `deleted_by`. Eligibility SHALL be the grant: a group's company-level roles SHALL apply at exactly its eligible companies, with no further assignment. A group's organization-level roles SHALL apply organization-wide regardless of eligibility. No group SHALL be eligible at a company unless eligibility was explicitly created, including at newly created companies. Deleting a company SHALL soft-delete every eligibility at that company with `deleted_by`, in the same transaction as the company. Company-level permissions SHALL be enforced as the transaction-controls capability defines.

#### Scenario: Add eligibility
- **WHEN** a member with `group_company:create` makes "AP Clerks" eligible at Acme East
- **THEN** the eligibility is created with `created_by` set

#### Scenario: New company
- **WHEN** a company is created
- **THEN** no group is eligible at it

#### Scenario: Company from another organization
- **WHEN** the company belongs to another organization or is deleted
- **THEN** the system responds `400 Bad Request` and nothing is created

#### Scenario: Duplicate eligibility
- **WHEN** the group is already eligible at the company
- **THEN** the system responds `409 Conflict`

#### Scenario: Deleted company
- **WHEN** a member with `company:delete` deletes a company where groups are eligible
- **THEN** each of those eligibilities is soft-deleted with `deleted_by` set, and no group lists the company

#### Scenario: Removing eligibility keeps organization-level access
- **WHEN** a group holding "Organization Viewer" has its only eligible company removed
- **THEN** its members still hold the Organization Viewer permissions

#### Scenario: Removing eligibility removes company-level access
- **WHEN** a group's eligibility at Acme East is removed
- **THEN** its members lose the group's company-level permissions there on their next request and keep them at its other eligible companies
