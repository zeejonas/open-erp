@testable import open_erp
import Fluent
import SQLKit
import Testing
import VaporTesting

extension OpenERPTests {
    @Test
    func draftValidationReplacementAndTenantIsolation() async throws {
        try await withApp { app in
            let ledger = try await LedgerHTTPFixture(app)
            let other = try await LedgerHTTPFixture(app, code: "OTHER", currency: "JPY")
            let threeDecimals = try await LedgerHTTPFixture(app, code: "THREE", currency: "KWD")
            let account = try await ledger.seedAccount("1000")
            let foreign = try await other.seedAccount("1000")
            let draft = try entryDraft(account)
            let day = try #require(CalendarDate("2026-01-10"))
            let badLines = [
                GLEntryLineDraft(accountId: account, debit: "1", credit: "1"),
                .init(accountId: account),
                .init(accountId: account, debit: "0"),
                .init(accountId: account, credit: "-1"),
                .init(accountId: account, credit: "10.001"),
                .init(accountId: account, debit: "1000000000000000"),
                .init(accountId: foreign, debit: "1"),
            ]
            for lines in badLines.map({ [$0] }) + [[], Array(repeating: draft.lines[0], count: 201)] {
                let bad = GLEntryDraft(postingDate: day, currency: "USD", lines: lines)
                #expect(try await ledger.call(.POST, ledger.entries, body: bad).status == .badRequest)
            }
            var wrongCurrency = draft
            wrongCurrency.currency = "EUR"
            #expect(try await ledger.call(.POST, ledger.entries, body: wrongCurrency).status == .badRequest)
            let invalidDate = InvalidEntryDate(postingDate: "2026-02-30", currency: "USD", lines: draft.lines)
            #expect(try await ledger.call(.POST, ledger.entries, body: invalidDate).status == .badRequest)
            #expect(try await GLEntry.query(on: app.db, organizationID: ledger.organizationID, companyID: ledger.companyID).count() == 0)

            let fractionalJPY = try entryDraft(foreign, amount: "10.5", currency: "JPY")
            #expect(try await other.call(.POST, other.entries, body: fractionalJPY).status == .badRequest)
            let kwdAccount = try await threeDecimals.seedAccount("1000")
            let fractionalKWD = try entryDraft(kwdAccount, amount: "10.005", currency: "KWD")
            #expect(try await threeDecimals.call(.POST, threeDecimals.entries, body: fractionalKWD).status == .ok)

            let created = try await ledger.createDraft(draft)
            let firstPath = "\(ledger.entries)/\(created.id)"
            #expect(created.number == nil && created.revision == 1 && created.status == .draft && created.source == .manual)
            #expect(created.lines?.map(\.lineNumber) == [1, 2])
            #expect(try await ledger.call(.GET, firstPath).content.decode(GLEntryDTO.self).lines?.count == 2)
            try await createAccess(app.db, ledger.organizationID, permissions: [.glEntryCreate], companies: [ledger.companyID], members: [ledger.approver])
            #expect(try await ledger.call(.PUT, firstPath, body: draft, token: ledger.approverToken).status == .forbidden)

            let largeLine = GLEntryLineDraft(accountId: account, description: String(repeating: "X", count: 120), debit: "1")
            let large = GLEntryDraft(postingDate: day, currency: "USD", lines: Array(repeating: largeLine, count: 200))
            let second = try await ledger.createDraft(large)
            #expect(second.lines?.count == 200)
            let replaced = try await ledger.call(.PUT, firstPath, body: large)
            try #require(replaced.status == .ok)
            let revision = try replaced.content.decode(GLEntryDTO.self)
            #expect(revision.revision == 2 && revision.lines?.count == 200)
            let listed = try await ledger.call(.GET, ledger.entries, query: "status=draft")
            let items = try listed.content.decode(Page<GLEntryDTO>.self).items
            #expect(items.map(\.id) == [created.id, second.id])
            #expect(items.allSatisfy { $0.lines == nil })
            #expect(try await ledger.call(.GET, ledger.entries, query: "status=posted").content.decode(Page<GLEntryDTO>.self).items.isEmpty)
            #expect(try await ledger.call(.GET, ledger.entries, query: "sort=number").status == .badRequest)

            let otherCompany = try await createCompany(app.db, ledger.organizationID, "UNGRANTED")
            let otherPath = "companies/\(otherCompany)/gl-entries"
            #expect(try await ledger.call(.POST, otherPath, body: draft).status == .forbidden)
            #expect(try await ledger.call(.GET, otherPath).status == .forbidden)
            #expect(try await ledger.call(.POST, other.entries, body: draft).status == .forbidden)
            #expect(try await ledger.call(.GET, other.entries).status == .forbidden)
            try await createAccess(app.db, ledger.organizationID, permissions: [.glEntryRead], companies: [otherCompany], members: [ledger.requester])
            #expect(try await ledger.call(.GET, "\(otherPath)/\(created.id)").status == .notFound)
            #expect(try await ledger.call(.DELETE, firstPath, token: ledger.approverToken).status == .noContent)
            #expect(try await ledger.call(.GET, firstPath).status == .notFound)
        }
    }

    @Test
    func postingDecisionsPinRevisionAndRecheckFiscalPeriod() async throws {
        try await withApp { app in
            let ledger = try await LedgerHTTPFixture(app)
            let period = try await ledger.seedPeriod().requireID()
            let account = try await ledger.seedAccount("1000")
            let one = try entryDraft(account)
            let ten = try entryDraft(account, amount: "10")
            let first = try await ledger.createDraft(one)
            let firstPost = "\(ledger.entries)/\(first.id)/post"
            try await expectConflict(ledger.call(.POST, firstPost), naming: "No approval policy")
            #expect(try await ApprovalRequest.query(on: app.db).count() == 0)

            try await createAccess(app.db, ledger.organizationID, permissions: [.glEntryPost], companies: [ledger.companyID], members: [ledger.approver])
            #expect(try await ledger.call(.POST, firstPost, token: ledger.approverToken).status == .forbidden)
            try await ledger.policy(.glEntryPost, companyID: ledger.companyID, currency: "USD", max: "2")
            try await ledger.policy(.glEntryPost, companyID: ledger.companyID, currency: "USD", min: "2", stages: ledger.oneStage)
            let allowed = try await ledger.call(.POST, firstPost)
            try #require(allowed.status == .ok, "\(allowed.body.string)")
            let result = try allowed.content.decode(GetApprovalRequestDTO.self)
            #expect(result.status == "applied")
            #expect(result.tracks.first?.policyVersionId != nil)
            guard case .glEntryPost(_, _, let revision) = result.change else {
                Issue.record("Expected a posting change")
                return
            }
            #expect(revision == 1)
            let posted = try await ledger.call(.GET, "\(ledger.entries)/\(first.id)").content.decode(GLEntryDTO.self)
            #expect(posted.status == .posted && posted.number == 1 && posted.postedAt != nil)
            #expect(try await ledger.call(.PUT, "\(ledger.entries)/\(first.id)", body: one).status == .conflict)
            #expect(try await ledger.call(.DELETE, "\(ledger.entries)/\(first.id)").status == .conflict)
            try await expectConflict(ledger.call(.POST, firstPost), naming: "already posted")

            let heldEntry = try await ledger.createDraft(ten)
            let heldPath = "\(ledger.entries)/\(heldEntry.id)"
            let held = try await ledger.call(.POST, "\(heldPath)/post")
            try #require(held.status == .accepted, "\(held.body.string)")
            let heldApproval = try held.content.decode(GetApprovalRequestDTO.self)
            #expect(try await ledger.call(.POST, "approval-requests/\(try #require(heldApproval.id))/approve").status == .forbidden)
            #expect(try await GLEntry.find(heldEntry.id, on: app.db)?.status == .draft)
            #expect(try await ledger.approve(held).status == "applied")
            #expect(try await GLEntry.find(heldEntry.id, on: app.db)?.number == 2)

            let stale = try await ledger.createDraft(ten)
            let stalePath = "\(ledger.entries)/\(stale.id)"
            let staleApproval = try await ledger.call(.POST, "\(stalePath)/post")
            try #require(staleApproval.status == .accepted)
            #expect(try await ledger.call(.PUT, stalePath, body: ten).status == .ok)
            let failed = try await ledger.approve(staleApproval)
            #expect(failed.status == "failed" && failed.failureReason?.contains("revision") == true)

            let cutoff = try await ledger.createDraft(ten)
            let cutoffApproval = try await ledger.call(.POST, "\(ledger.entries)/\(cutoff.id)/post")
            try #require(cutoffApproval.status == .accepted)
            try await ledger.policy(.fiscalPeriodClose)
            #expect(try await ledger.call(.POST, "\(ledger.periods)/\(period)/close").status == .ok)
            let closed = try await ledger.approve(cutoffApproval)
            #expect(closed.status == "failed" && closed.failureReason?.contains("closed fiscal period") == true)
            #expect(try await GLEntry.find(stale.id, on: app.db)?.status == .draft)
            #expect(try await GLEntry.find(cutoff.id, on: app.db)?.status == .draft)
        }
    }

    @Test
    func postingReportsEachConflictAndEnforcesPermission() async throws {
        try await withApp { app in
            let ledger = try await LedgerHTTPFixture(app)
            let second = try await LedgerHTTPFixture(app, code: "OTHER", companyPermissions: [.glEntryCreate])
            let period = try await ledger.seedPeriod().requireID()
            let account = try await ledger.seedAccount("1000")
            let control = try await ledger.seedAccount("2000", isControl: true)
            let inactive = try await ledger.seedAccount("3000")
            let sql = try app.db.requireSQL()
            try await sql.raw("UPDATE gl_accounts SET active = false WHERE id = \(bind: inactive)").run()
            try await ledger.policy(.glEntryPost)

            let missing = try await ledger.createDraft(entryDraft(account, date: "2026-02-01"))
            let wrongCurrency = try await ledger.createDraft(entryDraft(account))
            let empty = try await ledger.createDraft(entryDraft(account))
            let deleted = try await ledger.createDraft(entryDraft(account))
            let wrongCurrencyID = wrongCurrency.id, emptyID = empty.id
            try await sql.raw("UPDATE gl_entries SET currency = 'EUR' WHERE id = \(bind: wrongCurrencyID)").run()
            try await sql.raw("DELETE FROM gl_entry_lines WHERE entry_id = \(bind: emptyID)").run()
            #expect(try await ledger.call(.DELETE, "\(ledger.entries)/\(deleted.id)").status == .noContent)
            #expect(try await ledger.call(.POST, "\(ledger.entries)/\(deleted.id)/post").status == .notFound)
            let unbalanced = GLEntryDraft(postingDate: try #require(CalendarDate("2026-01-10")), currency: "USD", lines: [
                .init(accountId: account, debit: "10"), .init(accountId: account, credit: "9"),
            ])
            let unbalancedEntry = try await ledger.createDraft(unbalanced)
            let inactiveEntry = try await ledger.createDraft(entryDraft(inactive))
            let controlEntry = try await ledger.createDraft(entryDraft(control))
            for (id, reason) in [
                (missing.id, "No fiscal period"), (wrongCurrency.id, "base currency"), (empty.id, "no lines"),
                (unbalancedEntry.id, "do not balance"),
                (inactiveEntry.id, "inactive account"), (controlEntry.id, "control account"),
            ] {
                try await expectConflict(ledger.call(.POST, "\(ledger.entries)/\(id)/post"), naming: reason)
            }
            try await sql.raw("UPDATE fiscal_periods SET status = 'closed' WHERE id = \(bind: period)").run()
            let inClosedPeriod = try await ledger.createDraft(entryDraft(account))
            try await expectConflict(ledger.call(.POST, "\(ledger.entries)/\(inClosedPeriod.id)/post"), naming: "closed fiscal period")
            #expect(try await ApprovalRequest.query(on: app.db).count() == 0)
            let foreignAccount = try await second.seedAccount("1000")
            let foreignEntry = try await second.createDraft(entryDraft(foreignAccount))
            #expect(try await second.call(.POST, "\(second.entries)/\(foreignEntry.id)/post").status == .forbidden)
            #expect(try await second.call(.POST, "\(ledger.entries)/\(inClosedPeriod.id)/post").status == .forbidden)
        }
    }

    @Test
    func reversalAppliesOrHoldsAndPostsOnlyOnce() async throws {
        try await withApp { app in
            let ledger = try await LedgerHTTPFixture(app)
            let periodID = try await ledger.seedPeriod().requireID()
            let account = try await ledger.seedAccount("1000")
            try await ledger.policy(.glEntryPost)
            try await ledger.policy(.glEntryReverse, currency: "USD", max: "2")
            try await ledger.policy(.glEntryReverse, currency: "USD", min: "2", stages: ledger.oneStage)
            let one = try await ledger.createDraft(entryDraft(account))
            let ten = try await ledger.createDraft(entryDraft(account, amount: "10"))
            let onePath = "\(ledger.entries)/\(one.id)", tenPath = "\(ledger.entries)/\(ten.id)"
            let reverse = GLEntryReversalDraft(postingDate: try #require(CalendarDate("2026-01-12")))
            let early = GLEntryReversalDraft(postingDate: try #require(CalendarDate("2026-01-09")))
            try await expectConflict(ledger.call(.POST, "\(onePath)/reverse", body: reverse), naming: "posted manual")
            #expect(try await ledger.call(.POST, "\(onePath)/post").status == .ok)
            #expect(try await ledger.call(.POST, "\(tenPath)/post").status == .ok)
            try await expectConflict(ledger.call(.POST, "\(onePath)/reverse", body: early), naming: "cannot precede")
            try await createAccess(app.db, ledger.organizationID, permissions: [.glEntryPost], companies: [ledger.companyID], members: [ledger.approver])
            #expect(try await ledger.call(.POST, "\(onePath)/reverse", body: reverse, token: ledger.approverToken).status == .forbidden)
            let sql = try app.db.requireSQL()
            try await sql.raw("UPDATE fiscal_periods SET status = 'closed' WHERE id = \(bind: periodID)").run()
            try await expectConflict(ledger.call(.POST, "\(onePath)/reverse", body: reverse), naming: "closed fiscal period")
            try await sql.raw("UPDATE fiscal_periods SET status = 'open' WHERE id = \(bind: periodID)").run()
            try await sql.raw("UPDATE gl_accounts SET active = false WHERE id = \(bind: account)").run()

            async let first = ledger.call(.POST, "\(onePath)/reverse", body: reverse)
            async let second = ledger.call(.POST, "\(onePath)/reverse", body: reverse)
            let completed = try await [first, second]
            #expect(completed.map(\.status.code).sorted() == [200, 409], "\(completed.map { $0.body.string }.joined(separator: "\n"))")
            let original = try await ledger.call(.GET, onePath).content.decode(GLEntryDTO.self)
            let reversedBy = try #require(original.reversedById)
            #expect(original.lines?.map(\.debit) == ["1", nil])
            let reversed = try await ledger.call(.GET, "\(ledger.entries)/\(reversedBy)").content.decode(GLEntryDTO.self)
            #expect(reversed.reversesId == one.id && reversed.number == 3 && reversed.status == .posted)
            #expect(reversed.lines?.map(\.credit) == ["1", nil])
            #expect(reversed.lines?.map(\.debit) == [nil, "1"])
            try await expectConflict(ledger.call(.POST, "\(ledger.entries)/\(reversedBy)/reverse", body: reverse), naming: "cannot be reversed")

            let held = try await ledger.call(.POST, "\(tenPath)/reverse", body: reverse)
            try #require(held.status == .accepted, "\(held.body.string)")
            #expect(try await ledger.call(.GET, tenPath).content.decode(GLEntryDTO.self).reversedById == nil)
            #expect(try await ledger.approve(held).status == "applied")
            #expect(try await ledger.call(.GET, tenPath).content.decode(GLEntryDTO.self).reversedById != nil)
        }
    }

    @Test
    func firstPostingRacesCompanyDeletion() async throws {
        try await withApp { app in
            let ledger = try await LedgerHTTPFixture(app)
            _ = try await ledger.seedPeriod()
            try await ledger.policy(.glEntryPost)
            let account = try await ledger.seedAccount("1000")
            let draft = try await ledger.createDraft(entryDraft(account))
            let company = "companies/\(ledger.companyID)"
            async let deleting = ledger.call(.DELETE, company)
            async let posting = ledger.call(.POST, "\(ledger.entries)/\(draft.id)/post")
            let (deleted, posted) = try await (deleting, posting)
            #expect((deleted.status == .noContent) != (posted.status == .ok))
            if posted.status == .ok {
                #expect(deleted.status == .conflict)
                try await expectConflict(ledger.call(.DELETE, company), naming: "posted GL entries")
                #expect(try await GLEntry.find(draft.id, on: app.db)?.status == .posted)
            } else {
                #expect([.forbidden, .conflict].contains(posted.status))
                #expect(try await GLEntry.find(draft.id, on: app.db)?.status == .draft)
            }

            let alreadyPosted = try await LedgerHTTPFixture(app, code: "POSTED")
            _ = try await alreadyPosted.seedPeriod()
            try await alreadyPosted.policy(.glEntryPost)
            let postedAccount = try await alreadyPosted.seedAccount("1000")
            let entry = try await alreadyPosted.createDraft(entryDraft(postedAccount))
            #expect(try await alreadyPosted.call(.POST, "\(alreadyPosted.entries)/\(entry.id)/post").status == .ok)
            try await expectConflict(alreadyPosted.call(.DELETE, "companies/\(alreadyPosted.companyID)"), naming: "posted GL entries")
            #expect(try await Company.find(alreadyPosted.companyID, on: app.db) != nil)
        }
    }
}

private struct InvalidEntryDate: Content {
    var postingDate: String
    var currency: String
    var lines: [GLEntryLineDraft]
}

private func entryDraft(
    _ account: UUID, date: String = "2026-01-10", amount: String = "1", currency: String = "USD"
) throws -> GLEntryDraft {
    try .init(postingDate: #require(CalendarDate(date)), currency: currency, lines: [
        .init(accountId: account, debit: amount), .init(accountId: account, credit: amount),
    ])
}

private func expectConflict(
    _ response: TestingHTTPResponse, naming reason: String, sourceLocation: SourceLocation = #_sourceLocation
) throws {
    try #require(response.status == .conflict, "\(response.body.string)", sourceLocation: sourceLocation)
    let problem = try response.content.decode(Problem.self, as: .json)
    #expect(problem.detail.contains(reason), "\(problem.detail)", sourceLocation: sourceLocation)
}

extension LedgerHTTPFixture {
    fileprivate func seedAccount(_ code: String, isControl: Bool = false) async throws -> UUID {
        let account = GLAccount(organizationID: organizationID, draft: .init(code: code, name: code, type: .asset, isControl: isControl))
        try await account.create(on: app.db)
        return try account.requireID()
    }

    fileprivate func createDraft(_ draft: GLEntryDraft) async throws -> GLEntryDTO {
        let response = try await call(.POST, entries, body: draft)
        try #require(response.status == .ok, "\(response.body.string)")
        return try response.content.decode(GLEntryDTO.self)
    }
}
