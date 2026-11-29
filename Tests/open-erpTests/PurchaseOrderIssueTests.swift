@testable import open_erp
import Fluent
import SQLKit
import Testing
import VaporTesting

extension OpenERPTests {
    @Test func purchaseOrderPolicyCondition() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app), org = po.org
            let old = #"{"name":"Old","permission":"purchase_order:issue","fields":[],"stages":[]}"#
            #expect(try JSONDecoder().decode(ApprovalPolicyDefinition.self, from: Data(old.utf8)).containsTwoWay == nil)
            let invalid = [
                #"{"name":"A","permission":"gl_entry:post","fields":[],"stages":[],"containsTwoWay":true}"#,
                #"{"name":"B","permission":"purchase_order:issue","fields":[],"stages":[],"containsTwoWay":"true"}"#,
                #"{"name":"C","permission":"purchase_order:create","fields":[],"stages":[]}"#,
            ]
            for body in invalid {
                let response = try await app.sendRequest(.POST, "approval-policies", beforeRequest: { req in
                    authorize(&req, token: org.requesterToken, organizationID: org.organizationID)
                    req.headers.contentType = .json
                    req.body = .init(string: body)
                })
                #expect(response.status == .badRequest, "\(response.body.string)")
            }
            #expect(try await ApprovalPolicyVersion.query(on: app.db).count() == 0)

            try await po.policy(containsTwoWay: false)
            let mixed = [po.line(), po.line(policy: .twoWay)]
            let twoWay = try await po.order(mixed)
            try await expectConflict(po.issue(twoWay.id), naming: "No approval policy")
            #expect(try await po.issue(po.order().id).status == .ok)
            try await po.policy()
            try await po.policy(containsTwoWay: true, stages: org.oneStage)
            let held = try await po.issue(twoWay.id)
            try #require(held.status == .accepted)
            let request = try held.content.decode(GetApprovalRequestDTO.self)
            #expect(request.tracks.map(\.status).sorted() == ["approved", "pending"])

            // A held request keeps the policy version it was submitted under.
            let policy = try #require(try await ApprovalPolicy.query(on: app.db).filter(\.$containsTwoWay == true).first())
            let current = try #require(try await ApprovalPolicyVersion.query(on: app.db).filter(\.$policy.$id == policy.requireID()).first())
            let before = current.definition
            var after = before
            after.containsTwoWay = nil
            let change = try ProposedChange.approvalPolicyUpdate(id: policy.requireID(), before: before, after: after)
            #expect(change.changedFields() == ["containsTwoWay"])
            _ = try await app.db.auditedTransaction(AuditContext(actorType: .system)) { db in
                try await change.apply(on: db, actorID: org.requester.requireID(), organizationID: org.organizationID)
            }
            let policyID = try policy.requireID()
            let versions = try await ApprovalPolicyVersion.query(on: app.db).filter(\.$policy.$id == policyID).sort(\.$version).all()
            #expect(versions.map(\.definition.containsTwoWay) == [true, nil])
            #expect(request.tracks.contains { $0.policyVersionId == versions[0].id })
            #expect(try await org.approve(held).status == "applied")
            #expect(try await po.issue(po.order().id).status == .accepted)
        }
    }

    @Test func purchaseOrderApprovalsCountOnlyEligiblePeople() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app), org = po.org
            let bob = try await po.person("bob")
            let rules: [[Duty]] = [[.poWrite, .poApprove]]
            try await po.policy(stages: [po.stage(1, org.requester, bob.user, org.approver)])
            try await po.setRules(rules)
            let order = try await po.order()
            let held = try await po.issue(order.id, token: bob.token)
            try #require(held.status == .accepted, "\(held.body.string)")
            func awaiting(_ token: String) async throws -> Page<GetApprovalRequestDTO> {
                try await org.call(.GET, "approval-requests/awaiting-me", token: token).content.decode(Page<GetApprovalRequestDTO>.self)
            }
            for token in [org.requesterToken, bob.token] {
                #expect(try await po.approve(held, token: token).status == .forbidden)
                let inbox = try await awaiting(token)
                #expect(inbox.items.isEmpty && inbox.metadata.total == 0)
            }
            #expect(try await ApprovalDecision.query(on: app.db).filter(\.$kind == "approve").count() == 1) // The rule change.
            #expect(try await awaiting(org.approverToken).metadata.total == 1)
            #expect(try await po.approved(held, token: org.approverToken).status == "applied")

            // Alice and Bob can only complete an approval that neither the writer nor the requester must sign.
            let duo = try await PurchasingFixture(app, code: "DUO")
            let dan = try await duo.person("dan")
            try await duo.policy(stages: [duo.stage(1, duo.org.requester, dan.user)])
            try await duo.setRules(rules)
            let drafted = try await duo.order()
            try await expectConflict(duo.issue(drafted.id, token: dan.token), naming: "Stage 1")
            #expect(try await ApprovalRequest.query(on: app.db).filter(\.$organization.$id == duo.org.organizationID)
                .filter(\.$permission == Permission.purchaseOrderIssue.rawValue).count() == 0)
            let staffed = try await duo.issue(drafted.id)
            try #require(staffed.status == .accepted)
            #expect(try await duo.approve(staffed, token: dan.token).status == .ok)

            // One person signs a track once, so two stages need two people.
            let stages = try await PurchasingFixture(app, code: "STAGES")
            let eve = try await stages.person("eve")
            try await stages.policy(max: "100", stages: [stages.stage(1, stages.org.approver), stages.stage(1, stages.org.approver)])
            try await stages.policy(min: "100", stages: [stages.stage(1, stages.org.approver), stages.stage(1, stages.org.approver, eve.user)])
            try await expectConflict(stages.issue(stages.order().id), naming: "Stage 2")
            let large = try await stages.order([stages.line(quantity: "100")])
            let twoStages = try await stages.issue(large.id)
            try #require(twoStages.status == .accepted)
            #expect(try await stages.approve(twoStages, token: eve.token).status == .forbidden)
            #expect(try await stages.approve(twoStages, token: stages.org.approverToken).status == .ok)
            #expect(try await stages.approve(twoStages, token: stages.org.approverToken).status == .forbidden)
            #expect(try await stages.approved(twoStages, token: eve.token).status == "applied")

            // A service account fills no seat, even with a person in the same group.
            let machines = try await PurchasingFixture(app, code: "BOTS")
            let bot = try await machines.person("bot", kind: .service)
            let pair = try await machines.stage(2, machines.org.approver, bot.user)
            let impossible = ApprovalPolicyDefinition(
                name: "Two", permission: Permission.purchaseOrderIssue.rawValue, fields: [], stages: [pair])
            try expectBadRequest(await machines.org.call(.POST, "approval-policies", body: impossible), naming: "Stage 1")
            try await machines.policy(stages: [.init(slots: [.init(groupId: pair.slots[0].groupId, required: 1)])])
            let waiting = try await machines.issue(machines.order().id)
            try #require(waiting.status == .accepted)
            #expect(try await machines.approve(waiting, token: bot.token).status == .forbidden)
            #expect(try await machines.org.call(.GET, "approval-requests/awaiting-me", token: bot.token)
                .content.decode(Page<GetApprovalRequestDTO>.self).metadata.total == 0)
        }
    }

    @Test func purchaseOrderIssueEvaluatesPolicies() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app), org = po.org
            let other = try await PurchasingFixture(app, code: "OTHER")
            let west = try await createCompany(app.db, org.organizationID, "WEST")
            let amount = { (value: String) in [po.line(quantity: "1", price: value)] }

            // Policies of another organization, company or currency, and gaps between bands, cover nothing.
            try await other.policy()
            try await org.policy(.purchaseOrderIssue, companyID: west)
            try await org.policy(.purchaseOrderIssue, currency: "EUR")
            try await org.policy(.purchaseOrderIssue, companyID: org.companyID, currency: "USD", max: "500")
            try await org.policy(.purchaseOrderIssue, companyID: org.companyID, currency: "USD", min: "1000", stages: org.oneStage)
            let gap = try await po.order(amount("999.99"))
            try await expectConflict(po.issue(gap.id), naming: "No approval policy")
            #expect(try await ApprovalRequest.query(on: app.db).count() == 0)
            #expect(try await po.get(gap.id).status == .draft)

            let writer = try await po.person("writer", [.purchaseOrderCreate, .purchaseOrderRead])
            #expect(try await po.issue(gap.id, token: writer.token).status == .forbidden)
            #expect(try await ApprovalRequest.query(on: app.db).count() == 0)

            let small = try await po.order(amount("499.99"))
            let direct = try await po.issue(small.id)
            try #require(direct.status == .ok, "\(direct.body.string)")
            let applied = try direct.content.decode(GetApprovalRequestDTO.self)
            #expect(applied.status == "applied" && applied.tracks.count == 1 && applied.tracks.allSatisfy { $0.policyVersionId != nil })
            #expect(applied.decisions.isEmpty)
            #expect(try await DocumentAction.query(on: app.db).filter(\.$kind == .approve).count() == 0)

            try await org.policy(.purchaseOrderIssue)
            let boundary = try await po.order(amount("1000"))
            let held = try await po.issue(boundary.id)
            try #require(held.status == .accepted)
            let tracks = try held.content.decode(GetApprovalRequestDTO.self).tracks
            #expect(tracks.map(\.status).sorted() == ["approved", "pending"] && tracks.allSatisfy { $0.policyVersionId != nil })
            #expect(try await po.get(boundary.id).status == .draft)
            let requestID = try #require(try held.content.decode(GetApprovalRequestDTO.self).id)
            await #expect(throws: (any Error).self) {
                try await ApprovalActions.override(
                    requestID: requestID, organizationID: org.organizationID, reason: "Urgent", operatorName: "Pat", actorID: nil,
                    context: AuditContext(actorType: .operator, actorName: "Pat"), on: app.db)
            }
            #expect(try await org.approve(held).status == "applied")

            // A failure after evaluation rolls the adoption, request and issue back together.
            let bot = try await po.person("bot", kind: .service)
            let machine = try await po.order(token: bot.token)
            let actions = try await DocumentAction.query(on: app.db).count(), requests = try await ApprovalRequest.query(on: app.db).count()
            let sql = try app.db.requireSQL()
            try await sql.raw("ALTER TABLE purchase_orders ADD CONSTRAINT no_third CHECK (number < 3)").run()
            #expect(try await po.issue(machine.id, adopt: true).status != .ok)
            #expect(try await DocumentAction.query(on: app.db).count() == actions)
            #expect(try await ApprovalRequest.query(on: app.db).count() == requests)
            #expect(try await po.get(machine.id).status == .draft)
            #expect(try await po.draft(machine.id).needsAdoption == true)
            try await sql.raw("ALTER TABLE purchase_orders DROP CONSTRAINT no_third").run()

            // The requester's access is rechecked when the held request applies.
            let losing = try await po.order(amount("2000"))
            let submitted = try await po.issue(losing.id)
            try #require(submitted.status == .accepted)
            try await GroupCompany.query(on: app.db).filter(\.$group.$id == org.companyGroupID).delete()
            #expect(try await org.approve(submitted).status == "failed")
            #expect(try await PurchaseOrder.find(losing.id, on: app.db)?.status == .draft)
        }
    }

    @Test func purchaseOrderIssueChecksItsPreconditions() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app), org = po.org
            try await po.policy(max: "100")
            try await po.policy(min: "100", stages: org.oneStage)
            let sql = try app.db.requireSQL()
            let account = po.account, vendorID = po.vendorID
            let order = try await po.order()
            try await sql.raw("UPDATE gl_accounts SET active = false WHERE id = \(bind: account)").run()
            try await expectConflict(po.issue(order.id), naming: "GL account")
            try await sql.raw("UPDATE gl_accounts SET active = true WHERE id = \(bind: account)").run()
            for patch in [VendorPatchDTO(active: false), VendorPatchDTO(active: true, allowNewPurchasingTxns: false)] {
                #expect(try await org.call(.PATCH, "vendors/\(vendorID)", body: patch).status == .ok)
                try await expectConflict(po.issue(order.id), naming: "purchasing")
            }
            #expect(try await ApprovalRequest.query(on: app.db).count() == 0)
            #expect(try await org.call(.PATCH, "vendors/\(vendorID)", body: VendorPatchDTO(allowNewPurchasingTxns: true)).status == .ok)
            #expect(try await po.issue(order.id, .init(id: UUID(), edit: 1, total: "")).status == .conflict)
            #expect(try await po.issue(order.id).status == .ok)

            // Numbering starts at 1 per company, and a retry or race never issues twice.
            #expect(try await po.get(order.id).number == 1)
            #expect(try await po.issue(order.id, order.draft).status == .conflict)
            let raced = try await po.order()
            async let first = po.issue(raced.id, raced.draft)
            async let second = po.issue(raced.id, raced.draft)
            #expect(try await [first, second].map(\.status.code).sorted() == [200, 409])
            let left = try await po.order(), right = try await po.order()
            async let a = po.issue(left.id, left.draft)
            async let b = po.issue(right.id, right.draft)
            #expect(try await [a, b].map(\.status) == [.ok, .ok])
            #expect(try await [po.get(left.id).number, po.get(right.id).number].compactMap { $0 }.sorted() == [3, 4])
            let contested = try await po.order()
            async let edit = po.replace(contested.id, contested.draft)
            async let issue = po.issue(contested.id, contested.draft)
            let outcome = try await [edit, issue]
            #expect(outcome.map(\.status.code).sorted() == [200, 409])

            // Two people completing the same request issue one revision.
            let twice = try await PurchasingFixture(app, code: "TWICE")
            let erin = try await twice.person("erin")
            try await twice.policy(stages: [twice.stage(1, twice.org.approver, erin.user)])
            let shared = try await twice.order()
            let sharedRequest = try await twice.issue(shared.id)
            async let caraSigns = twice.approve(sharedRequest, token: twice.org.approverToken)
            async let erinSigns = twice.approve(sharedRequest, token: erin.token)
            #expect(try await [caraSigns, erinSigns].map(\.status.code).sorted() == [200, 409])
            #expect(try await PurchaseOrderRevision.issued(shared.id, on: app.db).count() == 1)
            #expect(try await twice.get(shared.id).number == 1)

            // A stale request fails with a reason and leaves the order as it was.
            let large = [po.line(quantity: "100")]
            let stale = try await po.order(large)
            let staleRequest = try await po.issue(stale.id)
            try #require(staleRequest.status == .accepted)
            #expect(try await po.replace(stale.id, stale.draft, large).status == .ok)
            let failed = try await org.approve(staleRequest)
            #expect(failed.status == "failed" && failed.failureReason?.contains("draft") == true)
            let repriced = try await po.issue(stale.id)
            #expect(try await org.call(.PATCH, "vendors/\(vendorID)", body: VendorPatchDTO(dbaName: "Renamed")).status == .ok)
            #expect(try await org.approve(repriced).failureReason?.contains("vendor") == true)
            #expect(try await po.get(stale.id).status == .draft)

            let resubmitted = try await po.issue(stale.id)
            let request = try await org.approve(resubmitted)
            #expect(request.status == "applied")
            let issued = try await org.call(.GET, "\(po.orders)/\(stale.id)/revisions/1").content.decode(PurchaseOrderRevisionDTO.self)
            #expect(issued.approvalRequestId == request.id && issued.vendorVersionId != nil && issued.issuedAt != nil)
            #expect(issued.dutyEvidence?.ruleVersion == 0 && issued.edit == 2)
            #expect(try await GLEntry.query(on: app.db, organizationID: org.organizationID, companyID: org.companyID).count() == 0)
        }
    }

    @Test func purchaseOrderAmendmentsAndShortClose() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app), org = po.org
            try await po.policy(stages: org.oneStage)
            let order = try await po.order()
            #expect(try await org.approve(po.issue(order.id)).status == "applied")
            let line = try #require(try await org.call(.GET, "\(po.orders)/\(order.id)/revisions/1").content.decode(PurchaseOrderRevisionDTO.self).lines?.first)

            let amendment = try await po.amend(order.id)
            #expect(try await po.replace(order.id, amendment, [po.line(id: line.id, quantity: "20")]).status == .ok)
            let held = try await po.issue(order.id)
            try #require(held.status == .accepted)
            let pending = try await po.get(order.id)
            #expect(pending.status == .open && pending.currentIssue?.total == "10" && pending.draft?.total == "20")
            #expect(try await org.call(.DELETE, "\(po.orders)/\(order.id)/draft").status == .noContent)
            #expect(try await org.approve(held).status == "failed")
            #expect(try await po.get(order.id).currentIssue?.revision == 1)

            let second = try await po.amend(order.id)
            #expect(try await po.replace(order.id, second, [po.line(id: line.id, quantity: "20")]).status == .ok)
            #expect(try await org.approve(po.issue(order.id)).status == "applied")
            let reissued = try await po.get(order.id)
            #expect(reissued.number == 1 && reissued.currentIssue?.revision == 2 && reissued.currentIssue?.total == "20")
            let original = try await org.call(.GET, "\(po.orders)/\(order.id)/revisions/1").content.decode(PurchaseOrderRevisionDTO.self)
            #expect(original.lines == [line] && original.total == "10")

            // A hold stops new commitments but not closing what remains.
            #expect(try await org.call(.PATCH, "vendors/\(po.vendorID)", body: VendorPatchDTO(active: false, allowNewPurchasingTxns: false)).status == .ok)
            _ = try await po.amend(order.id)
            try await expectConflict(po.issue(order.id), naming: "purchasing")
            #expect(try await org.call(.DELETE, "\(po.orders)/\(order.id)/draft").status == .noContent)
            #expect(try await org.call(.POST, "\(po.orders)/\(order.id)/draft", body: PurchaseOrderAmendmentDTO(closeReason: " ")).status == .badRequest)
            let closing = try await po.amend(order.id, closeReason: "Supplier cannot deliver")
            #expect(closing.total == "20")
            try await expectConflict(po.replace(order.id, closing), naming: "short-close")
            #expect(try await org.approve(po.issue(order.id)).status == "applied")
            let closed = try await po.get(order.id)
            #expect(closed.status == .closed && closed.currentIssue?.revision == 3 && closed.currentIssue?.total == "20")
            let final = try await org.call(.GET, "\(po.orders)/\(order.id)/revisions/3").content.decode(PurchaseOrderRevisionDTO.self)
            #expect(final.closeReason == "Supplier cannot deliver" && final.lines?.map(\.id) == [line.id])
            try await expectConflict(org.call(.POST, "\(po.orders)/\(order.id)/draft", body: PurchaseOrderAmendmentDTO()), naming: "open")
        }
    }

    @Test func consumedLinesKeepTheirTerms() throws {
        func line(_ id: UUID, quantity: Decimal? = nil, fee: Decimal? = nil, policy: MatchPolicy = .threeWay, unit: String? = "each") -> PurchaseOrderRevisionLine {
            let line = PurchaseOrderRevisionLine()
            line.lineID = id
            line.lineNumber = 1
            line.matchBasis = fee == nil ? .quantity : .amount
            line.matchPolicy = policy
            line.unit = fee == nil ? unit : nil
            line.quantity = quantity
            line.unitPrice = quantity == nil ? nil : 1
            line.fee = fee
            return line
        }
        let id = UUID(), feeID = UUID()
        let current = [line(id, quantity: 10), line(feeID, fee: 1000)]
        let used: [UUID: LineConsumption] = [id: .init(received: 6, billed: 4)]
        let billed: [UUID: LineConsumption] = [feeID: .init(received: 0, billed: 800)]
        func check(_ proposed: [PurchaseOrderRevisionLine], _ used: [UUID: LineConsumption]) throws {
            try PurchaseOrderChanges.checkFloors(current: current, proposed: proposed, consumption: used)
        }
        try check([line(id, quantity: 6)], used)
        try check([line(feeID, fee: 800)], billed)
        for bad in [[], [line(id, quantity: 5)], [line(UUID(), quantity: 10)], [line(id, fee: 10)],
                    [line(id, quantity: 10, policy: .twoWay)], [line(id, quantity: 10, unit: "box")]] {
            #expect(throws: Abort.self) { try check(bad, used) }
        }
        #expect(throws: Abort.self) { try check([line(id, quantity: 10), line(feeID, fee: 750)], billed) }
        try check([], [:])
    }

    @Test func dutyRechecksDuringHeldIssues() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app), org = po.org
            let dan = try await po.person("dan")
            let bob = try await po.person("bob", [.procurementDutyRuleUpdate])
            try await createAccess(app.db, org.organizationID, permissions: [.purchaseOrderCreate], companies: [org.companyID], members: [org.approver])
            try await po.policy(stages: [po.stage(1, org.approver), po.stage(1, dan.user)])

            // Cara drafted and signed before the rules separated those duties.
            let order = try await po.order(token: org.approverToken)
            let held = try await po.issue(order.id)
            try #require(held.status == .accepted)
            #expect(try await po.approve(held, token: org.approverToken).status == .ok)
            try await po.setRules([[.poWrite, .poApprove]])
            let failed = try await po.approved(held, token: dan.token)
            #expect(failed.status == "failed" && failed.failureReason?.contains("po.approve") == true)
            #expect(failed.decisions.count == 2)
            let draftID = try #require(order.draft?.id)
            let signed = try await DocumentAction.query(on: app.db).filter(\.$revisionID == draftID).filter(\.$kind == .approve).sort(\.$createdAt).all()
            #expect(signed.map(\.dutyRuleVersion) == [0, 1])
            #expect(try await po.get(order.id).status == .draft)

            // Final approval, vendor edits and rule changes finish in either order.
            for round in 1...3 {
                let next = try await po.order()
                let request = try await po.issue(next.id)
                try #require(request.status == .accepted, "\(request.body.string)")
                #expect(try await po.approve(request, token: org.approverToken).status == .ok)
                let rules = try await org.call(.PUT, po.rules, body: DutyRulesDTO(expectedVersion: round, rules: round % 2 == 0 ? [] : [[.vendorWrite, .poApprove]]))
                try #require(rules.status == .accepted, "\(rules.body.string)")
                async let final = po.approve(request, token: dan.token)
                async let vendor = org.call(.PATCH, "vendors/\(po.vendorID)", body: VendorPatchDTO(dbaName: "Alias \(round)"))
                async let governed = po.approve(rules, token: bob.token)
                let (issued, edited, replaced) = try await (final, vendor, governed)
                #expect(edited.status == .ok && replaced.status == .ok, "\(edited.body.string) \(replaced.body.string)")
                try #require(issued.status == .ok, "\(issued.body.string)")
                let result = try issued.content.decode(GetApprovalRequestDTO.self)
                #expect(["applied", "failed"].contains(result.status))
                #expect(try await po.get(next.id).status == (result.status == "applied" ? .open : .draft))
            }
        }
    }
}
