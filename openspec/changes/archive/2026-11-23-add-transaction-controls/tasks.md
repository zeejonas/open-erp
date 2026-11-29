## 1. Company-level permissions

- [x] 1.1 Add `company_access:read` with level `company` to `Permission`; test that no template holds it, that it is rejected in an organization-level role, and that administrator continuity ignores it
- [x] 1.2 Load company-level roles and group companies in `AccessSnapshot` and add `permissions(for:at:)`; test role and eligibility in different groups, a deleted company, and a deleted group
- [x] 1.3 Add `Request.require(_:at:)` as one joined query; test `403` with the same body for an ungranted, missing, deleted, and other-organization company
- [x] 1.4 Add `companies` to `GET /me/access`; test two groups at one company and access removed on the next request
- [x] 1.5 Add `GET /companies/:companyID/access` with the `permission` filter, paging, and order; test grouping, filter, unknown filter value, `403`, and tenant isolation

## 2. One requester per person

- [x] 2.1 Edit `CreateApprovalRequest` in place to add `requester_owner_id`, protected by the append-only trigger; record it at submission; test that a direct update is rejected
- [x] 2.2 Exclude users linked to the requester in `eligibleTracks` and master override; test the owner, the service account, and the former owner after reassignment
- [x] 2.3 Exclude linked users in `canComplete`; test that a policy whose only other approver is the requester's service account is rejected

## 3. Approval modes

- [x] 3.1 Replace `ApprovalCatalog.isGateable` with `Permission.approvalMode` and publish the mode in `GET /approval-catalog`; test the catalog response and that existing gateable permissions are unchanged

## 4. Controlled changes

- [x] 4.1 Edit `CreateApprovalRequestTrack` in place so `policy_version_id` is nullable, and update the model and DTO; test that the append-only trigger still rejects changing it, including from null
- [x] 4.2 Take `lockOrganization` in `check` for every write that can be controlled or change whether a group is controlled; keep the existing lock order
- [x] 4.3 Add `ProposedChange.isControlled(on:)`; test each listed write on a controlled and an ordinary group
- [x] 4.4 Hold controlled changes in `submitOrHold` with a second-person track, and respond `409` when no second person exists; test held, refused, and a matching policy in addition
- [x] 4.5 Extend `eligibleTracks`, `recordApprovals`, `isCurrentApprover`, and awaiting-me to the second-person track; test approve, requester, service account, lost permission, and other organization
- [x] 4.6 Fail a held change that became controlled without a second-person track; test the final approval after the group became controlled
- [x] 4.7 Refuse accepting an unapproved invitation into a controlled group; test both outcomes
- [x] 4.8 Refuse master and operator override of second-person requests and `required` permissions; test that the request stays pending with no decision
- [x] 4.9 Test that a concurrent member addition and role attachment cannot combine without a second person

## 5. Transition policies

- [x] 5.1 Edit `CreateApprovalPolicy` in place to add `currency`, `min_amount`, and `max_amount`; add them to the definition, `changedFields`, versions, and stale checks; test that a version snapshot keeps exact amounts
- [x] 5.2 Validate amounts, currency, and zero stages by approval mode; test `400` over HTTP for `optional` permissions, and malformed values with a stand-in `required` mode
- [x] 5.3 Implement transition evaluation as a pure function; unit-test every scenario in the Transition evaluation requirement
- [x] 5.4 Write transition evidence in the caller's transaction; test with a stand-in permission that an allowed transition creates an applied request with an approved track, and that a rejected transition writes nothing
- [x] 5.5 Check satisfiability against company-level requesters; test a policy at one company and a policy at all companies

## 6. Contract and documentation

- [x] 6.1 Update OpenAPI annotations and regenerate the published contract
- [x] 6.2 Remove the sentence that enforcing company-level permissions is out of scope from the Purpose of the organization-rbac and organization-groups specs when this change is synced
- [x] 6.3 Run the full test suite and `openspec validate add-transaction-controls --strict`
