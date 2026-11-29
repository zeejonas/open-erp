## 1. Drafts, lines and history

- [x] 1.1 Integrate the implemented vendor-version reference from add-vendor-master-data. Add PO, draft, stable line and issued snapshot storage. Test tenant/company/PO composite references and database immutability of issued snapshots.
- [x] 1.2 Implement date, currency, account, line basis, unit and decimal validation. Exercise the documented rounding example, amount ceilings, company minor units, overflow and rejected client totals.
- [x] 1.3 Add company grants and draft create/replace/discard operations with expected edit numbers. Test two simultaneous writers, foreign references, discarded history and reopen-as-amendment on an existing issue.
- [x] 1.4 Add company list/detail, current draft and paged issued revision reads. Test filtered totals, ordering, company isolation and visibility of an open order during an amendment.

## 2. Duty rules and attribution

- [x] 2.1 Add rule versions and append-only document actions with indexed vendor/PO revision references. Test immutable evidence, actor carry-forward within a draft and independent writer sets across issued revisions.
- [x] 2.2 Add company rule read and controlled replacement routes, including empty and first versions. Extend second-person grant resolution and feasibility to the target company. Test a wrong-company approver, stale replacement, a concurrent rule change and both override paths.
- [x] 2.3 Implement the per-chain duty check and integrate the prospective actor. Test two- and three-duty sets, pending versus skipped approval, a proposed vendor writer conflict and unrelated orders sharing a vendor.
- [x] 2.4 Add machine-edit attribution, exact-edit adoption and imported provenance. Test that a person adopts the current edit, a later edit invalidates it, and an imported open order cannot issue solely through a zero-stage policy.

## 3. Transition and approvals

- [x] 3.1 Add purchase_order:issue as a required company permission, implement companyContext and route authorization, and extend policy versioning/matching with containsTwoWay. Test old definitions, invalid permissions or types, mixed orders and overlapping policies.
- [x] 3.2 Apply PO human eligibility to policy validation, concrete staffing, decision recording and awaiting-me. Test Alice drafts/Bob submits/Cara approves, an unstaffable two-person draft, multi-stage slot assignment, and a person plus a service principal.
- [x] 3.3 Wire submitTransition to the audited transaction with the pinned draft, vendor evidence, current rules and calculated amount. Drive all transition-controls evaluation and evidence scenarios through the issue route, including access loss, policy gaps, zero-stage evidence and atomic rollback.
- [x] 3.4 Assign the PO number and next revision on successful application. Race edits, issue retries and concurrent approvals. Verify a single immutable issue, rule and policy references, no GL entry and a failed stale request.
- [x] 3.5 Apply the same approval path to amendments and short-close. Test an open order with a held amendment, a purchasing hold during close, close reason, retention of historical terms, and quantity/amount floors using consumption fixtures.
- [x] 3.6 Exercise concurrent vendor edits and rule changes during staged decisions and final application. Verify live rechecks, retained failed-request evidence and a lock order that completes both transactions.

## 4. Contract and database verification

- [x] 4.1 Extend generated OpenAPI operations, approval catalog and permission coverage. Verify direct, held and error response types, draft and historical line contracts, and visibility of the PO-specific policy condition.
- [x] 4.2 Inspect the indexed single-revision query with EXPLAIN ANALYZE on a synthetic PostgreSQL dataset comparable to the design experiment. Check the retrieved actor sets and plan with a heavily reused vendor.
- [x] 4.3 Run fresh migration/revert, audit coverage, PO and approval HTTP tests and ledger regressions. Verify the original service-account workflows and pre-existing policy definitions still pass.
