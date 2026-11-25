## MODIFIED Requirements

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

## ADDED Requirements

### Requirement: Controlled company duty-rule changes

Replacing a company's duty rule set SHALL be a controlled change even for its first version or an empty replacement. Both the requester and independent reviewer SHALL be authenticated people holding the active company-level edit grant at the named company. The system SHALL serialize governance with issue and decision checks. Both API and operator override SHALL refuse this change.

#### Scenario: Grant in wrong company
- **WHEN** another person has the rule edit grant only in company West and is the sole proposed second person for a change in East
- **THEN** submission returns 409, no request is created and East's active version is unchanged

#### Scenario: Two replacements share a base
- **WHEN** two held replacements name the same current rule version and both receive final approval
- **THEN** at most one becomes effective and the stale request fails without overwriting it
