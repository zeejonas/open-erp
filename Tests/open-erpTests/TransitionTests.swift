@testable import open_erp
import Fluent
import Foundation
import Testing
import VaporTesting

// No permission has approval mode `required` yet, so `company_access:read` stands in for a transition
// and renaming a company stands in for moving a document.

private let organizationID = UUID(), companyID = UUID(), groupID = UUID()
private let oneStage = [ApprovalStageDTO(slots: [ApprovalSlotDTO(groupId: groupID, required: 1)])]

private func definition(
    currency: String? = nil, min: String? = nil, max: String? = nil, stages: [ApprovalStageDTO] = oneStage
) -> ApprovalPolicyDefinition {
    ApprovalPolicyDefinition(
        name: "Policy", permission: Permission.companyAccessRead.rawValue, fields: [], companyId: nil,
        currency: currency, minAmount: min, maxAmount: max, stages: stages)
}

private func activePolicy(
    _ name: String, organization: UUID = organizationID, permission: Permission = .companyAccessRead, company: UUID? = nil,
    currency: String? = nil, min: Decimal? = nil, max: Decimal? = nil, staged: Bool = true
) -> ApprovalPolicy {
    let policy = ApprovalPolicy(
        organizationID: organization, name: name, permission: permission.rawValue, fields: [], companyID: company,
        currency: currency, minAmount: min, maxAmount: max, currentVersion: 1, createdByID: nil)
    policy.$slots.value = staged
        ? [ApprovalPolicySlot(organizationID: organization, policyID: UUID(), stage: 1, groupID: groupID, required: 1, createdByID: nil)]
        : []
    return policy
}

/// The outcome, followed by the names of the policies that decided it.
private func evaluate(_ amount: String, _ currency: String = "USD", _ policies: ApprovalPolicy...) -> [String] {
    let transition = Transition(
        organizationID: organizationID, permission: .companyAccessRead, companyID: companyID,
        amount: Decimal(string: amount)!, currency: currency)
    switch transition.evaluate(policies) {
    case .rejected: return ["rejected"]
    case .allowed(let matches): return ["allowed"] + matches.map(\.name)
    case .held(let matches): return ["held"] + matches.map(\.name)
    }
}

@Test func transitionEvaluation() {
    let below = activePolicy("below", currency: "USD", max: 1000)
    let from = activePolicy("from", currency: "USD", min: 1000)
    let high = activePolicy("high", currency: "USD", min: 5000)
    #expect(evaluate("1500", "USD", below, high) == ["rejected"], "gap between ranges")
    #expect(evaluate("1000.0000", "USD", below, from) == ["held", "from"])
    #expect(evaluate("999.9999", "USD", below, from) == ["held", "below"])
    #expect(evaluate("6000", "USD", below, from, high) == ["held", "from", "high"], "every match applies")
    #expect(evaluate("100", "EUR", below, from) == ["rejected"], "other currency")
    #expect(evaluate("100", "EUR", activePolicy("any")) == ["held", "any"])

    let automatic = activePolicy("automatic", currency: "USD", max: 1000, staged: false)
    let anyAmount = activePolicy("anyAmount", staged: false)
    let local = activePolicy("local", company: companyID)
    #expect(evaluate("0", "USD", automatic) == ["allowed", "automatic"])
    #expect(evaluate("100", "USD", automatic, anyAmount) == ["allowed", "automatic", "anyAmount"])
    #expect(evaluate("100", "USD", anyAmount, local) == ["held", "anyAmount", "local"])
    #expect(evaluate("-1", "USD", automatic, anyAmount) == ["rejected"], "negative amount")

    #expect(evaluate("100", "USD", activePolicy("other", company: UUID(), staged: false)) == ["rejected"], "other company")
    #expect(evaluate("100", "USD", activePolicy("other", organization: UUID(), staged: false)) == ["rejected"], "other organization")
    #expect(evaluate("100", "USD", activePolicy("other", permission: .companyUpdate, staged: false)) == ["rejected"], "other permission")
    #expect(evaluate("100") == ["rejected"], "no policies")
}

@Test func transitionPolicyRules() throws {
    let valid = [
        definition(), definition(stages: []), definition(currency: "USD", min: "0"),
        definition(currency: "USD", max: "999999999999999.9999"),
        definition(currency: "USD", min: "999.9999", max: "1000", stages: []),
    ]
    for policy in valid {
        try validateTransitionRules(policy, mode: .required)
    }

    func expectRejected(_ policy: ApprovalPolicyDefinition, mode: ApprovalMode = .required, naming text: String) {
        let error = #expect(throws: Abort.self) { try validateTransitionRules(policy.normalized(), mode: mode) }
        #expect(error?.status == .badRequest)
        #expect(error?.reason.contains(text) == true, "\(error?.reason ?? "") should name \(text)")
    }
    for amount in ["12abc", "1e3", "-1", "+1", " 5", "5 ", "", ".5", "5.", "1.00000", "1,000", "1000000000000000", "٣", "NaN"] {
        expectRejected(definition(currency: "USD", min: amount), naming: "minAmount")
        expectRejected(definition(currency: "USD", max: amount), naming: "maxAmount")
    }
    for currency in ["usd", "US", "USDX", "U1D", ""] {
        expectRejected(definition(currency: currency, min: "1"), naming: "currency")
    }
    expectRejected(definition(min: "1"), naming: "currency")
    expectRejected(definition(max: "1"), naming: "currency")
    expectRejected(definition(currency: "USD"), naming: "amount")
    for (min, max) in [("5", "5"), ("5.0", "5"), ("10", "9")] {
        expectRejected(definition(currency: "USD", min: min, max: max), naming: "less than")
    }

    try validateTransitionRules(definition(), mode: .optional)
    expectRejected(definition(stages: []), mode: .optional, naming: "stage")
    for policy in [definition(currency: "USD"), definition(min: "1"), definition(max: "1")] {
        expectRejected(policy, mode: .optional, naming: "amounts")
    }
}

/// The requester's group is eligible at `east` only, and approvers include the requester.
@Test func companyLevelRequesters() {
    let requester = UUID(), other = UUID()
    let requesters = UUID(), approvers = UUID(), role = UUID()
    let east = UUID(), west = UUID()
    let stage = ApprovalStageDTO(slots: [ApprovalSlotDTO(groupId: approvers, required: 1)])
    var access = AccessSnapshot(
        groupsByMember: [requester: [requesters, approvers]],
        rolesByGroup: [requesters: [role]],
        permissionsByRole: [role: [.companyAccessRead]],
        companiesByGroup: [requesters: [east]]
    )
    func canComplete(at companyID: UUID?) -> Bool {
        access.canComplete(stage, for: .companyAccessRead, at: companyID)
    }
    #expect(!canComplete(at: east))
    #expect(canComplete(at: west), "the only approver cannot request at the policy's company")
    #expect(!canComplete(at: nil), "a requester at any company counts for a policy at all companies")

    access.groupsByMember[other] = [approvers]
    #expect(canComplete(at: east))
    #expect(canComplete(at: nil))
}

extension OpenERPTests {
    @Test("Amounts and zero stages on an optional permission are rejected over HTTP")
    func optionalPolicyAmounts() async throws {
        try await withApp { app in
            let orgID = try await createOrganization(on: app.db, code: "ACME", name: "Acme").requireID()
            _ = try await createMember(
                on: app.db, organizationID: orgID, email: "admin@example.com", subject: "admin", permissions: [.approvalPolicyCreate])
            let token = try await signAccessToken(on: app, subject: "admin")
            let group = AccessGroup(organizationID: orgID, name: "Approvers")
            try await group.create(on: app.db)
            let stages = #"[{"slots": [{"groupId": "\#(try group.requireID())", "required": 1}]}]"#

            func expectRejected(_ extra: String, stages: String, naming text: String) async throws {
                let body = #"{"name": "Roles", "permission": "role:update", "fields": [], "stages": \#(stages)\#(extra)}"#
                let response = try await app.sendRequest(.POST, "approval-policies", beforeRequest: { req in
                    authorize(&req, token: token, organizationID: orgID)
                    req.headers.contentType = .json
                    req.body = ByteBuffer(string: body)
                })
                try expectBadRequest(response, naming: text)
            }
            try await expectRejected(#", "currency": "USD", "minAmount": "1000""#, stages: stages, naming: "amounts")
            try await expectRejected("", stages: "[]", naming: "stage")
            try await expectRejected(#", "currency": "USD", "minAmount": 1000"#, stages: stages, naming: "minAmount")
            #expect(try await ApprovalPolicy.query(on: app.db).count() == 0)
        }
    }

    @Test("Policy amounts stay exact in the policy, its versions, and stale checks")
    func policyAmountsStayExact() async throws {
        try await withApp { app in
            let orgID = try await createOrganization(on: app.db, code: "ACME", name: "Acme").requireID()
            let actorID = try await createUser(on: app.db, email: "ada@example.com", subject: "ada").requireID()
            func apply(_ change: ProposedChange) async throws {
                try await app.db.auditedTransaction(.testing) { db in
                    _ = try await change.apply(on: db, actorID: actorID, organizationID: orgID)
                }
            }
            func current() async throws -> ApprovalPolicy {
                try #require(try await ApprovalPolicy.query(on: app.db, organizationID: orgID).with(\.$slots).first())
            }

            var expected = definition(currency: "USD", min: "0.0001", max: "999999999999999.9999", stages: [])
            try await apply(.approvalPolicyCreate(expected))
            let policyID = try await current().requireID()
            #expect(try await current().currentDefinition() == expected)
            // Values that lose digits or zeros when numeric and Decimal are converted carelessly.
            for amount in ["100000000", "10000.0001", "0.01", "900000000000000"] {
                let before = try await current().currentDefinition()
                var after = before
                after.minAmount = amount
                #expect(after.changedFields(from: before) == ["minAmount"])
                try await apply(.approvalPolicyUpdate(id: policyID, before: before, after: after))
                #expect(try await current().currentDefinition().minAmount == amount)
            }
            expected.minAmount = "900000000000000"
            let before = expected
            expected.currency = "EUR"
            expected.maxAmount = nil
            try await apply(.approvalPolicyUpdate(id: policyID, before: before, after: expected))
            let saved = try await current()
            #expect(saved.currentDefinition() == expected)
            #expect(saved.toGetDTO().currency == "EUR" && saved.toGetDTO().minAmount == "900000000000000" && saved.toGetDTO().maxAmount == nil)

            let versions = try await ApprovalPolicyVersion.query(on: app.db).sort(\.$version).all().map(\.definition)
            #expect(versions.map(\.minAmount) == ["0.0001", "100000000", "10000.0001", "0.01", "900000000000000", "900000000000000"])
            #expect(versions.map(\.maxAmount) == Array(repeating: "999999999999999.9999", count: 5) + [nil])
            #expect(versions.map(\.currency) == Array(repeating: "USD", count: 5) + ["EUR"])

            // The same amount written differently is not a change.
            var padded = expected
            padded.minAmount = "900000000000000.0000"
            #expect(padded.changedFields(from: expected).isEmpty)
            for change in [\ApprovalPolicyDefinition.currency, \.minAmount, \.maxAmount] {
                var stale = expected, after = expected
                stale[keyPath: change] = "1"
                after[keyPath: change] = "2"
                let error = await #expect(throws: Abort.self) {
                    try await ProposedChange.approvalPolicyUpdate(id: policyID, before: stale, after: after)
                        .check(on: app.db, organizationID: orgID)
                }
                #expect(error?.status == .conflict)
            }
        }
    }

    @Test("A rejected transition writes nothing, and an allowed one leaves applied evidence in the same transaction")
    func transitionEvidence() async throws {
        try await withApp { app in
            let org = try await TransitionOrganization(app)
            func expectNothingWritten(_ status: HTTPStatus, _ code: String = "MOVED") async throws {
                let error = await #expect(throws: (any Error).self) { try await org.submit(app, code: code) }
                #expect((error as? any AbortError)?.status == status)
                #expect(try await ApprovalRequest.query(on: app.db).count() == 0)
                #expect(try await ApprovalRequestTrack.query(on: app.db).count() == 0)
                #expect(try await BusinessEvent.query(on: app.db).count() == 0)
                #expect(try await org.companyCode(app) == "EAST")
            }
            try await expectNothingWritten(.conflict)

            let versions = try await org.addPolicy(app, stages: [], versions: 3)
            // The code of another company fails only once the change is applied.
            _ = try await createCompany(app.db, org.id, "TAKEN")
            try await expectNothingWritten(.conflict, "TAKEN")

            let approval = try await org.submit(app, code: "MOVED")
            #expect(approval.status == "applied")
            #expect(approval.permission == Permission.companyAccessRead.rawValue)
            #expect(approval.decisions.isEmpty)
            #expect(try await org.companyCode(app) == "MOVED")
            let tracks = try await ApprovalRequestTrack.query(on: app.db).all()
            #expect(tracks.map(\.$policyVersion.id) == [versions[2]])
            #expect(tracks.map(\.status) == ["approved"])
            #expect(tracks.map(\.currentStage) == [0])
        }
    }

    @Test("A held transition keeps zero-stage tracks approved and rechecks company access before it applies")
    func heldTransition() async throws {
        try await withApp { app in
            let org = try await TransitionOrganization(app)
            let automatic = try await org.addPolicy(app, stages: [], versions: 1)[0]
            let stage = ApprovalStageDTO(slots: [ApprovalSlotDTO(groupId: org.approvers, required: 1)])
            try await org.addPolicy(app, stages: [stage], versions: 1)

            let applied = try await org.submit(app, code: "FIRST")
            #expect(applied.status == "pending")
            let tracks = try await ApprovalRequestTrack.query(on: app.db).all()
            #expect(tracks.count == 2)
            for track in tracks {
                #expect(track.status == (track.$policyVersion.id == automatic ? "approved" : "pending"))
            }
            #expect(try await org.companyCode(app) == "EAST")
            #expect(try await org.approve(app, applied).status == "applied")
            #expect(try await org.companyCode(app) == "FIRST")

            let failing = try await org.submit(app, code: "SECOND")
            // The requester stays eligible elsewhere, which grants nothing at this company.
            let link = try #require(try await GroupCompany.query(on: app.db).filter(\.$company.$id == org.company).first())
            let elsewhere = try await createCompany(app.db, org.id, "ELSE")
            try await GroupCompany(organizationID: org.id, groupID: link.$group.id, companyID: elsewhere).create(on: app.db)
            try await link.delete(on: app.db)
            let failed = try await org.approve(app, failing)
            #expect(failed.status == "failed")
            #expect(failed.failureReason?.contains("company_access:read") == true)
            #expect(try await org.companyCode(app) == "FIRST")
        }
    }
}

extension AuditContext {
    fileprivate static let testing = AuditContext(actorType: .system)
}

/// An organization whose requester holds the stand-in permission at one company, and one approver.
private struct TransitionOrganization: Sendable {
    let id: UUID
    let company: UUID
    let requester: UUID
    let approvers: UUID
    let approverToken: String

    init(_ app: Application) async throws {
        id = try await createOrganization(on: app.db, code: "ACME", name: "Acme").requireID()
        company = try await createCompany(app.db, id, "EAST")
        let user = try await createMember(on: app.db, organizationID: id, email: "req@example.com", subject: "req", permissions: [])
        requester = try user.requireID()
        try await createAccess(app.db, id, companies: [company], members: [user])
        let approver = try await createMember(on: app.db, organizationID: id, email: "app@example.com", subject: "app", permissions: [])
        approvers = try await createAccess(app.db, id, permissions: [], companies: [], members: [approver])
        approverToken = try await signAccessToken(on: app, subject: "app")
    }

    /// Returns the version IDs in order; the last one is current.
    @discardableResult
    func addPolicy(_ app: Application, stages: [ApprovalStageDTO], versions: Int) async throws -> [UUID] {
        let policy = ApprovalPolicy(
            organizationID: id, name: "\(UUID())", permission: Permission.companyAccessRead.rawValue, fields: [],
            companyID: nil, currentVersion: versions, createdByID: nil)
        try await policy.create(on: app.db)
        try await replacePolicySlots(for: policy, stages: stages, actorID: requester, on: app.db)
        var ids: [UUID] = []
        for number in 1...versions {
            let version = ApprovalPolicyVersion(
                organizationID: id, policyID: try policy.requireID(), version: number,
                definition: definition(stages: stages), createdByID: requester)
            try await version.create(on: app.db)
            ids.append(try version.requireID())
        }
        return ids
    }

    func submit(_ app: Application, code: String) async throws -> GetApprovalRequestDTO {
        let current = try #require(try await Company.find(company, on: app.db))
        let change = ProposedChange.companyUpdate(
            id: company, before: .init(code: current.code, name: current.name), after: .init(code: code, name: current.name))
        let transition = Transition(
            organizationID: id, permission: .companyAccessRead, companyID: company, amount: 100, currency: "USD")
        return try await app.db.auditedTransaction(.testing) { db in
            try await submitTransition(transition, change: change, requesterID: requester, on: db)
        }
    }

    func approve(_ app: Application, _ approval: GetApprovalRequestDTO) async throws -> GetApprovalRequestDTO {
        let requestID = try #require(approval.id)
        let response = try await app.sendRequest(.POST, "approval-requests/\(requestID)/approve", beforeRequest: { req in
            authorize(&req, token: approverToken, organizationID: id)
        })
        return try response.content.decode(GetApprovalRequestDTO.self)
    }

    func companyCode(_ app: Application) async throws -> String? {
        try await Company.find(company, on: app.db)?.code
    }
}
