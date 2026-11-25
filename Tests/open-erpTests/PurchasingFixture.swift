@testable import open_erp
import Fluent
import Testing
import VaporTesting

/// The requester is Alice, who holds every permission at the company. The approver is Cara.
struct PurchasingFixture: Sendable {
    let org: LedgerHTTPFixture
    let vendorID: UUID
    let account: UUID

    var orders: String { "companies/\(org.companyID)/purchase-orders" }
    var rules: String { "companies/\(org.companyID)/procurement-duty-rules" }
    var db: any Database { org.app.db }

    init(_ app: Application, code: String = "BUY", currency: String = "USD", companyPermissions: [Permission]? = nil) async throws {
        org = try await LedgerHTTPFixture(app, code: code, companyPermissions: companyPermissions, currency: currency)
        let vendor = try await org.call(.POST, "vendors", body: VendorCreateDTO(code: "V", legalName: "Supplier"))
        try #require(vendor.status == .ok)
        vendorID = try vendor.content.decode(VendorDTO.self).id
        account = try await org.seedPurchasingAccount()
    }

    func line(
        id: UUID? = nil, quantity: String = "10", price: String = "1", policy: MatchPolicy? = nil
    ) -> PurchaseOrderLineDraft {
        .init(id: id, description: "Widget", itemType: .goods, glAccountId: account, matchBasis: .quantity,
              matchPolicy: policy, unit: "each", quantity: quantity, unitPrice: price)
    }

    func fee(id: UUID? = nil, _ fee: String) -> PurchaseOrderLineDraft {
        .init(id: id, description: "Consulting", itemType: .services, glAccountId: account, matchBasis: .amount, fee: fee)
    }

    func terms(_ lines: [PurchaseOrderLineDraft]? = nil, currency: String = "USD", importSource: String? = nil) throws -> PurchaseOrderCreateDTO {
        try .init(vendorId: vendorID, importSource: importSource, currency: currency,
                  issueDate: #require(CalendarDate("2026-01-10")), lines: lines ?? [line()])
    }

    func order(_ lines: [PurchaseOrderLineDraft]? = nil, importSource: String? = nil, token: String? = nil) async throws -> PurchaseOrderDTO {
        let response = try await org.call(.POST, orders, body: terms(lines, importSource: importSource), token: token)
        try #require(response.status == .ok, "\(response.body.string)")
        return try response.content.decode(PurchaseOrderDTO.self)
    }

    func get(_ id: UUID) async throws -> PurchaseOrderDTO {
        try await org.call(.GET, "\(orders)/\(id)").content.decode(PurchaseOrderDTO.self)
    }

    func draft(_ id: UUID) async throws -> PurchaseOrderRevisionDTO {
        try await org.call(.GET, "\(orders)/\(id)/draft").content.decode(PurchaseOrderRevisionDTO.self)
    }

    func replace(
        _ id: UUID, _ draft: PurchaseOrderDTO.Draft?, _ lines: [PurchaseOrderLineDraft]? = nil, token: String? = nil
    ) async throws -> TestingHTTPResponse {
        let draft = try #require(draft)
        let body = try PurchaseOrderDraftDTO(
            draftId: draft.id, edit: draft.edit, currency: "USD", issueDate: #require(CalendarDate("2026-01-11")), lines: lines ?? [line()]
        )
        return try await org.call(.PUT, "\(orders)/\(id)/draft", body: body, token: token)
    }

    /// Issues the current draft unless another is given.
    func issue(_ id: UUID, _ draft: PurchaseOrderDTO.Draft? = nil, adopt: Bool? = nil, token: String? = nil) async throws -> TestingHTTPResponse {
        let current = try await draft == nil ? get(id).draft : draft
        let target = try #require(current)
        return try await org.call(.POST, "\(orders)/\(id)/issue",
                                  body: PurchaseOrderIssueDTO(draftId: target.id, edit: target.edit, adopt: adopt), token: token)
    }

    func amend(_ id: UUID, closeReason: String? = nil, token: String? = nil) async throws -> PurchaseOrderDTO.Draft {
        let response = try await org.call(.POST, "\(orders)/\(id)/draft", body: PurchaseOrderAmendmentDTO(closeReason: closeReason), token: token)
        try #require(response.status == .ok, "\(response.body.string)")
        return try #require(try await get(id).draft)
    }

    func approve(_ response: TestingHTTPResponse, token: String) async throws -> TestingHTTPResponse {
        let id = try #require(try response.content.decode(GetApprovalRequestDTO.self).id)
        return try await org.call(.POST, "approval-requests/\(id)/approve", token: token)
    }

    func approved(_ response: TestingHTTPResponse, token: String) async throws -> GetApprovalRequestDTO {
        let response = try await approve(response, token: token)
        try #require(response.status == .ok, "\(response.body.string)")
        return try response.content.decode(GetApprovalRequestDTO.self)
    }

    func policy(min: String? = nil, max: String? = nil, containsTwoWay: Bool? = nil, stages: [ApprovalStageDTO] = []) async throws {
        let change = ProposedChange.approvalPolicyCreate(.init(
            name: UUID().uuidString, permission: Permission.purchaseOrderIssue.rawValue, fields: [],
            currency: min == nil && max == nil ? nil : "USD", minAmount: min, maxAmount: max,
            containsTwoWay: containsTwoWay, stages: stages
        ))
        _ = try await db.auditedTransaction(AuditContext(actorType: .system)) { db in
            try await change.apply(on: db, actorID: org.requester.requireID(), organizationID: org.organizationID)
        }
    }

    func person(
        _ name: String, _ permissions: [Permission] = Permission.companyLevel, companyID: UUID? = nil, kind: UserKind = .person
    ) async throws -> (user: User, token: String) {
        let subject = "\(name)-\(org.organizationID)"
        let user = try await createMember(on: db, organizationID: org.organizationID, email: "\(subject)@example.com",
                                          subject: subject, permissions: [], kind: kind)
        if kind == .service {
            try await ServiceAccount(id: user.requireID(), organizationID: org.organizationID, ownerID: org.requester.requireID(),
                                     description: nil, createdByID: org.requester.requireID()).create(on: db)
        }
        try await createAccess(db, org.organizationID, permissions: permissions, companies: [companyID ?? org.companyID], members: [user])
        return (user, try await signAccessToken(on: org.app, subject: subject))
    }

    func stage(_ required: Int = 1, _ members: User...) async throws -> ApprovalStageDTO {
        let group = try await createAccess(db, org.organizationID, level: .organization, permissions: [], companies: [], members: members)
        return .init(slots: [.init(groupId: group, required: required)])
    }

    /// Replaces the company's rules through an independent approver.
    func setRules(_ rules: [[Duty]], version: Int = 0) async throws {
        let reviewer = try await person("reviewer\(version)", [.procurementDutyRuleUpdate])
        let held = try await org.call(.PUT, self.rules, body: DutyRulesDTO(expectedVersion: version, rules: rules))
        try #require(held.status == .accepted, "\(held.body.string)")
        let approved = try await approved(held, token: reviewer.token)
        try #require(approved.status == "applied", "\(approved.failureReason ?? "")")
    }
}

extension LedgerHTTPFixture {
    fileprivate func seedPurchasingAccount() async throws -> UUID {
        let account = GLAccount(organizationID: organizationID, draft: .init(code: "6000", name: "Supplies", type: .expense, isControl: false))
        try await account.create(on: app.db)
        return try account.requireID()
    }
}
