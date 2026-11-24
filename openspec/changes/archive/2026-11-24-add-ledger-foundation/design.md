## Context

`GLAccount`, `GLEntry` and `GLEntryLine` exist as Fluent models with no migrations or routes. The runtime role may update and delete any row in `public`. `createAppendOnlyTrigger` protects whole tables or fixed columns and has no notion of draft and posted. Change 1 built `submitTransition`, which no route reaches yet.

Four throwaway demos against PostgreSQL 18 and this project's Fluent version shaped the decisions. They are not in the repository; the tasks turn each into a test. The reversal mirror check (decision 1, step 7) was not demoed.

| Demo | Result |
|---|---|
| Posting trigger | Refused an unbalanced (by 0.0001) entry, an empty one, a closed or missing period, another currency, a control account and an inactive account |
| Immutability trigger | Refused update, delete, un-post, truncate, line insert, line edit, and moving a line into or out of a posted entry |
| Races | 60 concurrent postings with 8 rollbacks left no gap or duplicate. A line insert or period close racing a posting was refused. **Without the line lock, an entry posted with debits of 6 and credits of 1** |
| Fluent codecs | `numeric` sums decode to `Decimal` exactly at 16 digits. **Fluent's `Date` stored 30 January for 31 January in a Los Angeles session.** A custom date type was exact in three time zones |

## Goals / Non-Goals

**Goals:**
- The ledger's rules hold for every writer, not only this service.
- One way to post, that document changes reuse.
- Preparer and approver differ without waiting for the segregation-of-duties engine.

**Non-Goals:** see proposal.md.

## Decisions

### 1. Triggers enforce posting; the service explains it

An entry is always inserted as `draft` and posted by updating `status`. A `BEFORE` row trigger on `gl_entries` then checks, in order:

1. The old row is not posted. A posted row accepts no update or delete.
2. The entry is not deleted.
3. The company is active and its base currency equals the entry's. This locks the company row `FOR NO KEY UPDATE`.
4. At least one period covers the posting date and every covering period is open. This locks the period `FOR SHARE`, so a concurrent close waits.
5. Debits equal credits, and there is at least one line.
6. Unless the entry is a reversal, every account is active, and a `manual` entry uses no control account. The account rows are locked `FOR SHARE` through posting.
7. A reversal's lines mirror a posted, non-reversal entry of the same company, and its date is not earlier.

It then assigns `number` and `posted_at`. A row trigger on `gl_entry_lines` writes the existing revision value back to its parent and refuses the write unless the parent is an active draft. A line cannot move to another entry. The update gives PostgreSQL a new row version, so a concurrent posting in Repeatable Read cannot use a snapshot that predates a line change. The logical revision and audit trail are unchanged by that no-op update. Statement triggers refuse `TRUNCATE` on both tables. Table checks require a line to have exactly one positive side.

The service locks the entry, then calls the posting check shared with the trigger. It takes the company and period locks in order and returns a `409` reason through `ProposedChange.check` at submission and when an approved change applies. The trigger is the backstop, so a trigger error is an unexpected `500` and rolls back.

PostgreSQL docs: [triggers see rows changed by earlier commands](https://www.postgresql.org/docs/18/trigger-datachanges.html), [row lock conflicts](https://www.postgresql.org/docs/18/explicit-locking.html#LOCKING-ROWS), [Repeatable Read](https://www.postgresql.org/docs/18/transaction-iso.html#XACT-REPEATABLE-READ). A foreign key check takes only `FOR KEY SHARE`, which does not conflict with posting, so the line trigger must lock explicitly. Migrations run raw SQL through [FluentSQL](https://docs.vapor.codes/fluent/advanced/#sql), as `createAppendOnlyTrigger` does, inside [Fluent transactions](https://docs.vapor.codes/fluent/transaction/).

Rejected:
- Deferred constraint trigger: errors surface at commit, away from the write that caused them, and it must re-check every line change.
- Separate tables for drafts and posted entries: doubles the models to avoid one status check.
- Revoking update and delete from the runtime role: drafts need both.

### 2. `draft` and `posted` only

A reversed entry stays `posted`; it is reversed because another entry's `reverses_id` names it, and an active unique index allows only one. `DocumentStatus.voided` is not used by the ledger, and a check constraint says so.

Rejected:
- Setting `voided` on the original: it would be an edit to a posted row.

### 3. Gapless numbers without a counter table

The posting trigger holds the company lock and assigns `max(number) + 1` over the index on `(company_id, number)`. Posted rows cannot be deleted, so the maximum never goes down, and a rollback leaves no gap. Posting is therefore serialized per company.

Rejected:
- A PostgreSQL sequence: a rollback leaves a gap.
- A counter table: another tenant table and lock that the company row already provides.

### 4. `CalendarDate` for `date` columns

[Fluent's `.date`](https://docs.vapor.codes/fluent/schema/#field) column is right, but PostgresNIO binds Foundation `Date` as `timestamptz`, and PostgreSQL casts it in the session's time zone. `CalendarDate` wraps a UTC-midnight `Date`, binds as `date`, and is `YYYY-MM-DD` in JSON. Foundation's `Date.ISO8601FormatStyle` parses and formats it, and PostgresNIO's own `Date` decoder reads it. Foundation rolls `2026-02-30` over, so the parsed day must format back to the input. Years before 1900 are refused: Foundation uses the Julian calendar before 1583 and PostgreSQL does not.

Rejected:
- `Date` with the session fixed to UTC: a `TimeZone` startup parameter did store the right day, even over a role default, but a later `SET TimeZone` stored the day before. It also still needs a JSON type, because Vapor encodes `Date` as a timestamp. With that type in place, the native codec is a few lines and depends on no setting.
- A `text` column: no date comparison or validity check in the database.

### 5. Amounts

Columns are `numeric(19,4)`. API amounts are decimal strings parsed by `Decimal(amount:)`, as in change 1. An amount finer than the currency's minor unit (two decimals by default; zero, three and four for the ISO 4217 exceptions) is a `400`. Nothing in this change computes an amount, so nothing rounds. Changes that multiply quantity by price must round to the minor unit before posting and say where the difference goes.

Rejected:
- Four decimals for every currency: a sub-cent balance can never be paid.
- Rounding input: it silently changes what the user entered.

### 6. Base currency is fixed at creation

It must be a code in Foundation's `Locale.Currency.isoCurrencies`. A protected-column trigger refuses a change. A company created with the wrong code is deleted and recreated, which works because it has no postings.

Rejected:
- Editable until the first posting: needs a lock and a rule for pending drafts, to fix a typo.

### 7. One chart, per-company periods

Accounts belong to the organization, as modeled, so companies consolidate without mapping. Closing is per company, because companies close on different days. `type` and `is_control` never change: otherwise one update would turn a control account into an ordinary one, post to it, and turn it back.

A new period must start the day after the company's latest one ends. The service checks this under the company lock. If a raw write creates an overlap, posting requires every covering period it sees to be open.

Rejected:
- An exclusion constraint on the date range: correct, but `uuid` equality needs `btree_gist`, which the owner role cannot install.
- A third `locked` state: nothing distinguishes it from `closed` plus a policy.
- Monthly periods derived from the date: excludes 4-4-5 and short years.

### 8. Permissions

| Permission | Level | Mode | Guards |
|---|---|---|---|
| `gl_account:create`, `gl_account:update` | organization | `optional` | chart of accounts |
| `gl_account:read` | organization | `never` | chart of accounts |
| `fiscal_period:create` | company | `optional` | adding a period |
| `fiscal_period:close`, `fiscal_period:reopen` | company | `required` | period status |
| `fiscal_period:read`, `gl_entry:read` | company | `never` | reads |
| `gl_entry:create` | company | `never` | drafting; has no effect until posted |
| `gl_entry:post`, `gl_entry:reverse` | company | `required` | ledger |

Period transitions evaluate with amount zero in the base currency. Posting and reversal use total debits. The immutable policy versions referenced by the approval tracks determine whether a transition applies immediately or waits. Post and reverse are separate permissions because a stored change is decoded by its permission, and because they deserve different policies.

Rejected:
- A second-person rule for reopening: that track looks for organization-level holders, and a `required` transition already fails closed under policies that need a second person to change.

### 9. The drafter is the requester

Only the user who created a draft may edit or submit it. Approval already excludes the requester, so nobody approves an entry they prepared, however many stages the policy has. Any holder of `gl_entry:create` may delete a draft, so one left by a departed user is not stuck.

`submitTransition` is pinned to the draft's `revision`, which each edit increments under the entry lock. An edit after submission makes the approval fail as stale. The stored change holds the company and revision, not the lines: the entry at that revision is the evidence, and it cannot change once posted. It also keeps ledger lines out of `approval_request:read`.

Rejected:
- Storing the lines in the request: discloses company ledger data to organization-level readers.
- Tracking every editor of a shared draft: that is the segregation-of-duties engine.

### 10. Reversal creates and posts in one step

`POST …/reverse` takes a posting date and submits `gl_entry:reverse`. When it applies, the service inserts a mirrored draft and posts it in the same transaction. There is no reversal draft to edit. Only `manual` entries are reversible here; a document change reverses its own entries through its document.

### 11. Body size

Vapor [collects at most 16 KB by default](https://docs.vapor.codes/basics/routing/#body-streaming). An entry may have 200 lines, so the two routes that take lines use `.collect(maxSize: "256kb")`.

## Risks / Trade-offs

- [A policy with no stages lets one person draft and post] → It is a versioned decision that a second person had to accept. The proposal states it.
- [Posting is serialized per company] → Each posting is one short transaction. Revisit if a document change posts in bulk.
- [Two requests may be pending for one draft] → The first to apply posts it. The other fails with its reason.
- [A pending request outlives its period] → It fails when approved, and the draft can be given a new date and resubmitted.
- [Control accounts cannot receive opening balances by journal] → Importing needs its own source, in a later change.
- [A wrong account type needs a new account] → Deactivate the wrong one. This costs little before it has postings.
- [Audit rows hold ledger amounts] → `audit_event:read` is organization-level today. This change does not alter that.
- [The minor-unit exceptions are a hand-kept table] → They change rarely. A missing code defaults to two decimals.

## Migration Plan

Edit `CreateCompany` in place and add four create migrations after it. Development databases are rebuilt. There is no production release, so there is nothing to roll forward.

## Open Questions

None block this change. Two pass to later changes: who may post opening balances to control accounts, and where a rounding difference goes.
