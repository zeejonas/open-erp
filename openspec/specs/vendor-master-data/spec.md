# vendor-master-data

## Purpose

Define organization vendors, their versioned bank accounts, and the writer evidence that later purchasing transactions rely on.

## Requirements

### Requirement: Organization vendor master
A vendor SHALL have a stable ID, organization, nonempty code and legal name, optional DBA name and tax identifier, an active flag, and separate flags allowing new purchasing transactions, bills and payments. Code SHALL be unique within the organization including inactive vendors. The active and allow flags SHALL default to true and be present in the create response. A blank tax identifier SHALL be rejected, and an explicit null SHALL clear it. Deactivation SHALL preserve the vendor, version history and references. Create and ordinary update SHALL return the applied vendor with 200 or the held approval request with 202.

#### Scenario: Create and retrieve
- **WHEN** a person creates a vendor with only a code and legal name
- **THEN** the response includes the stable ID and all four flags set to true, and a later read returns those values

#### Scenario: Inactive vendor remains available
- **WHEN** a vendor is deactivated and an authorized reader looks it up by ID
- **THEN** it is returned as inactive and its code remains reserved

#### Scenario: Tax change awaits a policy
- **WHEN** a field policy holds a tax identifier change
- **THEN** approval review shows the current and proposed values, and the vendor changes only upon successful application

### Requirement: Vendor and bank account collections
The vendor list SHALL follow list-endpoints, accept exact filters `code` and `active`, and order by vendor `updatedAt` descending then ID ascending. The bank-account list under a vendor SHALL follow list-endpoints, accept the exact filter `active`, and order by destination `updatedAt` descending then ID ascending. Both SHALL reject undeclared parameters including sort. Bank reads SHALL return only destinations that have had an applied version, with the current version ID, label, method, account number, routing code and active flag. An unfiltered list SHALL include inactive records.

#### Scenario: Pending replacement
- **WHEN** a destination has an approved version and a replacement is pending
- **THEN** the list and detail show the approved version, and the pending version does not affect the count

#### Scenario: Filtered vendor list
- **WHEN** an authorized caller lists inactive vendors
- **THEN** the page and total include only inactive vendors in the selected organization

### Requirement: Organization-wide versioned bank destinations
A vendor SHALL support multiple ACH or wire destinations with stable destination IDs. Creating a destination, changing it or retiring it SHALL always require a controlled change. A change or retirement SHALL name the expected current version ID and modify at least one field. Applying an approved change SHALL atomically record an immutable version and set the destination's effective version for every company of the organization. Retirement SHALL be permanent, end future use and retain historical version identity. Only an applied, active version SHALL be eligible for future payment selection.

#### Scenario: One approval covers two companies
- **WHEN** an authorized second person approves the first destination and all matching tracks are satisfied
- **THEN** companies East and West in the same organization can reference the same authorized destination version without a company-specific activation, and another organization cannot reference it

#### Scenario: Competing proposals
- **WHEN** two replacement requests name version A and the first activates B before the second applies
- **THEN** the second request ends failed with a safe stale-version reason, B remains current and earlier history remains addressable

#### Scenario: Withdraw, reject or lose authority
- **WHEN** a bank request is withdrawn, rejected or fails at application because its requester lost the grant
- **THEN** no version is recorded and the previously approved version remains current

#### Scenario: Independent destinations
- **WHEN** a vendor has approved ACH and wire destinations and retirement of the ACH destination applies
- **THEN** only the ACH destination becomes inactive and its prior approved version remains identifiable

### Requirement: Reproducible vendor writer evidence
Each applied vendor create, effective edit or bank mutation SHALL append a vendor version and attributed evidence in the same transaction. The evidence SHALL identify the proposal's human requester as writer for held changes and preserve the approval request ID and decision history separately. A version's effective writer set SHALL include the creator and authors of every still-effective vendor and bank destination field. An identical value SHALL retain its original authorship. The database SHALL protect applied versions and their evidence from updates and deletion.

#### Scenario: Unrelated edit
- **WHEN** Alice creates the vendor, Bob supplies an approved bank change and Cara later edits the DBA name
- **THEN** the current version identifies all three effective writers and the version before Cara's change still reproduces its original set

#### Scenario: No-op cannot erase authorship
- **WHEN** Cara resubmits Bob's unchanged setting
- **THEN** Bob remains the attributed author of that setting

#### Scenario: Label edit cannot erase the account author
- **WHEN** Bob's account number is active and Cara's approved change edits only the destination's label
- **THEN** Cara is the author of the label and Bob remains the author of the account number
