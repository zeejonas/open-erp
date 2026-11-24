# general-ledger

## Purpose

Define company base currency, the chart of accounts, fiscal periods, and the rules for drafting, posting, numbering, and reversing journal entries.

## Requirements

### Requirement: Company base currency
Every company SHALL have a base currency that is a known ISO 4217 code of three uppercase letters. `POST /companies` SHALL require `baseCurrency`, company responses SHALL include it, and the database SHALL refuse to change it. A held `company:create` request SHALL include it.

#### Scenario: Company created
- **WHEN** a member with `company:create` creates a company with `baseCurrency` `EUR`
- **THEN** the company is created and its responses show `EUR`

#### Scenario: Missing or unknown currency
- **WHEN** `POST /companies` omits `baseCurrency`, or sends `usd` or `ZZZ`
- **THEN** the system responds `400 Bad Request` and nothing is created

#### Scenario: Currency change refused
- **WHEN** a statement updates a company's `base_currency`
- **THEN** the database refuses it

### Requirement: Company with postings is retained
Deleting a company that has a posted entry SHALL respond `409 Conflict`. Nothing SHALL post to a deleted company, including when the deletion and the posting run at the same time.

#### Scenario: Company has postings
- **WHEN** a member with `company:delete` deletes a company with a posted entry
- **THEN** the system responds `409` and the company remains

#### Scenario: Delete races a posting
- **WHEN** deleting a company and posting its first entry run at the same time
- **THEN** exactly one succeeds

### Requirement: Chart of accounts
An organization SHALL have one chart of accounts shared by its companies. An account SHALL have a code unique in the organization, a name, a type of `asset`, `liability`, `equity`, `revenue` or `expense`, an optional parent in the same organization, whether it is a control account, and whether it is active. Type, parent and control marker SHALL be set at creation and never change, and the database SHALL refuse a change to type or control marker. Accounts SHALL be deactivated rather than deleted. `GET /gl-accounts` SHALL follow list-endpoints, accept the filters `code`, `name`, `type` and `active`, declare no sort parameter, and be ordered by account `updatedAt`.

#### Scenario: Account created
- **WHEN** a member with `gl_account:create` creates a liability account marked as a control account
- **THEN** the account is created active with that type and marker

#### Scenario: Duplicate code
- **WHEN** a member creates an account with a code the organization already uses
- **THEN** the system responds `409 Conflict`

#### Scenario: Control marker cannot change
- **WHEN** a statement updates an account's `is_control` or `type`
- **THEN** the database refuses it

#### Scenario: Same code in another organization
- **WHEN** organizations A and B each create account `1000`
- **THEN** both succeed, and each list shows only its own

#### Scenario: Parent in another organization
- **WHEN** a member of organization B creates an account whose parent belongs to organization A
- **THEN** the system responds `400 Bad Request`

#### Scenario: Update is held
- **WHEN** a policy covers `gl_account:update` field `active` and a member deactivates an account
- **THEN** the system responds `202` and the account stays active

#### Scenario: Missing permission
- **WHEN** a member without `gl_account:create` creates an account
- **THEN** the system responds `403 Forbidden` and nothing is created

#### Scenario: Account in another organization
- **WHEN** a member of organization B with every `gl_account` permission reads or updates an account of organization A
- **THEN** the system responds `404 Not Found`

### Requirement: Fiscal periods
Each company SHALL have its own fiscal periods, with a name unique in the company, a start date, an end date not before it, and a status of `open` or `closed`. A new period SHALL be open and SHALL start on the day after the company's latest period ends, or on any day when it is the first. A period SHALL NOT be deleted, and the database SHALL refuse to change its company or dates. `GET /companies/:companyID/fiscal-periods` SHALL follow list-endpoints, accept the filter `status`, declare no sort parameter, and be ordered by period `updatedAt`.

#### Scenario: Next period
- **WHEN** a company's latest period ends on 2026-01-31 and a member with `fiscal_period:create` there adds 2026-02-01 to 2026-02-28
- **THEN** an open period is created

#### Scenario: Gap, overlap or earlier period
- **WHEN** the same member adds a period starting on any other day
- **THEN** the system responds `409 Conflict` and nothing is created

#### Scenario: Two periods added at once
- **WHEN** two members add the same next period at the same time
- **THEN** exactly one succeeds

#### Scenario: Dates cannot change
- **WHEN** a statement updates a period's start or end date, or deletes it
- **THEN** the database refuses it

#### Scenario: Permission at another company
- **WHEN** a member holds `fiscal_period:create` at company A and adds a period at company B, or at a company of another organization
- **THEN** the system responds `403 Forbidden` and nothing is created

### Requirement: Closing and reopening periods
Closing and reopening a period SHALL be transitions on `fiscal_period:close` and `fiscal_period:reopen` with amount zero in the company's base currency. Closing a closed period or reopening an open one SHALL respond `409 Conflict`. The response SHALL be the approval request, with `200 OK` when the transition applied and `202 Accepted` when it is held.

#### Scenario: No policy
- **WHEN** a member with `fiscal_period:reopen` reopens a closed period and no policy covers it
- **THEN** the system responds `409` and the period stays closed

#### Scenario: Close allowed
- **WHEN** a policy with no stages covers `fiscal_period:close` and a member with that permission closes a period
- **THEN** the system responds `200` with an `applied` request and the period is closed

#### Scenario: Reopen held
- **WHEN** a policy with one stage covers `fiscal_period:reopen` and a member with that permission reopens a period
- **THEN** the system responds `202`, and the period opens when an eligible approver who is not the requester approves

#### Scenario: Missing permission
- **WHEN** a member without `fiscal_period:close` at the company closes its period
- **THEN** the system responds `403 Forbidden` and no request is created

#### Scenario: Another company's period
- **WHEN** a member with `fiscal_period:close` at company A closes a period of company B through company A's route
- **THEN** the system responds `404 Not Found`

### Requirement: Draft entries
A journal entry SHALL belong to one company and have a source, a posting date, a currency, an optional description, a revision, and 1 to 200 ordered lines. The source of an entry created through the API SHALL be `manual`. The currency SHALL be supplied and SHALL equal the company's base currency. Each line SHALL have an account of the organization, an optional description, and exactly one of `debit` or `credit`, a positive decimal string with at most 15 digits before the point and no more decimals than the currency's minor unit. A draft need not balance. Only its creator SHALL replace it, which SHALL increase its revision. Any member with `gl_entry:create` at the company SHALL be able to delete it by soft delete. `GET /companies/:companyID/gl-entries` SHALL follow list-endpoints, accept the filter `status`, declare no sort parameter, be ordered by entry `updatedAt`, and omit lines.

#### Scenario: Draft created
- **WHEN** a member with `gl_entry:create` at a company submits a valid entry
- **THEN** a draft at revision 1 with no number is created, and the ledger does not change

#### Scenario: Draft replaced
- **WHEN** the creator replaces the draft
- **THEN** its content is replaced and its revision is 2

#### Scenario: Another member edits
- **WHEN** another member with `gl_entry:create` at the company replaces the draft
- **THEN** the system responds `403 Forbidden` and the draft is unchanged

#### Scenario: Wrong currency
- **WHEN** a member creates a `EUR` entry at a company whose base currency is `USD`
- **THEN** the system responds `400 Bad Request`

#### Scenario: Invalid line
- **WHEN** a line has both sides, neither side, a zero or negative amount, or `10.001` in `USD`
- **THEN** the system responds `400` and nothing is created

#### Scenario: Minor units
- **WHEN** a line has `10.5` in `JPY`, or `10.005` in `KWD`
- **THEN** the first responds `400` and the second is accepted

#### Scenario: Line shape enforced by the database
- **WHEN** a statement inserts a line with both sides, neither side, or a negative side
- **THEN** the database refuses it

#### Scenario: Account in another organization
- **WHEN** a line names an account of another organization
- **THEN** the system responds `400`, and the database refuses the same row

#### Scenario: Permission at another company
- **WHEN** a member holds `gl_entry:create` at company A and creates or reads an entry at company B, or at a company of another organization
- **THEN** the system responds `403 Forbidden` and nothing is created or disclosed

#### Scenario: Another company's entry
- **WHEN** a member with every `gl_entry` permission at company A reads an entry of company B through company A's route
- **THEN** the system responds `404 Not Found`

### Requirement: Calendar dates
Posting and period dates SHALL be calendar dates, accepted and returned as `YYYY-MM-DD`. The stored date SHALL equal the supplied one whatever the database session's time zone. Any other format, an impossible date or a year before 1900 SHALL respond `400 Bad Request`.

#### Scenario: Session time zone
- **WHEN** `2026-01-31` is saved and read while the session's time zone is `America/Los_Angeles`, and again in `Pacific/Auckland`
- **THEN** the stored and returned date is `2026-01-31`, and a filter on it matches

#### Scenario: Invalid date
- **WHEN** a posting date is `2026-02-30`, `2026-1-31` or `2026-01-31T00:00:00Z`
- **THEN** the system responds `400`

### Requirement: Posting manual entries
Posting a draft SHALL be a transition on `gl_entry:post` with the entry's total debits as its amount, submitted only by the draft's creator and pinned to the draft's revision. The response SHALL be the approval request, with `200 OK` when it applied and `202 Accepted` when it is held. An entry that cannot be posted SHALL respond `409 Conflict` naming the reason at submission, and SHALL fail the request with that reason when an approved transition applies. A deleted draft SHALL respond `404 Not Found`.

#### Scenario: Posted without approval
- **WHEN** a policy with no stages covers the amount and the creator posts a balanced draft in an open period
- **THEN** the system responds `200`, the entry is `posted` with a number, and its request references the policy version that allowed it

#### Scenario: Held for approval
- **WHEN** a policy with one stage covers the amount and the creator posts the draft
- **THEN** the system responds `202`, the draft stays unposted, and it posts when an eligible approver approves

#### Scenario: No matching policy
- **WHEN** no policy covers the entry's amount and currency
- **THEN** the system responds `409` and no request is created

#### Scenario: Another member submits
- **WHEN** a member with `gl_entry:post` who did not create the draft posts it
- **THEN** the system responds `403 Forbidden` and no request is created

#### Scenario: Creator approves
- **WHEN** the creator belongs to the approver group and approves their own entry
- **THEN** the system responds `403 Forbidden` and the entry stays a draft

#### Scenario: Edited after submission
- **WHEN** the creator replaces a draft after submitting it, and an approver then approves
- **THEN** the request is `failed` with its reason and the entry stays a draft

#### Scenario: Period closed while held
- **WHEN** the period closes after submission and an approver then approves
- **THEN** the request is `failed` with its reason and the entry stays a draft

#### Scenario: Missing permission
- **WHEN** a draft's creator without `gl_entry:post` at the company posts it
- **THEN** the system responds `403 Forbidden` and no request is created

#### Scenario: Entry of another organization
- **WHEN** a member of organization B posts an entry of organization A
- **THEN** the system responds `403 Forbidden` and the entry is unchanged

### Requirement: Posting rules enforced by the database
An entry SHALL be inserted only as a draft. The database SHALL refuse to post an entry unless it has not been deleted, its company is active, its currency equals the company's base currency, its posting date is in a period and every period covering that date is open, it has at least one line, and its debits equal its credits. Except for a reversal, it SHALL also require every account to be active and, for a `manual` entry, none to be a control account. These rules SHALL hold when line changes, period changes and posting run at the same time.

#### Scenario: Rule violated
- **WHEN** a statement posts an entry that is empty, unbalanced by 0.0001, dated outside every period or in a closed one, in another currency, deleted, or that uses an inactive account
- **THEN** the database refuses it and the entry stays a draft

#### Scenario: Control account
- **WHEN** a `manual` entry with a control account line is posted
- **THEN** the system responds `409`, and the database refuses the same statement

#### Scenario: Inserted as posted
- **WHEN** a statement inserts an entry whose status is `posted`
- **THEN** the database refuses it

#### Scenario: Line added during posting
- **WHEN** inserting a line and posting its entry run at the same time
- **THEN** either the line is refused or posting evaluates it

#### Scenario: Period closed during posting
- **WHEN** closing a period and posting into it run at the same time
- **THEN** no entry is posted after the close commits

### Requirement: Posted entries are immutable
The database SHALL refuse every update and delete of a posted entry, every insert, update and delete of its lines, moving a line into or out of it, and truncating either table, for the runtime role and the owner.

#### Scenario: Entry changed
- **WHEN** a statement changes any column of a posted entry, returns it to draft, or deletes it
- **THEN** the database refuses it

#### Scenario: Lines changed
- **WHEN** a statement adds, changes, deletes, or moves a line of a posted entry
- **THEN** the database refuses it

#### Scenario: API edit
- **WHEN** the creator replaces or deletes a posted entry
- **THEN** the system responds `409 Conflict`

### Requirement: Entry numbers
Posting SHALL assign the company's next entry number, starting at 1, in the posting transaction. A company's posted numbers SHALL have no gap and no duplicate, including when postings run at the same time or roll back.

#### Scenario: Concurrent postings
- **WHEN** many entries of one company post at the same time and some roll back
- **THEN** the posted numbers run from 1 to the number of posted entries

#### Scenario: Companies count separately
- **WHEN** companies A and B each post their first entry
- **THEN** both are numbered 1

### Requirement: Reversal
Reversing a posted `manual` entry SHALL be a transition on `gl_entry:reverse` with the original's total debits as its amount and a posting date supplied by the requester that is not before the original's. When it applies, the system SHALL create and post one entry in the same transaction whose lines swap every debit and credit, which names the original. The original SHALL stay unchanged and its response SHALL name its reversal. An entry SHALL be reversed at most once, and a reversal SHALL NOT be reversed. The database SHALL refuse a reversal whose lines do not mirror a posted, non-reversal entry of the same company. A reversal MAY use an account that has since become inactive.

#### Scenario: Reversed
- **WHEN** a policy with no stages covers the amount and a member with `gl_entry:reverse` reverses an entry into an open period
- **THEN** a mirrored entry is posted with its own number, and the original is unchanged and names it

#### Scenario: Reversed twice
- **WHEN** two members reverse the same entry at the same time
- **THEN** exactly one reversal is posted

#### Scenario: Reversal of a reversal
- **WHEN** a member reverses a reversal, or a draft
- **THEN** the system responds `409 Conflict`

#### Scenario: Closed period
- **WHEN** the reversal's date is in a closed period
- **THEN** the system responds `409` and nothing is created

#### Scenario: Earlier date
- **WHEN** the reversal's date is before the original's posting date
- **THEN** the system responds `409` and nothing is created

#### Scenario: Not a mirror
- **WHEN** a statement posts an entry that names an original but has different lines
- **THEN** the database refuses it

#### Scenario: Missing permission
- **WHEN** a member with `gl_entry:post` but not `gl_entry:reverse` reverses an entry
- **THEN** the system responds `403 Forbidden` and no request is created

#### Scenario: Entry of another company
- **WHEN** a member with `gl_entry:reverse` at company A reverses an entry of company B through company A's route
- **THEN** the system responds `404 Not Found`
