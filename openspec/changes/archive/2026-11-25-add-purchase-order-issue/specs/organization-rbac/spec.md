## ADDED Requirements

### Requirement: Company purchasing route grants

Each purchasing route SHALL check the listed company-level permission at the company in the path, before reading a document, staging a mutation or submitting an approval. All paths below are relative to /companies/:companyID. New company-level grants SHALL require explicit assignment through a company-eligible group. No organization role, vendor permission or platform grant SHALL imply them.

| Route | Permission |
|---|---|
| GET /purchase-orders and /purchase-orders/:id | purchase_order:read |
| GET /purchase-orders/:id/draft | purchase_order:read |
| GET /purchase-orders/:id/revisions and /purchase-orders/:id/revisions/:revision | purchase_order:read |
| POST /purchase-orders to create an initial draft | purchase_order:create |
| POST /purchase-orders/:id/draft to start an amendment or short-close | purchase_order:create |
| PUT or DELETE /purchase-orders/:id/draft to replace or discard | purchase_order:create |
| POST /purchase-orders/:id/issue | purchase_order:issue |
| GET /procurement-duty-rules | procurement_duty_rule:read |
| PUT /procurement-duty-rules | procurement_duty_rule:update |

#### Scenario: Unauthorized held submission
- **WHEN** a writer lacks purchase_order:issue at the company and submits an order that would otherwise be held
- **THEN** the response is 403 and there is no pending request

#### Scenario: Company isolation
- **WHEN** an organization administrator without the applicable company grant names an ineligible, missing, deleted or foreign-organization company
- **THEN** each route returns the same 403 before disclosing a document or configuration

#### Scenario: Foreign order after company authorization
- **WHEN** a person authorized in East addresses West's order or its draft or revision through East's path
- **THEN** the system returns the same 404 as for a missing order and records no cross-company mutation
