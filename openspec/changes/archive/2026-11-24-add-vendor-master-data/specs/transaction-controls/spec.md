## ADDED Requirements

### Requirement: Controlled vendor bank changes

Every bank creation, change and retirement SHALL add the existing second-person track to any organization policy tracks. Eligibility SHALL require another active person holding the request's bank permission in the selected organization. Submission SHALL return 202 and preserve the active version, or 409 with no request if no second person is eligible. Neither operator nor API override SHALL apply the change.

#### Scenario: First bank account without a policy
- **WHEN** a person proposes the organization's first vendor bank destination and a second eligible person exists
- **THEN** the response is 202, there is no effective destination yet, and the requester cannot approve it

#### Scenario: Missing second person
- **WHEN** no other eligible person holds the mutation permission in the selected organization
- **THEN** the response is 409 even if an administrator of another organization holds the grant

#### Scenario: Policy approval alone
- **WHEN** a policy approver who lacks the bank mutation grant approves a held bank change
- **THEN** the second-person track stays pending and an override cannot activate it
