@testable import open_erp
import Fluent
import SQLKit
import Testing
import VaporTesting

extension OpenERPTests {
    @Test
    func chartOfAccounts() async throws {
        try await withApp { app in
            let ledger = try await LedgerHTTPFixture(app)
            let other = try await LedgerHTTPFixture(app, code: "OTHER")
            let liability = GLAccountDraft(code: "2000", name: "Payables", type: .liability, isControl: true)
            let created = try await ledger.call(.POST, "gl-accounts", body: liability)
            try #require(created.status == .ok)
            let account = try created.content.decode(GLAccountDTO.self)
            #expect(account.active && account.isControl && account.type == .liability)
            let path = "gl-accounts/\(account.id)"
            #expect(try await ledger.call(.GET, path).status == .ok)
            #expect(try await ledger.call(.POST, "gl-accounts", body: liability).status == .conflict)
            #expect(try await other.call(.POST, "gl-accounts", body: liability).status == .ok)
            #expect(try await other.call(.GET, path).status == .notFound)
            #expect(try await other.call(.PATCH, path, body: PatchGLAccountDTO(active: false)).status == .notFound)
            #expect(try await ledger.call(.POST, "gl-accounts", body: liability, token: ledger.approverToken).status == .forbidden)
            let foreignChild = GLAccountDraft(code: "2100", name: "Child", type: .liability, parentId: account.id, isControl: false)
            #expect(try await other.call(.POST, "gl-accounts", body: foreignChild).status == .badRequest)

            let cash = GLAccountDraft(code: "1000", name: "Cash", type: .asset, isControl: false)
            #expect(try await ledger.call(.POST, "gl-accounts", body: cash).status == .ok)
            let renamed = try await ledger.call(.PATCH, path, body: PatchGLAccountDTO(name: "Trade payables"))
            #expect(renamed.status == .ok)
            let listed = try await ledger.call(.GET, "gl-accounts")
            #expect(try listed.content.decode(Page<GLAccountDTO>.self).items.map(\.code) == ["2000", "1000"])
            let filtered = try await ledger.call(.GET, "gl-accounts", query: "code=200&name=trade&type=liability&active=true")
            #expect(try filtered.content.decode(Page<GLAccountDTO>.self).items.map(\.id) == [account.id])
            #expect(try await ledger.call(.GET, "gl-accounts", query: "sort=name").status == .badRequest)

            try await ledger.policy(.glAccountCreate, stages: ledger.oneStage)
            let heldCreate = try await ledger.call(.POST, "gl-accounts", body: GLAccountDraft(
                code: "3000", name: "Equity", type: .equity, isControl: false
            ))
            try #require(heldCreate.status == .accepted)
            #expect(try await GLAccount.query(on: app.db, organizationID: ledger.organizationID).count() == 2)
            #expect(try await ledger.approve(heldCreate).status == "applied")

            try await ledger.policy(.glAccountUpdate, fields: ["active"], stages: ledger.oneStage)
            let held = try await ledger.call(.PATCH, path, body: PatchGLAccountDTO(active: false))
            try #require(held.status == .accepted)
            #expect(try await GLAccount.find(account.id, on: app.db)?.active == true)
            let duplicate = try await ledger.call(.PATCH, path, body: PatchGLAccountDTO(active: false))
            try #require(duplicate.status == .accepted)
            #expect(try await ledger.approve(held).status == "applied")
            #expect(try await ledger.approve(duplicate).status == "failed")
            #expect(try await GLAccount.find(account.id, on: app.db)?.active == false)
        }
    }

    @Test
    func fiscalPeriodsAreContiguousAndCompanyScoped() async throws {
        try await withApp { app in
            let ledger = try await LedgerHTTPFixture(app)
            let other = try await LedgerHTTPFixture(app, code: "OTHER")
            let second = try await createCompany(app.db, ledger.organizationID, "SECOND")
            let ungranted = try await createCompany(app.db, ledger.organizationID, "UNGRANTED")
            try await createAccess(app.db, ledger.organizationID, permissions: [.fiscalPeriodCreate], companies: [second], members: [ledger.requester])
            try await ledger.policy(.fiscalPeriodCreate, companyID: second, stages: ledger.oneStage)
            let january = try periodDraft("January", "2026-01-01", "2026-01-31")
            let first = try await ledger.call(.POST, ledger.periods, body: january)
            try #require(first.status == .ok)
            let id = try first.content.decode(FiscalPeriodDTO.self).id
            let held = try await ledger.call(.POST, "companies/\(second)/fiscal-periods", body: january)
            #expect(held.status == .accepted)
            let gap = try periodDraft("Gap", "2026-02-02", "2026-02-28")
            let overlap = try periodDraft("Overlap", "2026-01-31", "2026-02-28")
            for invalid in [gap, overlap] {
                #expect(try await ledger.call(.POST, ledger.periods, body: invalid).status == .conflict)
            }
            let next = try periodDraft("February", "2026-02-01", "2026-02-28")
            let rival = try periodDraft("Concurrent", "2026-02-01", "2026-02-28")
            async let a = ledger.call(.POST, ledger.periods, body: next)
            async let b = ledger.call(.POST, ledger.periods, body: rival)
            let results = try await [a.status, b.status]
            #expect(results.map(\.code).sorted() == [200, 409])

            let list = try await ledger.call(.GET, ledger.periods, query: "status=open")
            let items = try list.content.decode(Page<FiscalPeriodDTO>.self).items
            #expect(items.count == 2)
            #expect(items.last?.id == id)
            #expect(try await ledger.call(.GET, ledger.periods, query: "status=closed").content.decode(Page<FiscalPeriodDTO>.self).items.isEmpty)
            #expect(try await ledger.call(.GET, "companies/\(ungranted)/fiscal-periods").status == .forbidden)
            #expect(try await ledger.call(.POST, other.periods, body: january).status == .forbidden)
        }
    }

    @Test
    func fiscalPeriodTransitionsApplyOrHoldAndRecheckAccess() async throws {
        try await withApp { app in
            let ledger = try await LedgerHTTPFixture(app)
            let period = try await ledger.seedPeriod()
            let id = try period.requireID()
            let close = "\(ledger.periods)/\(id)/close", reopen = "\(ledger.periods)/\(id)/reopen"
            #expect(try await ledger.call(.POST, close).status == .conflict)
            try await ledger.policy(.fiscalPeriodClose, companyID: ledger.companyID)
            let closed = try await ledger.call(.POST, close)
            #expect(closed.status == .ok)
            #expect(try closed.content.decode(GetApprovalRequestDTO.self).status == "applied")
            #expect(try await ledger.call(.POST, close).status == .conflict)
            #expect(try await ledger.call(.POST, reopen).status == .conflict)
            #expect(try await ledger.call(.POST, close, token: ledger.approverToken).status == .forbidden)
            let other = try await createCompany(app.db, ledger.organizationID, "OTHER")
            let otherPeriod = FiscalPeriod(organizationID: ledger.organizationID, companyID: other,
                draft: try periodDraft("January", "2026-01-01", "2026-01-31"))
            try await otherPeriod.create(on: app.db)
            #expect(try await ledger.call(.POST, "\(ledger.periods)/\(otherPeriod.requireID())/close").status == .notFound)

            try await ledger.policy(.fiscalPeriodReopen, stages: ledger.oneStage)
            let held = try await ledger.call(.POST, reopen)
            try #require(held.status == .accepted)
            let approval = try held.content.decode(GetApprovalRequestDTO.self)
            #expect(try await ledger.call(.POST, "approval-requests/\(try #require(approval.id))/approve").status == .forbidden)
            #expect(try await FiscalPeriod.find(id, on: app.db)?.status == .closed)
            #expect(try await ledger.approve(held).status == "applied")
            #expect(try await FiscalPeriod.find(id, on: app.db)?.status == .open)

            #expect(try await ledger.call(.POST, close).status == .ok)
            let losesAccess = try await ledger.call(.POST, reopen)
            try #require(losesAccess.status == .accepted)
            try await GroupCompany.query(on: app.db).filter(\.$group.$id == ledger.companyGroupID).delete()
            let failed = try await ledger.approve(losesAccess)
            #expect(failed.status == "failed")
            #expect(try await FiscalPeriod.find(id, on: app.db)?.status == .closed)
        }
    }
}

func periodDraft(_ name: String, _ start: String, _ end: String) throws -> FiscalPeriodDraft {
    try .init(name: name, startDate: #require(CalendarDate(start)), endDate: #require(CalendarDate(end)))
}

struct LedgerHTTPFixture: Sendable {
    let app: Application
    let organizationID: UUID
    let companyID: UUID
    let companyGroupID: UUID
    let requester: User
    let approver: User
    let requesterToken: String
    let approverToken: String
    let approverGroupID: UUID

    var periods: String { "companies/\(companyID)/fiscal-periods" }
    var entries: String { "companies/\(companyID)/gl-entries" }
    var oneStage: [ApprovalStageDTO] {
        [.init(slots: [.init(groupId: approverGroupID, required: 1)])]
    }

    init(_ app: Application, code: String = "LEDGER", organizationPermissions: [Permission]? = nil,
         companyPermissions: [Permission]? = nil, currency: String = "USD") async throws {
        self.app = app
        let db = app.db
        organizationID = try await createOrganization(on: db, code: code, name: code).requireID()
        let company = Company(code: "MAIN", name: "Main", baseCurrency: currency, organizationID: organizationID,
                              createdBy: nil, updatedBy: nil, deletedBy: nil)
        try await company.create(on: db)
        companyID = try company.requireID()
        requester = try await createMember(on: db, organizationID: organizationID, email: "\(code)-req@example.com",
            subject: "\(code)-req", permissions: organizationPermissions ?? Permission.organizationLevel)
        approver = try await createMember(on: db, organizationID: organizationID, email: "\(code)-app@example.com",
            subject: "\(code)-app", permissions: [])
        companyGroupID = try await createAccess(db, organizationID, permissions: companyPermissions ?? Permission.companyLevel,
                                                companies: [companyID], members: [requester])
        approverGroupID = try await createAccess(db, organizationID, level: .organization, permissions: [],
                                                companies: [], members: [requester, approver])
        requesterToken = try await signAccessToken(on: app, subject: "\(code)-req")
        approverToken = try await signAccessToken(on: app, subject: "\(code)-app")
    }

    func call(
        _ method: HTTPMethod, _ path: String, body: (any Content)? = nil, query: String? = nil, token: String? = nil
    ) async throws -> TestingHTTPResponse {
        try await app.sendRequest(method, path, beforeRequest: { req in
            authorize(&req, token: token ?? requesterToken, organizationID: organizationID)
            if let body { try req.content.encode(body) }
            if let query { req.url.query = query }
        })
    }

    func policy(
        _ permission: Permission, companyID: UUID? = nil, fields: [String] = [],
        currency: String? = nil, min: String? = nil, max: String? = nil, stages: [ApprovalStageDTO] = []
    ) async throws {
        let change = ProposedChange.approvalPolicyCreate(.init(
            name: UUID().uuidString, permission: permission.rawValue, fields: fields, companyId: companyID,
            currency: currency, minAmount: min, maxAmount: max, stages: stages
        ))
        _ = try await app.db.auditedTransaction(AuditContext(actorType: .system)) { db in
            try await change.apply(on: db, actorID: requester.requireID(), organizationID: organizationID)
        }
    }

    func approve(_ response: TestingHTTPResponse) async throws -> GetApprovalRequestDTO {
        let approval = try response.content.decode(GetApprovalRequestDTO.self)
        let result = try await call(.POST, "approval-requests/\(try #require(approval.id))/approve", token: approverToken)
        try #require(result.status == .ok)
        return try result.content.decode(GetApprovalRequestDTO.self)
    }

    func seedPeriod() async throws -> FiscalPeriod {
        let period = FiscalPeriod(organizationID: organizationID, companyID: companyID,
            draft: try periodDraft("January", "2026-01-01", "2026-01-31"))
        try await period.create(on: app.db)
        return period
    }
}
