## MODIFIED Requirements

### Requirement: Sensitive values excluded
Stored old and new values SHALL exclude `organization_invitations.token_hash`, `users.auth_subject`, `revoked_access_tokens.fingerprint`, `business_events.payload`, `webhook_subscription_revisions.secret_ciphertext`, `approval_requests.change`, `vendors.tax_id`, `vendor_versions.fields`, `vendor_bank_versions.account_number`, and `vendor_bank_versions.routing_code`. Changed fields SHALL still name an excluded column when it changes. Revocation events SHALL have a null record ID.

#### Scenario: Invitation token hash excluded
- **WHEN** an invitation is reissued
- **THEN** its audit values do not contain a token hash

#### Scenario: Excluded change is visible
- **WHEN** a user's `auth_subject` changes
- **THEN** changed fields include `auth_subject` and neither value is stored

#### Scenario: Revocation fingerprint excluded
- **WHEN** a token is revoked
- **THEN** the event has a null record ID and its values do not contain the fingerprint

#### Scenario: Webhook secret excluded
- **WHEN** a subscription revision is created with an encrypted signing secret
- **THEN** audit rows name that changed column but store neither ciphertext nor plaintext secret

#### Scenario: Business body not duplicated into audit
- **WHEN** a business event is inserted
- **THEN** its audit row retains event ID, tenant, type and digest but not its payload, and payload inspection still requires its dedicated permission

#### Scenario: Submitted bank or tax value passes through approval
- **WHEN** a vendor bank or tax change is submitted and later applied, rejected, withdrawn or failed
- **THEN** the audit trail identifies the changed columns and actors without the values, and the approval request retains the proposed change
