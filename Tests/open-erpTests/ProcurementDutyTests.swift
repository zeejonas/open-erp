@testable import open_erp
import Fluent
import SQLKit
import Testing
import VaporTesting

extension OpenERPTests {
    @Test func dutyChainRules() {
        let alice = UUID(), bob = UUID(), cara = UUID()
        let pair: [[Duty]] = [[.poWrite, .poApprove]], triple: [[Duty]] = [[.vendorWrite, .poWrite, .poApprove]]
        let drafted = DutyChain(actors: [.vendorWrite: [alice], .poWrite: [alice, bob]])
        #expect(drafted.violatedRule(in: pair) == nil)
        #expect(drafted.violatedRule(in: pair, approving: bob) == pair[0])
        #expect(drafted.violatedRule(in: pair, approving: cara) == nil)
        #expect(drafted.violatedRule(in: triple, approving: bob) == nil)
        #expect(drafted.violatedRule(in: triple, approving: alice) == triple[0])
        #expect(drafted.violatedRule(in: [[.vendorWrite, .poWrite]]) == [.vendorWrite, .poWrite])
        let skipped = DutyChain(actors: drafted.actors, skipped: [.poApprove])
        #expect(skipped.violatedRule(in: triple) == triple[0])
        #expect(skipped.violatedRule(in: pair) == nil)
        let approved = DutyChain(actors: [.vendorWrite: [alice], .poWrite: [bob], .poApprove: [cara, bob]])
        #expect(approved.violatedRule(in: triple) == nil)
        #expect(approved.violatedRule(in: triple + pair) == pair[0])
        #expect(approved.violatedRule(in: pair, approving: cara) == nil)
    }

    @Test func procurementDutyRuleGovernance() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app), org = po.org
            let pair: [[Duty]] = [[.poWrite, .poApprove]]
            let proposal = DutyRulesDTO(expectedVersion: 0, rules: pair)
            func current() async throws -> DutyRuleSet { try await org.call(.GET, po.rules).content.decode(DutyRuleSet.self) }
            #expect(try await current() == DutyRuleSet(version: 0, rules: []))

            let west = try await createCompany(app.db, org.organizationID, "WEST")
            let wrongCompany = try await po.person("west", companyID: west)
            #expect(try await org.call(.PUT, po.rules, body: proposal, token: wrongCompany.token).status == .forbidden)
            #expect(try await org.call(.PUT, po.rules, body: proposal).status == .conflict)
            #expect(try await ApprovalRequest.query(on: app.db).count() == 0)
            let bot = try await po.person("bot", kind: .service)
            #expect(try await org.call(.PUT, po.rules, body: proposal, token: bot.token).status == .forbidden)
            #expect(try await org.call(.PUT, po.rules, body: proposal).status == .conflict)

            let bob = try await po.person("bob", [.procurementDutyRuleUpdate])
            for rules: [[Duty]] in [[[.poWrite]], [[.poWrite, .poWrite]], pair + [[.poApprove, .poWrite]]] {
                #expect(try await org.call(.PUT, po.rules, body: DutyRulesDTO(expectedVersion: 0, rules: rules)).status == .badRequest)
            }
            #expect(try await org.call(.PUT, po.rules, body: UnknownDuty()).status == .badRequest)
            #expect(try await org.call(.PUT, po.rules, body: DutyRulesDTO(expectedVersion: 1, rules: pair)).status == .conflict)

            let first = try await org.call(.PUT, po.rules, body: proposal)
            let rival = try await org.call(.PUT, po.rules, body: DutyRulesDTO(expectedVersion: 0, rules: [[.vendorWrite, .poWrite]]))
            try #require(first.status == .accepted && rival.status == .accepted)
            let requestID = try #require(try first.content.decode(GetApprovalRequestDTO.self).id)
            for token in [org.requesterToken, wrongCompany.token, org.approverToken] {
                #expect(try await po.approve(first, token: token).status == .forbidden)
            }
            try await createAccess(app.db, org.organizationID, level: .organization, permissions: [.approvalOverrideCreate], companies: [], members: [org.approver])
            #expect(try await org.call(.POST, "approval-requests/\(requestID)/override", body: ApprovalOverrideDTO(reason: "Urgent"), token: org.approverToken).status == .conflict)
            await #expect {
                try await ApprovalActions.override(
                    requestID: requestID, organizationID: org.organizationID, reason: "Urgent", operatorName: "Pat", actorID: nil,
                    context: AuditContext(actorType: .operator, actorName: "Pat"), on: app.db)
            } throws: { ($0 as? any AbortError)?.status == .conflict }
            #expect(try await current().version == 0)

            async let a = po.approve(first, token: bob.token)
            async let b = po.approve(rival, token: bob.token)
            let outcomes = try await [a, b].map { try $0.content.decode(GetApprovalRequestDTO.self).status }
            #expect(outcomes.sorted() == ["applied", "failed"])
            #expect(try await current().version == 1)

            let removal = try await org.call(.PUT, po.rules, body: DutyRulesDTO(expectedVersion: 1, rules: []))
            #expect(removal.status == .accepted)
            #expect(try await current().rules.count == 1)
            #expect(try await po.approve(removal, token: bob.token).status == .ok)
            #expect(try await current() == DutyRuleSet(version: 2, rules: []))
            let history = try await ProcurementDutyRuleVersion.query(on: app.db).filter(\.$companyID == org.companyID).all()
            #expect(history.count == 2 && history.allSatisfy { $0.approvalRequestID != nil })
            #expect(try await org.call(.GET, "companies/\(west)/procurement-duty-rules", token: wrongCompany.token).content.decode(DutyRuleSet.self).version == 0)
            let sql = try app.db.requireSQL()
            for statement: SQLQueryString in ["UPDATE procurement_duty_rule_versions SET rule_set = rule_set", "DELETE FROM procurement_duty_rule_versions"] {
                await #expect(throws: (any Error).self) { try await sql.raw(statement).run() }
            }
        }
    }

    @Test func dutyRulesApplyToOneChain() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app), org = po.org
            let alice = try org.requester.requireID(), cara = try org.approver.requireID()
            let bob = try await po.person("bob")
            try await po.policy(max: "100")
            try await po.policy(min: "100", stages: [po.stage(1, org.requester, bob.user, org.approver)])
            try await po.setRules([[.vendorWrite, .poWrite, .poApprove]])

            // Alice wrote the vendor, so a skipped approval leaves her both remaining duties.
            let hers = try await po.order()
            try await expectConflict(po.issue(hers.id, token: bob.token), naming: "vendor.write")
            let his = try await po.order(token: bob.token)
            let issued = try await po.issue(his.id)
            try #require(issued.status == .ok, "\(issued.body.string)")
            let skipped = try #require(try await PurchaseOrderRevision.find(his.draft?.id, on: app.db)?.dutyEvidence)
            #expect(skipped.vendorWriters == [alice] && skipped.skipped == [.poApprove] && skipped.approvers.isEmpty && skipped.ruleVersion == 1)

            // Pending approval keeps the third duty, which someone else can perform.
            let large = try await po.order([po.line(quantity: "100")])
            let held = try await po.issue(large.id, token: bob.token)
            try #require(held.status == .accepted, "\(held.body.string)")
            #expect(try await po.approve(held, token: org.requesterToken).status == .forbidden)
            #expect(try await po.approve(held, token: org.approverToken).status == .ok)
            let largeDraftID = try #require(large.draft?.id)
            let action = try #require(try await DocumentAction.query(on: app.db).filter(\.$kind == .approve).first())
            #expect(action.revisionID == largeDraftID && action.actorID == cara && action.dutyRuleVersion == 1 && action.approvalDecisionID != nil)

            // A vendor writer cannot approve against the version they changed, and other orders are unaffected.
            try await po.setRules([[.vendorWrite, .poApprove]], version: 1)
            try await createAccess(app.db, org.organizationID, level: .organization, permissions: [.vendorUpdate], companies: [], members: [org.approver])
            #expect(try await org.call(.PATCH, "vendors/\(po.vendorID)", body: VendorPatchDTO(dbaName: "Alias"), token: org.approverToken).status == .ok)
            let next = try await po.order([po.line(quantity: "100")])
            let heldNext = try await po.issue(next.id)
            try #require(heldNext.status == .accepted, "\(heldNext.body.string)")
            #expect(try await po.approve(heldNext, token: org.approverToken).status == .forbidden)
            #expect(try await po.approve(heldNext, token: bob.token).status == .ok)

            // The only rule left has one applicable duty when approval is skipped.
            try await po.setRules([[.poWrite, .poApprove]], version: 2)
            #expect(try await po.issue(hers.id).status == .ok)

            // Each issue has its own writers: Alice wrote the first, Bob alone the amendment.
            _ = try await po.amend(large.id, token: bob.token)
            let amended = try await po.issue(large.id, token: bob.token)
            try #require(amended.status == .accepted, "\(amended.body.string)")
            #expect(try await po.approve(amended, token: org.requesterToken).status == .ok)
            let history = try await PurchaseOrderRevision.issued(large.id, on: app.db).sort(\.$revision).all().compactMap(\.dutyEvidence)
            #expect(history.map(\.orderWriters) == [[alice], [try bob.user.requireID()]])
            #expect(history.map(\.approvers) == [[cara], [alice]] && history.map(\.ruleVersion) == [1, 3])
        }
    }

    @Test func machineDraftsAndImportsNeedPeople() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app), org = po.org
            let alice = try org.requester.requireID()
            let bot = try await po.person("bot", kind: .service)
            try await po.policy(max: "100")
            try await po.policy(min: "100", stages: org.oneStage)

            let machine = try await po.order(token: bot.token)
            #expect(try await po.draft(machine.id).needsAdoption == true)
            #expect(try await po.issue(machine.id, adopt: true, token: bot.token).status == .forbidden)
            try await expectConflict(po.issue(machine.id), naming: "adopt")
            #expect(try await po.issue(machine.id, adopt: true).status == .ok)
            let machineID = try #require(machine.draft?.id)
            let evidence = try #require(try await PurchaseOrderRevision.find(machineID, on: app.db)?.dutyEvidence)
            #expect(evidence.orderWriters == [alice])
            let kinds = try await DocumentAction.query(on: app.db).filter(\.$revisionID == machineID).sort(\.$createdAt).all()
            #expect(kinds.map(\.kind) == [.machineWrite, .adopt])
            #expect(try kinds[0].actorID == bot.user.requireID())

            let large = [po.line(quantity: "100")]
            let order = try await po.order(large, token: bot.token)
            let held = try await po.issue(order.id, adopt: true)
            try #require(held.status == .accepted)
            #expect(try await po.replace(order.id, po.get(order.id).draft, large, token: bot.token).status == .ok)
            #expect(try await org.approve(held).status == "failed")
            try await expectConflict(po.issue(order.id), naming: "adopt")
            let resubmitted = try await po.issue(order.id, adopt: true)
            try #require(resubmitted.status == .accepted)
            #expect(try await org.approve(resubmitted).status == "applied")

            // Incomplete imported history stays unknown, and someone has to review the first issue.
            let small = try await po.order(importSource: "Legacy ERP")
            try await expectConflict(po.issue(small.id), naming: "imported")
            let imported = try await po.order(large, importSource: "Legacy ERP")
            let review = try await po.issue(imported.id)
            try #require(review.status == .accepted)
            #expect(try await org.approve(review).status == "applied")
            let unknown = try #require(try await PurchaseOrderRevision.find(imported.draft?.id, on: app.db)?.dutyEvidence)
            #expect(unknown.unknown == [.poWrite] && unknown.skipped.isEmpty && unknown.orderWriters == [alice])
            #expect(try await po.get(imported.id).importSource == "Legacy ERP")
            _ = try await po.amend(imported.id)
            #expect(try await po.replace(imported.id, po.get(imported.id).draft, [po.line()]).status == .ok)
            #expect(try await po.issue(imported.id).status == .ok)
        }
    }
}

private struct UnknownDuty: Content {
    var expectedVersion = 0
    var rules = [["po.write", "po.receive"]]
}
