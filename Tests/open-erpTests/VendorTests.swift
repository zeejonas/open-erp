@testable import open_erp
import Fluent
import Logging
import SQLKit
import Testing
import VaporTesting

extension OpenERPTests {
    @Test func vendorIdentityAndHistory() async throws {
        try await withApp { app in
            let org = try await LedgerHTTPFixture(app)
            let other = try await LedgerHTTPFixture(app, code: "OTHER")
            let draft = VendorCreateDTO(code: "A", legalName: "Supplier")
            let created = try await org.call(.POST, "vendors", body: draft)
            try #require(created.status == .ok)
            let vendor = try created.content.decode(VendorDTO.self)
            #expect(vendor.active && vendor.allowNewPurchasingTxns && vendor.allowNewBills && vendor.allowNewPayments)
            let path = "vendors/\(vendor.id)"
            #expect(try await other.call(.GET, path).status == .notFound)
            #expect(try await other.call(.POST, "vendors", body: draft).status == .ok)
            let siblingID = try await org.call(.POST, "vendors", body: VendorCreateDTO(code: "AB", legalName: "Sibling")).content.decode(VendorDTO.self).id
            let bot = try await createMember(on: app.db, organizationID: org.organizationID, email: "bot@example.com",
                subject: "vendor-bot", permissions: [.vendorUpdate], kind: .service)
            let botToken = try await signAccessToken(on: app, subject: bot.authSubject!)
            #expect(try await org.call(.PATCH, path, body: VendorPatchDTO(active: false), token: botToken).status == .forbidden)
            try await createAccess(app.db, org.organizationID, level: .organization, permissions: [.vendorUpdate], companies: [], members: [org.approver])
            #expect(try await org.call(.PATCH, path, body: VendorPatchDTO(dbaName: "Alias"), token: org.approverToken).status == .ok)
            #expect(try await org.call(.PATCH, path, body: VendorPatchDTO(dbaName: "Alias")).content.decode(VendorDTO.self).revision == 2)

            try await org.policy(.vendorUpdate, fields: ["active"], stages: org.oneStage)
            let held = try await org.call(.PATCH, path, body: VendorPatchDTO(active: false))
            #expect(held.status == .accepted)
            #expect(try await org.approve(held).status == "applied")
            #expect(try await org.call(.GET, path).content.decode(VendorDTO.self).active == false)
            #expect(try await org.call(.POST, "vendors", body: draft).status == .conflict)
            let page = try await org.call(.GET, "vendors", query: "code=A&active=false&per=1").content.decode(Page<VendorDTO>.self)
            #expect(page.items.map(\.id) == [vendor.id] && page.metadata.total == 1)
            #expect(try await org.call(.GET, "vendors", query: "code=A").content.decode(Page<VendorDTO>.self).metadata.total == 1)
            #expect(try await org.call(.GET, "vendors", query: "sort=code").status == .badRequest)
            let sql = try app.db.requireSQL()
            try await sql.raw("UPDATE vendors SET updated_at = '2026-01-01' WHERE organization_id = \(bind: org.organizationID)").run()
            let tied = try await org.call(.GET, "vendors").content.decode(Page<VendorDTO>.self).items.map(\.id)
            #expect(tied == [siblingID, vendor.id].sorted { $0.uuidString < $1.uuidString })
            let versions = try await VendorVersion.query(on: app.db).filter(\.$vendorID == vendor.id).sort(\.$revision).all()
            try #require(versions.count == 3)
            let alice = try org.requester.requireID(), bob = try org.approver.requireID()
            #expect(versions[0].fields.active && versions[0].fieldWriters["dbaName"] == alice)
            #expect(versions[1].fieldWriters["dbaName"] == bob && versions[2].fieldWriters["dbaName"] == bob)
            let approvalID = try held.content.decode(GetApprovalRequestDTO.self).id
            #expect(versions[2].createdBy == alice && versions[2].approvalRequestID == approvalID)
            let id = try versions[0].requireID()
            await #expect(throws: (any Error).self) { try await sql.raw("UPDATE vendor_versions SET field_writers = '{}' WHERE id = \(bind: id)").run() }
            await #expect(throws: (any Error).self) { try await sql.raw("DELETE FROM vendor_versions WHERE id = \(bind: id)").run() }

            try await org.policy(.vendorCreate, stages: org.oneStage)
            let pending = try await org.call(.POST, "vendors", body: VendorCreateDTO(code: "C", legalName: "Held"))
            #expect(pending.status == .accepted)
            #expect(try await org.approve(pending).status == "applied")
        }
    }

    @Test func vendorTaxIdentifier() async throws {
        try await withApp { app in
            let org = try await LedgerHTTPFixture(app)
            let logs = CapturingLogHandler()
            app.logger = Logger(label: "vendor-tests") { _ in RedactingLogHandler(base: logs) }
            let first = "SYNTHETIC-TAX-271828", second = "SYNTHETIC-TAX-314159"
            let created = try await org.call(.POST, "vendors", body: VendorCreateDTO(code: "T", legalName: "Tax", taxId: first))
            let vendor = try created.content.decode(VendorDTO.self)
            #expect(vendor.taxId == first)
            let path = "vendors/\(vendor.id)"
            #expect(try await org.call(.PATCH, path, body: VendorPatchDTO(taxId: " ")).status == .badRequest)

            try await org.policy(.vendorUpdate, fields: ["taxId"], stages: org.oneStage)
            let replace = try await org.call(.PATCH, path, body: VendorPatchDTO(taxId: second))
            let stale = try await org.call(.PATCH, path, body: ClearTaxID())
            #expect(replace.status == .accepted && stale.status == .accepted)
            #expect(replace.body.string.contains(first) && replace.body.string.contains(second))
            #expect(try await org.approve(replace).status == "applied")
            #expect(try await org.approve(stale).status == "failed")
            #expect(try await org.call(.GET, path).content.decode(VendorDTO.self).taxId == second)
            #expect(try await org.approve(org.call(.PATCH, path, body: ClearTaxID())).status == "applied")
            #expect(try await org.call(.GET, path).content.decode(VendorDTO.self).taxId == nil)

            let history = try await VendorVersion.query(on: app.db).filter(\.$vendorID == vendor.id).sort(\.$revision).all()
            #expect(history.map(\.fields.taxId) == [first, second, nil])
            let event = try #require(try await AuditEvent.query(on: app.db)
                .filter(\.$recordID == vendor.id).filter(\.$operation == .update).first())
            #expect(event.changedFields.contains("tax_id"))
            try await expectExcluded([first, second], from: app, logs: logs.lines)
        }
    }

    @Test func vendorBankApprovals() async throws {
        try await withApp { app in
            let org = try await LedgerHTTPFixture(app)
            let other = try await LedgerHTTPFixture(app, code: "OTHER")
            let vendor = try await org.call(.POST, "vendors", body: VendorCreateDTO(code: "BANK", legalName: "Supplier")).content.decode(VendorDTO.self)
            let sibling = try await org.call(.POST, "vendors", body: VendorCreateDTO(code: "SIB", legalName: "Sibling")).content.decode(VendorDTO.self)
            let path = "vendors/\(vendor.id)/bank-accounts"
            let bank = VendorBankCreateDTO(label: "Operating", method: .ach, accountNumber: "2718281828", routingCode: "SYNTHROUTE01")
            let logs = CapturingLogHandler()
            app.logger = Logger(label: "vendor-tests") { _ in RedactingLogHandler(base: logs) }

            // Nobody else can approve yet, so the proposal is refused.
            #expect(try await org.call(.POST, path, body: bank).status == .conflict)
            #expect(try await ApprovalRequest.query(on: app.db).count() == 0)
            #expect(try await org.call(.GET, path, token: org.approverToken).status == .forbidden)

            let proposer = try await createMember(on: app.db, organizationID: org.organizationID, email: "banker@example.com",
                subject: "banker", permissions: [.vendorBankCreate, .vendorBankUpdate])
            let proposerID = try proposer.requireID()
            let proposerToken = try await signAccessToken(on: app, subject: "banker")
            let invalid = VendorBankCreateDTO(label: " ", method: .ach, accountNumber: "2718281828", routingCode: "SYNTHROUTE01")
            #expect(try await org.call(.POST, path, body: invalid, token: proposerToken).status == .badRequest)

            let first = try await org.call(.POST, path, body: bank, token: proposerToken)
            let pending = try first.content.decode(GetApprovalRequestDTO.self)
            let decision = "approval-requests/\(try #require(pending.id))"
            #expect(first.status == .accepted && pending.tracks.count == 1)
            #expect(pending.change == .vendorBankCreate(vendorID: vendor.id, bank.fields))
            #expect(try await org.call(.GET, path).content.decode(Page<VendorBankDTO>.self).metadata.total == 0)
            #expect(try await org.call(.POST, decision + "/approve", token: proposerToken).status == .forbidden)
            #expect(try await org.call(.POST, decision + "/override", body: ApprovalOverrideDTO(reason: "Requested")).status == .conflict)
            async let a = org.call(.POST, decision + "/approve")
            async let b = org.call(.POST, decision + "/approve")
            #expect(try await [a, b].map(\.status.code).sorted() == [200, 409])

            let approved = try #require(try await org.call(.GET, path).content.decode(Page<VendorBankDTO>.self).items.first)
            let account = path + "/\(approved.id)"
            #expect(approved.active && approved.accountNumber == bank.accountNumber && approved.routingCode == bank.routingCode)
            #expect(try await other.call(.GET, account).status == .notFound)
            #expect(try await org.call(.GET, "vendors/\(sibling.id)/bank-accounts/\(approved.id)").status == .notFound)
            #expect(try await VendorVersion.query(on: app.db).filter(\.$vendorID == sibling.id).count() == 1)

            // The approver sees every changed value, even when the last four digits match.
            var update = VendorBankPatchDTO(expectedVersionId: approved.versionId, accountNumber: "9999991828")
            #expect(try await org.call(.PATCH, account, body: VendorBankPatchDTO(expectedVersionId: approved.versionId), token: proposerToken).status == .badRequest)
            let replace = try await org.call(.PATCH, account, body: update, token: proposerToken)
            let rival = try await org.call(.PATCH, account, body: update, token: proposerToken)
            var after = bank.fields
            after.accountNumber = "9999991828"
            let proposed = try replace.content.decode(GetApprovalRequestDTO.self).change
            #expect(proposed == .vendorBankUpdate(id: approved.id, vendorID: vendor.id, before: bank.fields, after: after))
            #expect(proposed.changedFields() == ["accountNumber"])
            #expect(try await org.call(.GET, account).content.decode(VendorBankDTO.self) == approved)

            // An unrelated vendor edit does not make the bank proposals stale, but the first one applied does.
            #expect(try await org.call(.PATCH, "vendors/\(vendor.id)", body: VendorPatchDTO(dbaName: "Supplier DBA")).status == .ok)
            let replaceID = try #require(try replace.content.decode(GetApprovalRequestDTO.self).id)
            let rivalID = try #require(try rival.content.decode(GetApprovalRequestDTO.self).id)
            async let r1 = org.call(.POST, "approval-requests/\(replaceID)/approve")
            async let r2 = org.call(.POST, "approval-requests/\(rivalID)/approve")
            let outcomes = try await [r1, r2].map { try $0.content.decode(GetApprovalRequestDTO.self).status }
            #expect(outcomes.sorted() == ["applied", "failed"])
            let current = try await org.call(.GET, account).content.decode(VendorBankDTO.self)
            #expect(current.versionId != approved.versionId && current.accountNumber == "9999991828")
            #expect(try await org.call(.PATCH, account, body: update, token: proposerToken).status == .conflict)

            // An edit by someone else replaces the writer of the changed field only.
            let editor = try await createMember(on: app.db, organizationID: org.organizationID, email: "editor@example.com",
                subject: "editor", permissions: [.vendorBankUpdate])
            let editorToken = try await signAccessToken(on: app, subject: "editor")
            let relabel = VendorBankPatchDTO(expectedVersionId: current.versionId, label: "Main")
            let relabelID = try #require(try await org.call(.PATCH, account, body: relabel, token: editorToken).content.decode(GetApprovalRequestDTO.self).id)
            #expect(try await org.call(.POST, "approval-requests/\(relabelID)/approve").status == .ok)
            let master = try await VendorChanges.require(vendor.id, organizationID: org.organizationID, on: app.db)
            let evidence = try await VendorChanges.currentVersion(of: master, on: app.db)
            #expect(evidence.fieldWriters["bank.\(approved.id).accountNumber"] == proposerID)
            #expect(evidence.fieldWriters["bank.\(approved.id).label"] == editor.id)
            #expect(evidence.createdBy == editor.id && evidence.approvalRequestID == relabelID)

            update = VendorBankPatchDTO(
                expectedVersionId: try await org.call(.GET, account).content.decode(VendorBankDTO.self).versionId, active: false
            )
            for action in ["withdraw", "reject"] {
                let id = try #require(try await org.call(.PATCH, account, body: update, token: proposerToken).content.decode(GetApprovalRequestDTO.self).id)
                let result = try await org.call(.POST, "approval-requests/\(id)/\(action)", body: ApprovalCommentDTO(comment: "Review closed"),
                    token: action == "withdraw" ? proposerToken : org.requesterToken)
                #expect(result.status == .ok)
            }
            let grants = try await RolePermission.query(on: app.db).join(Role.self, on: \RolePermission.$role.$id == \Role.$id)
                .filter(Role.self, \.$name == "permissions-editor@example.com").all()
            let lost = try await org.call(.PATCH, account, body: update, token: editorToken)
            for grant in grants { try await grant.delete(on: app.db) }
            let lostID = try #require(try lost.content.decode(GetApprovalRequestDTO.self).id)
            let failed = try await org.call(.POST, "approval-requests/\(lostID)/approve")
            #expect(try failed.content.decode(GetApprovalRequestDTO.self).status == "failed")
            #expect(try await org.call(.GET, account).content.decode(VendorBankDTO.self).active)

            // A matching policy adds its own track beside the mandatory second person.
            try await org.policy(.vendorBankUpdate, fields: ["active"], stages: org.oneStage)
            let retirement = try await org.call(.PATCH, account, body: update, token: proposerToken)
            let staged = try retirement.content.decode(GetApprovalRequestDTO.self)
            #expect(staged.tracks.count == 2)
            #expect(try await org.approve(retirement).status == "pending")
            let applied = try await org.call(.POST, "approval-requests/\(try #require(staged.id))/approve")
            #expect(try applied.content.decode(GetApprovalRequestDTO.self).status == "applied")
            let retired = try await org.call(.GET, account).content.decode(VendorBankDTO.self)
            let revive = VendorBankPatchDTO(expectedVersionId: retired.versionId, active: true)
            #expect(try await org.call(.PATCH, account, body: revive, token: proposerToken).status == .conflict)
            let inactive = try await org.call(.GET, path, query: "active=false&per=1").content.decode(Page<VendorBankDTO>.self)
            #expect(inactive.metadata.total == 1 && inactive.items.first?.id == approved.id)
            #expect(try await org.call(.GET, path, query: "active=true").content.decode(Page<VendorBankDTO>.self).metadata.total == 0)
            #expect(try await org.call(.GET, path, query: "sort=id").status == .badRequest)

            let versionID = approved.versionId
            let sql = try app.db.requireSQL()
            await #expect(throws: (any Error).self) {
                try await sql.raw("UPDATE vendor_bank_versions SET account_number = '1' WHERE id = \(bind: versionID)").run()
            }
            try await expectExcluded([bank.accountNumber, bank.routingCode, "9999991828"], from: app, logs: logs.lines)
        }
    }
}

private struct ClearTaxID: Content {
    enum CodingKeys: String, CodingKey { case taxId }

    init() {}
    init(from decoder: any Decoder) throws {}

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeNil(forKey: .taxId)
    }
}

/// Approval requests hold proposed values for the approver. Audit values, business events, and logs must not repeat them.
private func expectExcluded(_ values: [String], from app: Application, logs: [String]) async throws {
    let rows = try await app.db.requireSQL().raw("""
        SELECT concat(old_values::text, new_values::text) AS evidence FROM audit.audit_events
        UNION ALL SELECT convert_from(payload, 'UTF8') FROM business_events
        """).all()
    let evidence = try rows.map { try $0.decode(column: "evidence", as: String.self) } + logs
    for value in values {
        #expect(!evidence.contains { $0.contains(value) })
    }
}
