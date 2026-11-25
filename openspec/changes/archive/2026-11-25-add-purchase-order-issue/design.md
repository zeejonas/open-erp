## Context

Vendor master data supplies an immutable organization-level vendor version and its human writers. The ledger proves that the transition service can pin a draft edit, evaluate policy bands, apply under a row lock, and retain approval evidence. Purchasing also allows several writers and a separate submitter. [Ledger approval tests](../../../../Tests/open-erpTests/LedgerEntryHTTPTests.swift)

## Goals / Non-Goals

Issue a reproducible purchasing commitment, enforce company policy and segregation of duties, and give future receiving and matching stable references. Financial posting, fulfillment workflows and a general-purpose rule language are deferred.

## Decisions

### One working draft and a chain of issued revisions

A PO owns its company, vendor, permanent number once issued, current issued revision and at most one working draft. A new draft or amendment has its own ID and edit counter. Initialize an amendment from the current issue. Replacement, submission and application check the expected draft ID, edit and base issue under the PO lock. Reuse the ledger's exact calendar date and decimal handling. Issuing atomically assigns the next revision, freezes the lines, attaches the approval request, records duty evidence and changes the current pointer. An issued revision and its lines reject update and delete at the database. [Fluent transactions](https://docs.vapor.codes/fluent/transaction/) · [Fluent schema](https://docs.vapor.codes/fluent/schema/)

Keep a stable line ID across revisions, with a separate key for each snapshot. Composite references constrain the organization, company, order and revision. Quantity lines retain their unit. An amount-based service carries a fee ceiling in document currency. Calculate extensions and round once per line to company minor units, with ties away from zero, then add tax and freight and sum the lines. For a USD line of 3 units at 0.335, the extension is 1.01. The amount for issue or amendment is the full revised commitment including charges. Short-close goes through the same issue action with a reason and the current issued total for routing. It preserves original quantities and amounts and closes the remaining commitment. [FluentKit schema builder](https://api.vapor.codes/fluentkit/) · [Company currency and calendar dates](../../../specs/general-ledger/spec.md)

The receipt and bill changes will lock the same PO before consuming a stable line. They must refuse amendments that remove a consumed line, change the basis or unit of consumption, or reduce its quantity or fee ceiling below either net received or net billed. In Change 3 there are no posted receipt or bill rows. Exercise these rules with concrete consumption fixtures and add the real readers when those capabilities land. Keep the exact old price and revision available for matching.

### Keep policy amounts and duty rules separate

Add `containsTwoWay` as an optional Boolean on PO issue policies. Omitted matches either kind of PO, including old serialized definitions. A populated condition compares against the server's line snapshot. Combine it with existing scope and amount tests. Every matching version still produces its own track. A zero-stage rule can issue a two-way PO when that is what the company configured. A policy requiring a reviewer on mixed orders can coexist with a general zero-stage policy. [Transition evaluator](../../../../Sources/open-erp/Approval/Transitions.swift)

Store the company's duty rules as immutable versions of a set of sets, with a single current pointer. The empty initial state carries no additional restrictions. The first configured version and every replacement, including clearing all rules, require a second person with the edit grant at that company. Read the effective rules at submission, at each approval and at final application, and retain the rule version used for each accepted decision and issue. If a newer rule disqualifies an earlier approver, a held request cannot issue. Existing issued orders keep their original evidence. [Controlled changes](../../../../Sources/open-erp/Approval/ControlledChanges.swift) · [Fluent transactions](https://docs.vapor.codes/fluent/transaction/)

### Attribute actions before evaluating them

Record each human contributor to the current draft and the service principal on machine edits. A person submitting the exact machine-edited draft explicitly adopts it and counts as a writer. An edit invalidates that adoption. A human submitter of someone else's entirely human-authored draft counts as the requester. Only actual human decisions contribute `po.approve`, once per person for the revision even if that decision satisfies several tracks. An amendment starts its own writer set. The vendor version and its contributors come from the vendor proposal. A change to the vendor version while issue is held requires fresh submission against the new evidence.

For each rule, remove only duties explicitly skipped by the workflow. Pending approval stays in the rule. If at least two duties remain and one person has performed every remaining duty, refuse the action. Evaluate the prospective decision before recording it. Use the same eligibility predicate for the approval inbox and decision route. At submission also check whether the real requester, writers, policy slots and company rules leave a feasible assignment of people across all stages, respecting one decision per person per track. A company can recover from an unstaffable draft by changing staffing or discarding the draft and starting another with its own recorded history. [Approval eligibility](../../../../Sources/open-erp/Approval/ApprovalService.swift) · [Slot assignment](../../../../Sources/open-erp/Approval/SlotAssignment.swift)

### Lock and query one chain

Decision paths take the existing approval-request lock first. Then acquire any needed organization, company, vendor and PO locks in that order, and reread the company rule pointer, vendor and draft. Draft edits and new submissions use the same document order and invalidate earlier requests through revision checks, without locking those requests while holding the PO. Use the transaction database handle for the evidence, approval and issue writes. An index beginning with organization, document and exact revision bounds the writer lookup. [Fluent transactions](https://docs.vapor.codes/fluent/transaction/) · [PostgreSQL locking](https://www.postgresql.org/docs/18/explicit-locking.html)

An exploratory PostgreSQL 18 experiment used 100,000 synthetic POs, three revisions each and 902,000 duty rows. The plan fetched three PO writers and two vendor writers for one pinned chain using indexes. A prospective drafter approval conflicted and an uninvolved person passed. The experiment covered a single decision with pinned contributor sets. The implementation still needs database races and plan checks with its actual schema. [PostgreSQL EXPLAIN](https://www.postgresql.org/docs/18/using-explain.html)

### Alternatives considered

- Creator-only submission would exclude purchasing teams that separate drafting and submission.
- Using the last editor would discard earlier authors who contributed to the revision.
- Grouping by vendor across all orders would mix unrelated companies and revisions.
- A separate permission per matching mode would give a mixed order two competing issue paths.

## Risks / Trade-offs

- Both people in a two-person team can edit a draft and leave nobody eligible. Return a conflict identifying the unmet stage or duty rule before creating a pending request.
- A service principal has no reliable human identity. Keep the original principal and the adopting person as separate evidence and restrict issue decisions to people.
- An imported order can lack trustworthy writer history. Keep its source explicit and require a human review before its first local issue.

## Migration Plan

Apply vendor master data first. Create PO, line, draft/revision, rule-version and action storage under the pre-release policy. Extend the owning policy migration and decoder for the nullable condition. Exercise migrate and revert on a fresh database, including tenant constraints and audit coverage. The pre-release rollback path is a development rebuild. [Fluent migrations](https://docs.vapor.codes/fluent/migration/)
