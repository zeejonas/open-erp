## 1. Dates, currencies and base currency

- [x] 1.1 Add `CalendarDate` with its PostgresNIO and JSON codecs; test a `date` column round trip and filter in three session time zones, and that malformed dates are rejected
- [x] 1.2 Add the currency check (`Locale.Currency.isoCurrencies`) and minor-unit table, confirming the list is available on the Linux build; test a valid code, an unknown code, and two-, zero- and three-decimal currencies
- [x] 1.3 Add `base_currency` to `CreateCompany`, the model, DTOs and the `company:create` snapshot, with a trigger that refuses a change; test creation, the `400` cases, a held creation, and the refused update

## 2. Chart of accounts

- [x] 2.1 Reshape `GLAccount` (`is_control`, `active`, no soft delete) and add `CreateGLAccount` with tenant keys, audit capture and protected `type` and `is_control`; test the refused updates and cross-tenant parent
- [x] 2.2 Add the three `gl_account` permissions and the create and update `ProposedChange` cases with modes and fields; test held and direct writes and staleness
- [x] 2.3 Add `GLAccountController` with its OpenAPI metadata; test list filters and order, duplicate code, `403`, and other-organization `404`

## 3. Fiscal periods

- [x] 3.1 Add `FiscalPeriod` and `CreateFiscalPeriod` with protected company and dates; test the refused updates and delete
- [x] 3.2 Add the four `fiscal_period` permissions with modes, and the create case with its company scope, next-day rule and company lock; test the first, next, gap, overlap and concurrent cases, and a policy scoped to another company
- [x] 3.3 Add close and reopen cases over `submitTransition`; test no policy, allowed, held, approval by the requester, wrong status, and a requester who lost access
- [x] 3.4 Add `FiscalPeriodController` with its OpenAPI metadata; test list filter and order, and authorization at another company and another organization

## 4. Entries and database rules

- [x] 4.1 Reshape `GLEntry` and `GLEntryLine` (source, currency, revision, posted time, `CalendarDate`; no journal, dimensions or line soft delete) and add both create migrations with tenant keys, line checks, audit capture and the active unique index on `reverses_id`; test the line checks and cross-tenant references
- [x] 4.2 Add the posting and immutability triggers on `gl_entries` and the parent-locking trigger on `gl_entry_lines`; test each refused posting, each refused change to a posted entry as the runtime role and the owner, and `TRUNCATE`
- [x] 4.3 Test the races: line insert against posting in both orders, period close against posting, and concurrent numbering with rollbacks
- [x] 4.4 Extend the reversal rules in the trigger; test a non-mirror, another company's entry, a reversal of a reversal, an earlier date, and a reversal using an inactive account

## 5. Drafts

- [x] 5.1 Add `gl_entry:create` and `gl_entry:read`, and the create, replace, delete, show and list routes with the 256 KB body limit and OpenAPI metadata; test validation, revision, creator-only editing, the list, a 200-line entry, and authorization at another company and another organization

## 6. Posting and reversal

- [x] 6.1 Add `gl_entry:post` and its case, with checks in lock order entry, company, period; test allowed, held, unmatched, non-creator, creator approving, edited after submission, period closed while held, and each `409` reason
- [x] 6.2 Add `gl_entry:reverse` and its case; test allowed, held, concurrent, wrong state, date rules, and missing permission
- [x] 6.3 Refuse deleting a company that has postings, under the company lock; test the refusal and the race with a first posting

## 7. Contract and verification

- [x] 7.1 Classify the four tables as non-event-bearing, and update the documented operation count and catalog tests
- [x] 7.2 Run the full test suite, `audit-verify`, a migrate and revert on an empty database, and `openspec validate add-ledger-foundation --strict`
- [x] 7.3 Update `docs/procure-to-pay.md`: what change 2 provides, dimensions and `GLJournal` deferred, HTTP testing of transitions done here, and the rounding and opening-balance questions passed on
