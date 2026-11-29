# purchase-orders

## Purpose

Define company purchase orders: drafting, line terms, issuing a pinned revision, amendment, short-close and reads.

## Requirements

### Requirement: Company purchase-order drafts

A PO SHALL belong to exactly one organization, company and vendor in that organization. Creation SHALL persist a draft and a server-assigned order ID. The input SHALL include the company's base currency, calendar dates and ordered lines. The vendor and company SHALL be fixed for the life of the order. At most one editable draft SHALL exist per order. A successful replacement by an authorized writer SHALL require the expected draft ID and edit number, advance that edit, and preserve the revision's previous human writers. Discarding a draft SHALL preserve its audit and duty history, invalidate its pending issue and leave any existing issue effective. A discarded initial order SHALL be terminal.

#### Scenario: Simultaneous edits
- **WHEN** two eligible users replace the same draft edit
- **THEN** one replacement succeeds, the other receives 409 and no successful contribution is lost

#### Scenario: Foreign vendor or account
- **WHEN** a writer names a vendor or GL account from a different organization
- **THEN** the reference is rejected like a missing reference and no draft or lines are persisted

### Requirement: Line terms and policy amount

Each line SHALL have a stable PO line ID, description, item type, active organization GL account, a match basis of quantity or amount, and a match policy of two_way or three_way, default three_way. Goods SHALL use quantity. Services SHALL support quantity with a unit and rate, or amount with a fixed fee ceiling. Quantity and unit price SHALL be positive decimal strings with up to four fractional digits. Amounts for fees, tax and freight SHALL be decimal strings in company minor units. Fee ceilings SHALL be positive and tax and freight nonnegative. Quantity lines SHALL declare a unit and amount lines SHALL omit quantity, rate and unit. Optional manufacturer, part number and vendor SKU SHALL be text. A client-supplied total SHALL be rejected. The server SHALL round each extension to minor units, ties away from zero, add line tax and freight, and sum line totals. It SHALL reject totals outside the transition amount range. A PO SHALL contain at least one line.

#### Scenario: Rounded goods and fixed fee
- **WHEN** a USD draft has 3 units at 0.335 plus 0.10 tax and a fixed-fee service of 50.00 with no charges
- **THEN** the line totals are 1.11 and 50.00 and the policy amount is 51.11

#### Scenario: Conflicting line semantics
- **WHEN** a goods line specifies amount matching, a quantity line omits its unit, or a fixed-fee line supplies both a fee and quantity
- **THEN** the system responds 400 naming the invalid input and persists no replacement

### Requirement: Issue a pinned revision

Issuing SHALL require purchase_order:issue at the order's company before any approval request is created. The route SHALL receive the expected draft ID and edit number and evaluate the full proposed total, base currency and server-derived two-way condition. For an ordinary issue, the company and vendor SHALL be active, the vendor SHALL permit new purchasing transactions and the accounts SHALL be eligible. Issue SHALL pin the base issue, vendor version, content and contributor evidence. Submission and final application SHALL check the preconditions under lock. All transaction-controls transition evaluation and evidence scenarios SHALL apply through this route. A covered zero-stage issue SHALL return 200 with its applied request and policy-version tracks. A held issue SHALL return 202 with its pending request. An uncovered or invalid issue SHALL return 409 and write nothing. A failed held application SHALL retain its failure and leave the order's current issue untouched.

On success the system SHALL create one immutable numbered issue carrying line snapshots, issue date, approval request and evidence. The first successful issue SHALL assign a company-unique PO number and revision 1, with later issues keeping the PO number and incrementing the revision by one. There SHALL be no GL posting. A retry, duplicate request or concurrent final decision SHALL never issue the same draft twice or consume two revision numbers.

#### Scenario: Policy boundaries and overlap
- **WHEN** a 1000.00 USD order matches a zero-stage general policy and a staged company policy whose lower bound is 1000.00
- **THEN** the response is 202 with both versioned tracks and the general track already approved

#### Scenario: Missing or mismatched policy
- **WHEN** the amount falls in a gap or the only policy is for another organization, company or currency
- **THEN** the response is 409 with no approval request, issued revision or journal entry

#### Scenario: Stale approval
- **WHEN** the draft is edited, the pinned vendor version changes, or the requester loses company authority while issue is held
- **THEN** final application fails with a reason and preserves any previously issued revision

#### Scenario: Atomic immediate issue
- **WHEN** applying a zero-stage issue fails after approval evaluation
- **THEN** the issue, duty actions and approval request roll back together

### Requirement: Amendments and short-close

An authorized writer SHALL be able to open an amendment from the current issue and either change terms or propose closing the remaining commitment with a nonempty reason. Short-close SHALL retain the issued terms, line IDs and outstanding obligations on goods or services already received, use the current issued total and match policies for routing, and require the same issue approval. It SHALL be allowed on an otherwise eligible open order whose vendor has since been put on purchasing hold or deactivated. Closed orders SHALL reject further amendments. Pending and discarded amendments SHALL leave the current issue effective.

A line snapshot SHALL remain referenceable by exact order, revision and stable line ID. Once a line has consumption, an amendment SHALL retain its ID, basis, unit and match policy and SHALL keep its commitment at or above both net received and net billed, in units or fee amount according to basis. A consumed line SHALL NOT be removed. Future receiving and billing operations SHALL share the PO lock and reference the issue they used.

#### Scenario: Partial consumption
- **WHEN** a line for 10 units has 6 net received and 4 billed
- **THEN** an amendment reducing it to 5 or removing it conflicts, a reduction to 6 can enter approval, and the original issue remains readable

#### Scenario: Amount-based floor
- **WHEN** 800.00 has been billed on a 1000.00 fixed fee
- **THEN** an amendment reducing the fee to 750.00 conflicts even if no receipt exists

#### Scenario: Close with a pending obligation
- **WHEN** an approved short-close ends the unfulfilled remainder after a partial receipt
- **THEN** no further purchasing commitment is opened, earlier issued lines remain available for billing that receipt, and the closing reason is retained

### Requirement: Purchase-order reads

Company readers SHALL be able to retrieve a PO with its current issue and draft references, read the current draft and retrieve an individual historical issued revision including lines. The PO list SHALL follow list-endpoints, accept exact status (draft, open, closed, discarded) and vendorId filters, omit lines, and order by PO updatedAt descending then ID ascending. The issued revision list SHALL accept paging only, omit lines and order by revision createdAt descending then ID ascending. Both SHALL reject undeclared sort or filters. An open order with a pending amendment SHALL continue to appear open.

#### Scenario: Scoped order history
- **WHEN** a reader names a PO belonging to another company under a company where they hold the read grant
- **THEN** the response is 404 and neither historical revisions nor the draft is exposed

#### Scenario: Page amended orders
- **WHEN** a reader filters on an open order's vendor and pages through the results
- **THEN** the order appears once, the filtered total respects company scope and its history lists each issued revision once
