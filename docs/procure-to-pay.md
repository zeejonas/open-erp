# Procure-to-pay guide

A planning aid for the changes that take a purchase order through receipt, bill and payment. It records what is decided, what is only assumed, and what each change still has to settle.

**OpenSpec is the source of truth.** Where this guide and a spec disagree, the spec wins. When a change is archived, replace its section here with a link to its specs. Delete this file when the last change is archived.

## Status

```
1 transaction controls ─┐
       (done)           ├─▶ 3 vendor + PO ─▶ 4 receipt ─▶ 5 bill + match ─▶ 6 payment
2 ledger foundation ────┘
       (next)
```

| # | Change | Status | Depends on |
|---|---|---|---|
| 1 | Transaction controls | [Archived](../openspec/changes/archive/2026-11-23-add-transaction-controls/proposal.md) | |
| 2 | [Ledger foundation](#2-ledger-foundation) | **Next to explore** | |
| 3 | [Vendor and purchase order](#3-vendor-and-purchase-order) | Not started | 1, 2 |
| 4 | [Receipt](#4-receipt) | Not started | 3 |
| 5 | [Bill and match](#5-bill-and-match) | Not started | 4 |
| 6 | [Payment](#6-payment) | Not started | 5 |

## How to use this in a session

1. Start one change: `/openspec-explore` with "Read docs/procure-to-pay.md and explore change 2, ledger foundation".
2. Check that change's section against the code and the main specs. Earlier changes may have moved things.
3. Settle its open questions. Record decisions in the change's `design.md`, not here.
4. Draft that proposal only. A later proposal written early copies spec text that will change before it is built.
5. After archiving, update the status table and correct later sections if what was built differs.

Change 3 is the largest. Consider splitting it: vendor master data, the purchase order, then segregation of duties.

## Decisions

### Adopted

Adopted on 2026-11-23. Do not reopen without a reason.

| Topic | Decision | Why |
|---|---|---|
| Match policy | `two_way` or `three_way` per PO line, fixed at issue, default `three_way` | An empty receipt link could mean "not required" or "not received yet" |
| Failed match | Blocks posting | Nothing unverified reaches AP |
| Way out of a failed match | An approved exception pinned to the exact match result. The approver neither drafted nor submitted the bill, and a later edit voids it | Allows a real variance without loosening the rule |
| Accrual | Receipt posts received-not-billed; the bill clears it | Cutoff does not depend on a period-end estimate |
| Currency | Each company has a base currency. Documents store a code that must equal it. No conversion in v1 | Storing the code now avoids a later migration of meaning |
| PO changes | Immutable numbered revisions, each with its own approval. A match references the revision it used | A past match can be reproduced |
| No matching policy | The transition is rejected | Built in change 1 |
| Segregation of duties | [One rule type](#segregation-of-duties), configurable per company | Works for 2 people and 1,000 |
| Service account ownership | Will be removed. Do not extend it or build on it | Unnecessary |

### Assumed, never explicitly chosen

Confirm each in the change that uses it.

| Assumption | Confirm in |
|---|---|
| Drafts are real rows, and approvals gate transitions pinned to a document revision | 3 |
| One versioned tolerance per company, with a percentage and an amount; the stricter wins | 5 |
| Two-way bills blocked at period end are listed for a manual accrual | 5 |
| Payments apply to bill lines rather than whole bills | 6 |

## Lifecycle

The entries are the conventional ones implied by the decisions above. Change 2 should confirm them.

| Step | Transition | Debit | Credit |
|---|---|---|---|
| Issue PO | `purchase_order:issue` | none | none |
| Receive | receipt posting | expense, asset or inventory, at PO price | received-not-billed |
| Post three-way bill | `payable:post` | received-not-billed at PO price, plus any variance, tax and freight | AP |
| Post two-way bill | `payable:post` | expense or asset | AP |
| Post non-PO bill | `payable:post_non_po` | expense or asset | AP |
| Release payment | `payment:release` | AP | cash |
| Release unapplied payment | `payment:release_unapplied` | vendor advance | cash |

Apart from `purchase_order:issue`, names are working names. Every transition permission is company-level with approval mode `required`, so it is rejected until a policy covers it.

## Segregation of duties

> For each complete transaction chain, no person may perform every duty in a rule. Skipped duties do not count; pending duties do.

A rule is a set of duties. There are no toggles, rule language or team-size modes. Approval policies answer "how much sign-off does this need?"; these rules answer "which duties can't one person mix?".

**Duties:** `vendor.write`, `po.write`, `po.approve`, `receipt.post`, `bill.write`, `bill.approve`, `payment.prepare`, `payment.release`

**Evidence:** an append-only `document_actions` row holds the document, issued revision, duty and person.

**Check:** lock the chain's documents in a fixed order, build each complete chain, group duties by person, compare with the rules. It runs on issue, receive, approve, post, link (a match or payment application) and release.

| Rule of the design | Failure it prevents |
|---|---|
| An approval that policy did not require is *skipped* and drops out. A rule left with fewer than two duties does not apply | Recording the submitter as approver rejected every auto-approved PO |
| Each issued revision is evaluated alone; every drafter within it counts | Two people deadlocked when each wrote one revision |
| Creating a link is checked | A prepayment made before its bill passed both earlier checks |
| Each chain is checked alone | One payment run would join unrelated bills |
| Non-PO bills and unapplied payments are separate fail-closed transitions | Skipping a document skipped its rules |
| No manual journal entry to a control account | A journal could stand in for a bill or payment |
| Rule changes always need a second person, with no free first version and no emergency bypass. Change 1 does not cover them yet: extend `ProposedChange.isControlled` | One administrator could remove the control |

**Starting presets** (data, not modes):

| Preset | Rules | Minimum people |
|---|---|---|
| Two-person | PO writer/approver, bill writer/approver, prepare/release, bill writer/release, vendor/release | 2 |
| Standard | adds PO/receipt, receipt/bill and PO/bill | 3 |
| Large | any pairs; six fully separated duties need six people | 6 |

A demo computed the minimums, assuming anyone can hold any permission. It predates widening the vendor duty from bank changes to `vendor.write`, so rerun it. It also covered the first three failures and the two missing-document bypasses. Locking, chain queries and governance are design only.

**Open for change 3:**
- The adopted design recorded a service account's owner on each action, so a person could not split duties with their own integration. With ownership going away, decide how a service account counts. Simple starting point: only people perform approval and release duties.
- Change 1 deferred "one person counting twice, through their service account, in a multi-approval stage" to this work. Resolve it with the same answer.
- Vendors belong to the organization but rules belong to a company. Decide whose rules govern `vendor.write`.
- Imported open POs have no history. Mark them imported, not skipped, and require an approval.
- Check that current staff can satisfy the rules and the approval policies together, not only each alone.
- Cover drafts edited by both members of a two-person team: warn before the edit, or void and recreate.

**What rules cannot solve:** collusion, one person with two identities, orders split to stay under a limit (report on these), payments made outside the ERP (bank reconciliation), and absence in a two-person team (add a third approver).

## What change 1 provides

See [transaction-controls](../openspec/specs/transaction-controls/spec.md) and [approval-workflows](../openspec/specs/approval-workflows/spec.md). A document change adding a transition must:

1. Add the permission with level `company` in [Permission.swift](../Sources/open-erp/Auth/Permission.swift). Every catalog permission needs an enforcing route.
2. Give it `.required` in [ApprovalCatalog.swift](../Sources/open-erp/Approval/ApprovalCatalog.swift). The switch defaults to `.never`, which is **not** fail-closed for a new transition.
3. Enforce it on the route with `req.require(_:at:)`. `submitTransition` checks the requester's permission only when the change applies, so without the route check anyone could submit a held transition.
4. Add a `ProposedChange` case with a document revision check, so an edit after submission makes the approval stale. Return the document's company from `companyContext`; an empty one fails the permission check.
5. Call `submitTransition` inside the audited transaction. It rejects, allows or holds, and always leaves evidence unless rejected.
6. Pass the magnitude as the amount, zero or greater.

**The purchase order change must test transition evaluation and its evidence through its own HTTP route.** Change 1 could only use a stand-in permission.

**Limits to know:**
- Approvals exclude only the requester (and, for now, linked service accounts). If A drafts and B submits, A can approve. The segregation-of-duties check closes this.
- A second-person request or one on a `required` permission cannot be overridden by anyone.
- Policy amounts are decimal strings with at most 15 digits and 4 decimals, stored as `numeric(19,4)`. A gap between bands means rejection.

## Existing models

`Models/Core` and `Models/Procurement` are a first pass. They have no migrations, routes, permissions, events or tests, so they can be reshaped in place.

```
Vendor ──▶ PO ─────▶ POLine ◀────── ReceiptLine ◀── Receipt
                       ▲                 ▲
                       │ required        │ optional
                       └──── MATCH ──────┘
                               │
            Payable ──▶ PayableLine ◀── application ◀── PaymentLine ◀── Payment

            GLEntry ──▶ GLEntryLine      (connected to nothing above)
```

**Keep:** the line-level match table, insert-and-remove matches, payment applications, void or reverse instead of edit, `GLEntry.reverses`, and quantities derived by summing.

**Change:**

| Model | Conflict | Change |
|---|---|---|
| All documents | Nothing stops a posted row being edited; the runtime role may update and delete | 2 |
| All documents | No currency and no link to a GL entry | 2 onward |
| `Payable`, `PurchaseReceipt` | No posting date; `Payment` has a payment date only | 2 onward |
| `GLEntry` | No source document | 2 |
| `GLAccount` | No control account marker | 2 |
| `GLEntryLine` | "Debit or credit, never both" and "must balance" are comments only | 2 |
| `GLAccount`, `Vendor` | Soft delete breaks eager loads of old documents; use an `active` flag | 2, 3 |
| `Department`, `Location`, `Project` | Every line refers to them, and none has a migration | 2 |
| `Vendor` | `init` never sets the three `allow_*` flags or `credit_limit`; reading them before a refetch crashes | 3 |
| `Vendor` | Bank details are a comment; `tax_id` would enter the append-only audit log, whose retention is indefinite | 3 |
| `Vendor` | `credit_limit` has no currency | 3 |
| `PurchaseOrder`, `PurchaseOrderLine` | No revisions, match policy, unit of measure or item type | 3 |
| `PurchaseReceiptLine` | Quantity only; no rejection or return. Can cite another PO's line, because tenant keys check only the organization | 4 |
| `PurchaseReceipt` | Repeats the company, which can differ from its PO's | 4 |
| `PayableLinePurchasingLine` | Optional values use `@Field`, and `init` never sets `amount`, with the same crash risk | 5 |
| `PayableLinePurchasingLine` | No result, tolerance or PO revision; can cross vendors, companies or POs | 5 |
| `Payable` | Total is always the sum of lines, so a keying error against the vendor's invoice cannot be caught | 5 |
| `Payable` | Duplicate invoice number is only a comment | 5 |
| `Payable` | No deliberate non-PO marker, vendor credit or AP control account | 5 |
| `PaymentLine` | May pay with no bill; the control is an unapplied-payment transition | 6 |
| `Payment` | Does not record the vendor account paid | 6 |

`Asset` is outside these changes.

## Remaining changes

### 2. Ledger foundation

**Delivers:** base currency per company, fiscal periods, balanced posting, posted records the database refuses to change, control accounts, and reversal.

**Explore first:**
- A demo of a **status-aware** immutability trigger. The existing append-only trigger has no notion of draft and posted.
- A demo of a database check that an entry balances when it is posted, for example a deferred constraint trigger.
- Reads of `numeric` through Fluent as `Decimal`, including aggregates. Change 1 proved the column type and codec; sums are unproven.

**Open questions:**
- Are fiscal periods per company? Which states exist (open, closed, locked), and who can reopen one? Reopening probably needs a second person.
- Is the chart of accounts shared by the organization, as modeled, with control accounts per company or shared?
- Which dimensions (department, location, project) ship here, and is their master data gated?
- How are document numbers assigned, and must they be gapless?
- Are manual journals in scope? If so, is `gl_entry:post` a `required` transition, and how is preparer/approver separation enforced before the segregation-of-duties engine exists?
- Can base currency change after the first posting? Assume no.
- What rounds line amounts, and where does a rounding difference go?
- Are dates `date` columns? A posting date must not shift with a time zone.

**Done when:** an unbalanced, closed-period, wrong-currency or control-account entry is refused by the database or service, and a posted entry changes only by reversal.

### 3. Vendor and purchase order

**Delivers:** vendors with versioned encrypted bank accounts, POs with revisions, `purchase_order:issue`, and the segregation-of-duties engine with `vendor.write`, `po.write` and `po.approve`.

**Explore first:**
- Encryption and redaction together: the webhook secret code is a precedent for encryption, but tax and bank fields must also stay out of audit rows and approval payloads.
- The chain query for segregation of duties, with realistic volumes.

**Open questions:**
- Vendors have no company, while transition permissions are company-level. What level are vendor permissions, and does a vendor bank change need a second person? Today's controlled-change rules do not cover vendors.
- Goods and services: start with an item type and optional manufacturer, part number and vendor SKU text. Defer an item catalog?
- Unit of measure: require the same unit on PO, receipt and bill lines, with no conversion?
- Services: does a line match by quantity or by amount?
- How does a revision treat quantity already received or billed? It must not go below either.
- What closes a PO: full receipt and billing, or a person? Does `credit_limit` block issue?
- Does a two-way line need its own approval tier? A two-way, auto-approved PO can be one person's work.

**Done when:** every [transaction-controls](../openspec/specs/transaction-controls/spec.md) transition scenario passes through the issue route, and a drafter who did not submit cannot approve when a rule forbids it.

### 4. Receipt

**Delivers:** receive, return and reverse, with the received-not-billed entry. Adds `receipt.post`.

**Explore first:** locking PO lines so two receipts cannot take the same remaining quantity.

**Open questions:**
- Is over-receipt refused, or allowed within a tolerance?
- Is posting a receipt a `required` transition? If so, what amount routes it, and will receivers be slowed by approvals?
- How do returns and rejections differ, before and after the bill?
- What if a PO revision changes the price after a receipt posted at the old price?
- Are services received by quantity, amount or date range?

**Done when:** received-not-billed for a company equals received minus billed at PO price, at any date.

### 5. Bill and match

**Delivers:** bills, duplicate control, match with stored results, tolerances, approved exceptions and non-PO bills. Adds `bill.write` and `bill.approve`.

A match result stores the compared values, variance, tolerance version, PO revision, outcome and any exception. It is append-only.

**Explore first:**
- Locking PO and receipt lines so two bills cannot consume the same quantity.
- Composite keys that keep a match within one vendor, company and PO.

**Open questions:**
- Tax and freight: match goods price and quantity alone, and check tax and freight against their own tolerance?
- Price variance on a three-way bill: to a variance account, or back to the original expense or asset? A variance account is simpler for v1.
- Duplicates: how is an invoice number normalized? Unique per vendor, or per vendor and company? Voided bills are excluded.
- Control total: the person enters the vendor's invoice total, and posting requires the lines to equal it?
- Vendor credits: a negative bill or their own document?
- Does an exception approval use a policy, a second-person track, or both?
- Is the exception approver's separation fixed in code, or a rule in the engine?
- Can a blocked bill be reported as an unrecorded liability?

**Done when:** the posted match can be recomputed from stored records and gives the same result.

### 6. Payment

**Delivers:** payments, applications, remit-to account, void, credits, discounts and unapplied payments. Adds `payment.prepare` and `payment.release`.

**Explore first:** changing a vendor's bank account between preparing and releasing. The payment must pin the account version, and release should fail when it is stale.

**Open questions:**
- What is approved: one payment or a run? One bad bill should be named and removable, not block the run silently.
- Does release mean approved, sent to the bank, or confirmed? Is bank file export in scope?
- Early-payment discounts and their accounts.
- A void after the period closes posts to which period?
- Can an application be removed, and is removal a checked link?
- Bank reconciliation is a separate later change. Without it, payments outside the ERP go undetected.

**Done when:** AP subledger equals the AP control account per company, and no one can release a payment that a rule forbids.

## Across every change

- **Tests:** tenant isolation, authorization failure, concurrency on shared quantities, and the segregation-of-duties failures above.
- **Contract:** `/openapi.json` is generated. Enums in response types need `CaseIterable`, or reflection can drop the properties after them.
- **UI contract copy:** `open-erp-ui/contract/openapi.json` is behind, and its coverage test fails for operations with no call site. Refreshing it needs UI work.
- **Migrations:** pre-release, edit create migrations in place, following [openspec/config.yaml](../openspec/config.yaml).
- **Evidence:** ground decisions in the Vapor docs or a demo.
