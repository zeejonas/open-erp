# transaction-controls

## Purpose

Company-scoped authorization, company access review, second-person approval of control changes, and the policy rules every financial transition follows.
## Requirements
### Requirement: Company-level enforcement
A user SHALL hold a company-level permission at a company only if their active membership belongs, through an active group membership, to an active group in that organization that holds an active attachment to an active company-level role whose permissions include it, and that group has active eligibility at that active company. An organization-level role SHALL NOT grant a company-level permission. A route that requires a company-level permission SHALL respond `403 Forbidden` when the caller does not hold it at the named company, including when the company does not exist, is deleted, or belongs to another organization.

#### Scenario: Granted at an eligible company
- **WHEN** a member's group holds a company-level role with `company_access:read` and is eligible at Acme East, and the member calls `GET /companies/:companyID/access` for Acme East
- **THEN** the system responds `200 OK`

#### Scenario: Not eligible at another company
- **WHEN** the same member calls the route for Acme West, where the group is not eligible
- **THEN** the system responds `403 Forbidden`

#### Scenario: Role and eligibility in different groups
- **WHEN** a member belongs to one group that holds the role with no eligible company, and to another group that is eligible at Acme East without the role
- **THEN** the system responds `403 Forbidden` for Acme East

#### Scenario: Organization administrator
- **WHEN** a member holding every organization-level permission and no company-level role calls the route
- **THEN** the system responds `403 Forbidden`

#### Scenario: Company in another organization
- **WHEN** a member names a company of another organization, or a company that does not exist
- **THEN** the system responds `403 Forbidden` in both cases with the same body

### Requirement: Company access review
The system SHALL expose `GET /companies/:companyID/access`, requiring `company_access:read` at that company. It SHALL list each active member of the organization, person or service account, who holds at least one company-level permission at the company, with the user ID, kind, company-level permissions there, and the IDs of the groups that grant them. It SHALL use the standard paged envelope, accept only `page`, `per`, and the exact filter `permission`, and order by membership `createdAt` descending, then membership ID ascending. An unknown or organization-level `permission` value SHALL respond `400 Bad Request`.

#### Scenario: Review a company
- **WHEN** two groups grant company-level permissions at Acme East and a member with `company_access:read` there calls the route
- **THEN** each member of those groups appears once, with the union of their permissions and the granting groups

#### Scenario: Filter by permission
- **WHEN** the caller sends `permission=company_access:read`
- **THEN** only members holding that permission at the company are listed and counted in `total`

#### Scenario: Members without access are omitted
- **WHEN** a member holds only organization-level permissions
- **THEN** they are not listed

#### Scenario: Unknown filter value
- **WHEN** the caller sends `permission=company:read`
- **THEN** the system responds `400 Bad Request` and names `permission`

#### Scenario: Without permission
- **WHEN** a member without `company_access:read` at the company calls the route
- **THEN** the system responds `403 Forbidden`

#### Scenario: Another organization's members
- **WHEN** a user holds company-level permissions in organizations A and B, and a company of A is reviewed
- **THEN** only permissions granted in A are listed

### Requirement: Controlled changes
A group SHALL be controlled when it holds an active company-level role or is named by an active policy on a `required` permission. These writes SHALL be controlled changes:

- adding or removing a member, role, or eligible company of a controlled group, and inviting a person into one
- attaching a company-level role to any group
- updating a company-level role
- changing the subject, owner, or enabled state of a service account that belongs to a controlled group through `PATCH /service-accounts/:id`
- creating, updating, or deleting an approval policy on a `required` permission

A controlled change SHALL NOT apply when submitted, whether or not any policy matches it. Removing a member from the organization, disabling a service account through the emergency route, and deleting a service account, group, or company SHALL NOT be controlled changes. The system SHALL decide whether a write is controlled under a lock that serializes it with every other write that could change the answer.

#### Scenario: Administrator adds an approver
- **WHEN** a group is controlled, no policy covers `group_member:create`, and a member with that permission adds a user to it
- **THEN** the system responds `202` with a pending request and the user is not a member of the group

#### Scenario: Attaching a company-level role
- **WHEN** a member attaches a company-level role to a group that holds none
- **THEN** the system responds `202` and the group holds no new role

#### Scenario: Ordinary group is unaffected
- **WHEN** a member adds a user to a group that is not controlled and no policy matches
- **THEN** the change applies immediately

#### Scenario: Offboarding is immediate
- **WHEN** a member with `organization_user:delete` removes a person who belongs to a controlled group, and no policy becomes unsatisfiable
- **THEN** the removal applies immediately

#### Scenario: Two harmless changes at once
- **WHEN** adding a member to an ordinary group and the final approval that attaches a company-level role to it run at the same time
- **THEN** either the member is added first and the attachment applies afterward, or the addition is held as a controlled change

#### Scenario: Group became controlled while a change was held
- **WHEN** a held group member addition without a second-person track receives its final approval after the group became controlled
- **THEN** the request is `failed` with its reason and the user is not a member of the group

#### Scenario: Missing permission
- **WHEN** a member without `group_member:create` adds a user to a controlled group
- **THEN** the system responds `403 Forbidden` and no request is created

#### Scenario: Group in another organization
- **WHEN** a member of organization B adds a user to a controlled group of organization A
- **THEN** the system responds `404 Not Found` and no request is created

### Requirement: Second person
A request for a controlled change SHALL have one second-person track in addition to its policy tracks. An active member SHALL be eligible in it when they are a person, hold the request's permission, are neither the requester nor linked to the requester, and have not already approved in it. Eligibility SHALL be evaluated at decision time. One approval SHALL complete the track, and one approval SHALL also count in every policy track where the approver is eligible. The decision SHALL record the groups that granted the permission. When no eligible second person exists at submission, the system SHALL respond `409 Conflict` and create nothing.

#### Scenario: Second administrator approves
- **WHEN** another person holding `group_member:create` approves a held addition to a controlled group and no policy matched
- **THEN** the addition applies, attributed to the requester, and the decision records the approver and the groups that granted the permission

#### Scenario: Requester approves
- **WHEN** the requester approves their own controlled change
- **THEN** the system responds `403 Forbidden` and no decision is recorded

#### Scenario: Service account approves
- **WHEN** a service account holding the request's permission approves in a second-person track
- **THEN** the system responds `403 Forbidden` and no decision is recorded

#### Scenario: Policy also matches
- **WHEN** a policy covers `group_member:create` and its approver, who lacks `group_member:create`, approves a controlled addition
- **THEN** the policy track is approved and the request stays pending until a second person approves

#### Scenario: Only one person holds the permission
- **WHEN** the only person holding `group_role:create` attaches a company-level role to a group
- **THEN** the system responds `409 Conflict`, and no request or attachment exists

#### Scenario: Second person lost the permission
- **WHEN** a member loses the request's permission after submission and then approves
- **THEN** the system responds `403 Forbidden`

#### Scenario: Request from another organization
- **WHEN** a person holding the same permission in organization B approves a controlled change of organization A
- **THEN** the system responds `404 Not Found`

### Requirement: Transition evaluation
A transition SHALL be evaluated with its permission, company, amount, and currency. The amount SHALL be zero or greater, and a transition of a document with a negative total SHALL use the total's magnitude. An active policy SHALL match when its permission equals the transition's, it names no company or the transition's company, and it names no currency or it names the transition's currency and the amount is at least its minimum and less than its maximum, where an absent bound does not limit. For `purchase_order:issue`, a populated `containsTwoWay` condition SHALL also equal whether the pinned draft has at least one two-way line. The transition SHALL derive this value from the draft. Every matching policy SHALL apply. When no policy matches, the transition SHALL be rejected. When every matching policy has no stages, the transition SHALL be allowed. Otherwise it SHALL be held until every track with stages is approved.

#### Scenario: No matching policy
- **WHEN** a transition's amount falls in a gap between two policies' ranges
- **THEN** it is rejected

#### Scenario: Range boundaries
- **WHEN** one policy covers `USD` below `1000` and another covers `USD` from `1000`, and a transition is for exactly `1000.0000` USD
- **THEN** only the second policy matches

#### Scenario: Other currency
- **WHEN** every policy names `USD` and a transition is in `EUR`
- **THEN** it is rejected

#### Scenario: Zero-approval tier
- **WHEN** the only matching policy has no stages
- **THEN** the transition is allowed

#### Scenario: Zero-approval tier does not loosen another policy
- **WHEN** a zero-stage organization-wide policy and a one-stage policy scoped to the transition's company both match
- **THEN** the transition is held for the one-stage policy

#### Scenario: Another company's policy
- **WHEN** the only policy on the permission names a different company
- **THEN** the transition is rejected

#### Scenario: Another organization's policy
- **WHEN** organization A has a matching policy and a transition of organization B has none
- **THEN** the transition of B is rejected

#### Scenario: A mixed order triggers additional review
- **WHEN** a general zero-stage policy and a staged containsTwoWay=true policy both otherwise cover a PO with one two-way and one three-way line
- **THEN** both policies match and issue waits for the staged policy

#### Scenario: Three-way-only policy
- **WHEN** the only policy otherwise covering a mixed PO requires containsTwoWay=false
- **THEN** the transition is rejected

### Requirement: Transition evidence
The system SHALL respond `409 Conflict` to a rejected transition and SHALL write nothing. An allowed transition SHALL create an approval request with status `applied` and one approved track per matching policy version, in the same transaction as the transition. A held transition SHALL create a pending request whose zero-stage tracks are already approved. Before a held transition applies, the system SHALL recheck that the requester holds the permission at the transition's company.

#### Scenario: Allowed without approval
- **WHEN** a transition is allowed by a zero-stage policy at version 3
- **THEN** its request is `applied`, has no decisions, and its track references version 3

#### Scenario: Requester lost company access
- **WHEN** the requester's group loses eligibility at the company before the final approval
- **THEN** the request is `failed` and the transition does not apply

#### Scenario: Transition fails
- **WHEN** an allowed transition cannot be applied
- **THEN** neither the transition nor its approval request is persisted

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

### Requirement: Controlled company duty-rule changes

Replacing a company's duty rule set SHALL be a controlled change even for its first version or an empty replacement. Both the requester and independent reviewer SHALL be authenticated people holding the active company-level edit grant at the named company. The system SHALL serialize governance with issue and decision checks. Both API and operator override SHALL refuse this change.

#### Scenario: Grant in wrong company
- **WHEN** another person has the rule edit grant only in company West and is the sole proposed second person for a change in East
- **THEN** submission returns 409, no request is created and East's active version is unchanged

#### Scenario: Two replacements share a base
- **WHEN** two held replacements name the same current rule version and both receive final approval
- **THEN** at most one becomes effective and the stale request fails without overwriting it
