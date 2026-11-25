## 1. Vendor identity and history

- [x] 1.1 Add tenant-scoped vendor identity and version storage, the active and allow defaults, and unique code. Test immediate DTO access, duplicate codes, tenant isolation and historical reads after deactivation.
- [x] 1.2 Add attributed immutable vendor versions and effective writer evidence. Test create, a multi-author edit, an identical-value update and database rejection of edits to past evidence.
- [x] 1.3 Register organization vendor grants, DTOs and create, patch, detail and paged list routes. Test direct versus policy-held outcomes, person-only writes, tenant isolation, exact filters, stable order and filtered totals.

## 2. Tax identifiers and bank accounts

- [x] 2.1 Add the tax identifier as a vendor field with field-based approval. Test set, replace, clear, stale approval and blank input.
- [x] 2.2 Create immutable bank versions and the destinations that point to them. Redact tax and bank values and proposed changes from audit capture. Test that audit values omit them and still name the changed field.
- [x] 2.3 Add bank DTOs and list/detail routes. Test retired entries, withheld pending values, paging, bank-read denial and a foreign vendor ID.

## 3. Organization-wide authorization

- [x] 3.1 Implement controlled create, replace and retire operations, catalog fields and ProposedChange payloads. Test the first account, missing second person, requester exclusion, additional policy tracks, and refusal of overrides.
- [x] 3.2 Activate only the expected version inside the audited approval transaction. Race competing replacements and final approvals. Verify withdrawal, rejection and loss of permission leave the prior destination usable.
- [x] 3.3 Verify that the approver sees each changed bank value, that another tenant and a sibling vendor cannot resolve the destination, and that writer evidence changes only for edited fields.
- [x] 3.4 Use synthetic identifying values to inspect audit snapshots, approval events and captured logs across pending and terminal paths.

## 4. Contract and schema verification

- [x] 4.1 Publish the vendor operations, DTOs, approval responses and problem responses through route-derived OpenAPI. Check the generated contract and permission coverage tests.
- [x] 4.2 Run migrate/revert and audit coverage against PostgreSQL, then run the vendor, approval and shared contract suites. Record the implemented vendor-version reference consumed by the dependent PO change.
