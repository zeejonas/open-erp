# procurement-duty-rules

## Purpose

Define company segregation-of-duties rules for purchasing, the evidence of who performed each duty, and how the rules limit approval.

## Requirements

### Requirement: Company rule governance

Each company SHALL have independently configurable rules, each consisting of a set of at least two distinct supported duties. The supported duties in this change SHALL be vendor.write, po.write and po.approve. Before the first configured version the effective set SHALL be empty. Reading the company's rule configuration SHALL return one resource with its current version and effective rules. Replacing the whole set, including replacing it with the empty set, SHALL require an expected version, independent approval and a new immutable version upon application. Unknown duties and duplicate rules SHALL be rejected. Only rules for the PO's company SHALL apply to that PO.

#### Scenario: Govern first and subsequent versions
- **WHEN** the first rule set is proposed, or an administrator proposes removing the last rule
- **THEN** the existing set remains effective until another person holding the edit grant in this company approves

#### Scenario: Isolated configuration
- **WHEN** two companies use the same organization vendor but have different rules
- **THEN** each evaluates its orders using its own version and neither company needs another bank-account activation

### Requirement: Revision-specific duty evidence

The system SHALL record append-only document actions tied to the organization, source document, draft or issued revision, duty, actor and approval decision where applicable. It SHALL build one chain from a single PO revision and its pinned vendor version. Every person who authored that draft or adopted machine contributions SHALL count for po.write. Vendor writers SHALL come from the pinned vendor version. Each human approval decision SHALL count for po.approve. Merely submitting or applying a zero-stage issue SHALL NOT record an approval duty. Existing issued revisions SHALL preserve the actors, skipped duties and rule version used. The database SHALL reject changing or deleting issued evidence.

#### Scenario: Different authors on successive revisions
- **WHEN** Alice wrote issue 1 and Bob alone drafts amendment 2
- **THEN** Bob is the PO writer for revision 2 and Alice's earlier PO authorship alone does not prevent her approving it

#### Scenario: Changes by more than one person
- **WHEN** two people both edit the same working draft
- **THEN** both count as writers for that candidate even after later replacements and until that draft is discarded

### Requirement: Evaluate the prospective human action

For each rule the system SHALL remove duties explicitly skipped for this chain, keep pending duties, and ignore a rule with fewer than two duties remaining. It SHALL refuse a prospective action if the action would give any one person every remaining duty. At submission, each decision, and final application it SHALL evaluate under a consistent lock order against the then-effective company rules. Each accepted decision and the final issue SHALL record the governing rule version, including the initial empty state. Before issue it SHALL also recheck previously accepted decisions against current rules. No override SHALL bypass this check.

#### Scenario: Drafter did not submit
- **WHEN** Alice drafted, Bob submitted, Cara is another eligible approver and the company separates po.write and po.approve
- **THEN** Alice's attempt returns 403 without a decision, the request is absent from her awaiting-me list, Bob cannot approve his request, and Cara can approve it

#### Scenario: Skipped and pending duties differ
- **WHEN** a rule contains vendor.write, po.write and po.approve and one person performed both writes
- **THEN** pending approval permits a different person to sign, but if all policies skip approval the remaining two-duty conflict blocks issue

#### Scenario: Zero-stage writer pair
- **WHEN** the only rule separates po.write and po.approve and the matching policy has zero stages
- **THEN** the rule has only one applicable duty and the order can issue with no human approval action

#### Scenario: Rule changes during a held request
- **WHEN** a newly approved rule conflicts with someone who already approved a pending issue
- **THEN** final application fails and no revision is issued under an invalid set of actions

### Requirement: Human attribution and feasible approvals

An integration SHALL be allowed to draft with the company write grant. Only a person SHALL submit issue or approve it. To submit a machine-edited draft the person SHALL explicitly adopt that exact edit as a PO writer. No caller-supplied actor or service-account owner SHALL supply that attribution. A draft identified as an imported open order SHALL retain its source and require a real human approval before its first local issue. A request covered solely by zero-stage policies SHALL be refused for an import. Incomplete imported history SHALL remain marked unknown and SHALL NOT be counted as a skipped duty or attributed to a fictitious person.

At submission the system SHALL require a feasible human assignment across all required tracks and stages with the actual requester, writer set, stage groups and company rules. Existing slot and track reuse constraints SHALL apply. If none exists it SHALL return 409 identifying the unsatisfied stage or rule and create no request or issued evidence. A user SHALL be able to discard the draft and start a new one while its history is retained.

#### Scenario: Two-person staffing
- **WHEN** Alice and Bob are the only possible approvers, Alice drafts and Bob submits under a writer/approver rule
- **THEN** submission returns 409, while Alice submitting her own draft leaves Bob eligible

#### Scenario: Service principal in two approval slots
- **WHEN** an approval stage needs two people and its group contains only one person and a service account
- **THEN** the account cannot count toward policy feasibility or a decision, even when that person operates the account

#### Scenario: Machine draft changes after adoption
- **WHEN** a person submits an adopted draft and an integration edits it before approval
- **THEN** the held request cannot apply and a later submission needs adoption of the new edit
