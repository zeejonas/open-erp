## ADDED Requirements

### Requirement: Vendor route permissions

The system SHALL check the following independent organization-level grants in the selected organization before reading a target or submitting a change. Every vendor mutation SHALL require the authenticated caller to be a person. Company permissions SHALL confer no vendor administration authority.

| Route | Permission |
|---|---|
| GET /vendors and /vendors/:vendorID | vendor:read |
| POST /vendors | vendor:create |
| PATCH /vendors/:vendorID | vendor:update |
| GET /vendors/:vendorID/bank-accounts and /vendors/:vendorID/bank-accounts/:accountID | vendor_bank_account:read |
| POST /vendors/:vendorID/bank-accounts | vendor_bank_account:create |
| PATCH /vendors/:vendorID/bank-accounts/:accountID | vendor_bank_account:update |

#### Scenario: Missing bank authority
- **WHEN** a member has vendor:update or a grant in another organization and proposes bank details without the bank grant here
- **THEN** the response is 403 and no request or vendor change exists

#### Scenario: Foreign resource
- **WHEN** an authorized bank reader names another organization's vendor or a destination belonging to a different vendor
- **THEN** the response is the same 404 as for a missing resource

#### Scenario: Integration attempts a vendor write
- **WHEN** a service principal with the catalog grant submits a vendor mutation
- **THEN** the response is 403 and no writer evidence is attributed to a human
