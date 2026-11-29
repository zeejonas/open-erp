## Why

Receipts, bills and payments must post to a ledger that cannot be unbalanced, backdated into a closed period, or edited afterward. The first-pass ledger models have no tables, and their rules exist only as comments. This is change 2 of the [procure-to-pay guide](../../../../docs/procure-to-pay.md) and must exist before the first document posts.

## What Changes

- **Base currency.** Every company has a base currency, set when it is created and never changed. `POST /companies` requires `baseCurrency`. **BREAKING**
- **Chart of accounts.** The organization shares one chart. An account has a type and may be a control account; both are fixed at creation. Accounts are deactivated, never deleted.
- **Fiscal periods.** Each company has its own periods, `open` or `closed`. They are added in order, never overlap, and their dates never change. Closing and reopening are transitions.
- **Manual journal entries.** A person drafts an entry, and only that person may edit or submit it. Posting is a transition, so it needs a matching approval policy.
- **Balanced posting.** The database refuses to post an entry that is empty, unbalanced, outside an open period, in another currency, or that uses an inactive account. It refuses a manual entry that uses a control account.
- **Immutable posted entries.** The database refuses any change to a posted entry or its lines. A posted entry is corrected only by a reversal that mirrors it, and it can be reversed once.
- **Gapless numbers.** Posting assigns the company's next entry number in the same transaction.
- **Calendar dates.** Posting and period dates are exact days that no time zone can shift.
- A company with posted entries cannot be deleted. **BREAKING**

These are the first `required` permissions, so transition evaluation and evidence become reachable over HTTP for the first time.

## Capabilities

### New Capabilities

- `general-ledger`: base currency, chart of accounts, fiscal periods, journal entries, posting, immutability, numbering and reversal.

### Modified Capabilities

- `organization-rbac`: ledger permissions join the catalog, and ledger routes join the route table.
- `approval-workflows`: `gl_account:update` fields, company scope for `fiscal_period:create`, its company context, and `gl_entry:create` as a permission that cannot require approval.
- `list-endpoints`: default order for the three new lists.

## Non-goals

- Department, location and project dimensions, and the `GLJournal` book. An entry's source identifies where it came from. `Department`, `Location`, `Project` and `GLJournal` stay as they are, without tables.
- Posting from receipts, bills or payments, and company posting settings such as which account is AP. Each document change adds its own source and link.
- Trial balance and other reports, year-end close, recurring entries, accruals that reverse themselves, and importing opening balances.
- Currency conversion and revaluation.
- A configurable segregation-of-duties engine. It arrives with purchase orders.
- Business events for ledger records.

## SOX/SOC impact

- **Completeness and accuracy:** balance, currency and period rules hold in the database for every writer, including the runtime role. Numbers have no gaps, so a missing entry is detectable.
- **Cutoff:** a closed period refuses postings, and reopening one needs an approval policy that a second person accepted.
- **Segregation of duties:** the drafter is the only possible requester, and a requester can never approve. Preparer and approver of a manual entry therefore differ whenever the policy has a stage.
- **Authorization:** with no matching policy, nothing posts, reverses, closes or reopens. A policy may allow posting without approval, but creating that policy needs a second person.
- **Audit trail:** every table is audited. Each transition leaves an approval request pinned to the draft revision it approved.
- **Control accounts:** a manual entry cannot stand in for a bill or payment.

## Impact

- New tables: `gl_accounts`, `fiscal_periods`, `gl_entries`, `gl_entry_lines`. Edited in place: `companies` (`base_currency`).
- Code: `Models/Core`, `Models/Organization.swift`, `Auth/Permission.swift`, `Approval/`, `CompanyController`, three new controllers, and the published OpenAPI contract (15 operations).
- API clients must send `baseCurrency` when creating a company.
- Development databases are rebuilt, as the pre-release migration policy allows.
- No new dependencies and no PostgreSQL extensions.
