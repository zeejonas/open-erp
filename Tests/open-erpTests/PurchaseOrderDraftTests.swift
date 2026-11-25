@testable import open_erp
import Fluent
import SQLKit
import Testing
import VaporTesting

extension OpenERPTests {
    @Test func purchaseOrderLineTermsAndTotals() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app)
            var goods = po.line(quantity: "3", price: "0.335")
            goods.tax = "0.10"
            let created = try await po.order([goods, po.fee("50.00")])
            let draft = try await po.draft(created.id)
            #expect(draft.lines?.map(\.total) == ["1.11", "50"] && draft.total == "51.11")
            #expect(draft.lines?.map(\.matchPolicy) == [.threeWay, .threeWay] && draft.lines?.map(\.lineNumber) == [1, 2])
            #expect(created.status == .draft && created.number == nil && created.currentIssue == nil && created.draft?.edit == 1)

            func bad(_ change: (inout PurchaseOrderLineDraft) -> Void) -> PurchaseOrderLineDraft {
                var line = po.line()
                change(&line)
                return line
            }
            func badFee(_ change: (inout PurchaseOrderLineDraft) -> Void) -> PurchaseOrderLineDraft {
                var line = po.fee("50")
                change(&line)
                return line
            }
            let invalid: [(PurchaseOrderLineDraft, String)] = [
                (bad { $0.description = " " }, "description"),
                (bad { $0.matchBasis = .amount; $0.fee = "1" }, "matchBasis"),
                (bad { $0.unit = nil }, "unit"), (bad { $0.unit = " " }, "unit"),
                (bad { $0.quantity = "0" }, "quantity"), (bad { $0.quantity = "1.00001" }, "quantity"),
                (bad { $0.unitPrice = "-1" }, "unitPrice"), (bad { $0.unitPrice = nil }, "unitPrice"),
                (bad { $0.fee = "1" }, "fee"), (bad { $0.tax = "-1" }, "tax"), (bad { $0.freight = "0.001" }, "freight"),
                (bad { $0.quantity = "999999999999999"; $0.unitPrice = "2" }, "total"),
                (badFee { $0.quantity = "1" }, "quantity"), (badFee { $0.unit = "each" }, "unit"), (badFee { $0.unitPrice = "1" }, "unitPrice"),
                (badFee { $0.fee = nil }, "fee"), (badFee { $0.fee = "0" }, "fee"), (badFee { $0.fee = "1000000000000000" }, "fee"),
            ]
            for (line, field) in invalid {
                try expectBadRequest(await po.org.call(.POST, po.orders, body: po.terms([line])), naming: field)
                #expect(try await po.replace(created.id, created.draft, [line]).status == .badRequest)
            }
            let ceiling = po.fee("999999999999999.99")
            #expect(try await po.org.call(.POST, po.orders, body: po.terms([ceiling])).status == .ok)
            try expectBadRequest(await po.org.call(.POST, po.orders, body: po.terms([ceiling, po.fee("0.01")])), naming: "total")
            for lines in [[], Array(repeating: po.line(), count: 201)] {
                try expectBadRequest(await po.org.call(.POST, po.orders, body: po.terms(lines)), naming: "lines")
            }
            try expectBadRequest(await po.org.call(.POST, po.orders, body: po.terms(currency: "EUR")), naming: "currency")
            try expectBadRequest(await po.org.call(.POST, po.orders, body: po.terms(importSource: " ")), naming: "importSource")
            var dates = try po.terms()
            dates.expectedByDate = CalendarDate("2026-01-09")
            try expectBadRequest(await po.org.call(.POST, po.orders, body: dates), naming: "expectedByDate")
            let valid = String(decoding: try JSONEncoder().encode(po.terms()), as: UTF8.self)
            for body in [valid.replacingOccurrences(of: "2026-01-10", with: "2026-02-30"),
                         valid.replacingOccurrences(of: #""lines":["#, with: #""total":"10","lines":["#),
                         valid.replacingOccurrences(of: #""lines":[{"#, with: #""lines":[{"total":"10","#)] {
                let response = try await app.sendRequest(.POST, po.orders, beforeRequest: { req in
                    authorize(&req, token: po.org.requesterToken, organizationID: po.org.organizationID)
                    req.headers.contentType = .json
                    req.body = .init(string: body)
                })
                #expect(response.status == .badRequest)
            }
            #expect(try await po.draft(created.id).edit == 1)

            let yen = try await PurchasingFixture(app, code: "YEN", currency: "JPY")
            var taxed = yen.line(quantity: "3", price: "0.5")
            taxed.tax = "0.5"
            try expectBadRequest(await yen.org.call(.POST, yen.orders, body: yen.terms([taxed], currency: "JPY")), naming: "tax")
            let rounded = try await yen.org.call(.POST, yen.orders, body: yen.terms([yen.line(quantity: "3", price: "0.5")], currency: "JPY"))
            #expect(try rounded.content.decode(PurchaseOrderDTO.self).draft?.total == "2")
        }
    }

    @Test func purchaseOrderDraftWritersAndHistory() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app)
            let other = try await PurchasingFixture(app, code: "OTHER")
            let bob = try await po.person("bob")
            let alice = try po.org.requester.requireID()

            var foreignVendor = try po.terms(), foreignAccount = try po.terms()
            foreignVendor.vendorId = other.vendorID
            foreignAccount.lines[0].glAccountId = other.account
            try expectBadRequest(await po.org.call(.POST, po.orders, body: foreignVendor), naming: "vendorId")
            try expectBadRequest(await po.org.call(.POST, po.orders, body: foreignAccount), naming: "glAccountId")
            #expect(try await PurchaseOrder.query(on: app.db).count() == 0)
            #expect(try await PurchaseOrderLine.query(on: app.db).count() == 0)

            let order = try await po.order()
            let line = try #require(try await po.draft(order.id).lines?.first)
            async let first = po.replace(order.id, order.draft, [po.line(id: line.id, quantity: "11"), po.line()])
            async let second = po.replace(order.id, order.draft, [po.line(id: line.id, quantity: "12"), po.line()], token: bob.token)
            let race = try await [first, second]
            #expect(race.map(\.status.code).sorted() == [200, 409])
            let edited = try await po.draft(order.id)
            #expect(edited.edit == 2 && edited.lines?.count == 2 && edited.lines?.first?.id == line.id)
            #expect(edited.issueDate == CalendarDate("2026-01-11"))
            #expect(try await po.replace(order.id, .init(id: edited.id, edit: 2, total: ""), token: bob.token).status == .ok)
            let draftID = edited.id
            let writers = try await DocumentAction.query(on: app.db).filter(\.$revisionID == draftID).all()
            #expect(Set(writers.map(\.actorID)) == [alice, try bob.user.requireID()] && writers.count == 3)

            let sibling = try await po.order()
            let foreignLine = try #require(try await po.draft(sibling.id).lines?.first)
            try expectBadRequest(await po.replace(order.id, po.get(order.id).draft, [po.line(id: foreignLine.id)]), naming: "line id")

            #expect(try await po.org.call(.DELETE, "\(po.orders)/\(order.id)/draft").status == .noContent)
            let discarded = try await po.get(order.id)
            #expect(discarded.status == .discarded && discarded.draft == nil)
            #expect(try await DocumentAction.query(on: app.db).filter(\.$revisionID == draftID).count() == 3)
            #expect(try await PurchaseOrderRevision.find(draftID, on: app.db)?.status == .discarded)
            #expect(try await po.org.call(.GET, "\(po.orders)/\(order.id)/draft").status == .notFound)
            #expect(try await po.replace(order.id, .init(id: draftID, edit: 3, total: "")).status == .conflict)
            try expectConflict(await po.org.call(.POST, "\(po.orders)/\(order.id)/draft", body: PurchaseOrderAmendmentDTO()), naming: "open")

            try await po.policy()
            try await expectConflict(po.org.call(.POST, "\(po.orders)/\(sibling.id)/draft", body: PurchaseOrderAmendmentDTO()), naming: "open")
            #expect(try await po.issue(sibling.id).status == .ok)
            let amendment = try await po.amend(sibling.id)
            let copied = try await po.draft(sibling.id)
            #expect(copied.baseRevision == 1 && copied.lines?.first == foreignLine && copied.id == amendment.id)
            try await expectConflict(po.org.call(.POST, "\(po.orders)/\(sibling.id)/draft", body: PurchaseOrderAmendmentDTO()), naming: "already")
            #expect(try await po.org.call(.DELETE, "\(po.orders)/\(sibling.id)/draft").status == .noContent)
            let open = try await po.get(sibling.id)
            #expect(open.status == .open && open.draft == nil && open.currentIssue?.revision == 1)
            let reopened = try await po.amend(sibling.id)
            #expect(reopened.id != amendment.id && reopened.edit == 1)
        }
    }

    @Test func purchaseOrderReadsAndIsolation() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app)
            try await po.policy()
            let secondVendor = try await po.org.call(.POST, "vendors", body: VendorCreateDTO(code: "W", legalName: "Other")).content.decode(VendorDTO.self).id
            let first = try await po.order(), second = try await po.order()
            var elsewhere = try po.terms()
            elsewhere.vendorId = secondVendor
            let third = try await po.org.call(.POST, po.orders, body: elsewhere).content.decode(PurchaseOrderDTO.self)
            #expect(try await po.issue(first.id).status == .ok)
            _ = try await po.amend(first.id)
            #expect(try await po.issue(first.id).status == .ok)
            _ = try await po.amend(first.id)

            func list(_ query: String) async throws -> Page<PurchaseOrderDTO> {
                try await po.org.call(.GET, po.orders, query: query).content.decode(Page<PurchaseOrderDTO>.self)
            }
            let all = try await list("")
            #expect(all.items.map(\.id) == [first.id, third.id, second.id] && all.metadata.total == 3)
            let page = try await list("status=open&vendorId=\(po.vendorID)&per=1")
            #expect(page.items.map(\.id) == [first.id] && page.metadata.total == 1)
            #expect(page.items.first?.currentIssue?.revision == 2 && page.items.first?.draft != nil)
            #expect(try await list("vendorId=\(secondVendor)").items.map(\.id) == [third.id])
            #expect(try await list("status=draft").metadata.total == 2)
            let orderIDs = [second.id, third.id]
            for id in orderIDs {
                try await app.db.requireSQL().raw("UPDATE purchase_orders SET updated_at = '2026-01-01' WHERE id = \(bind: id)").run()
            }
            #expect(try await list("status=draft").items.map(\.id) == orderIDs.sorted { $0.uuidString < $1.uuidString })
            for query in ["sort=number", "number=1", "status=unknown"] {
                #expect(try await po.org.call(.GET, po.orders, query: query).status == .badRequest)
            }

            let path = "\(po.orders)/\(first.id)"
            let history = try await po.org.call(.GET, "\(path)/revisions").content.decode(Page<PurchaseOrderRevisionDTO>.self)
            #expect(history.items.map(\.revision) == [2, 1] && history.items.allSatisfy { $0.lines == nil })
            #expect(try await po.org.call(.GET, "\(path)/revisions", query: "status=issued").status == .badRequest)
            let issued = try await po.org.call(.GET, "\(path)/revisions/1").content.decode(PurchaseOrderRevisionDTO.self)
            #expect(issued.lines?.count == 1 && issued.status == .issued)
            for revision in ["3", "0"] { #expect(try await po.org.call(.GET, "\(path)/revisions/\(revision)").status == .notFound) }
            #expect(try await po.org.call(.GET, "\(path)/revisions/x").status == .badRequest)

            let west = try await createCompany(app.db, po.org.organizationID, "WEST")
            let reader = try await po.person("reader", companyID: west)
            let body = try PurchaseOrderDraftDTO(draftId: first.id, edit: 1, currency: "USD", issueDate: #require(CalendarDate("2026-01-10")), lines: [po.line()])
            let wrong = "companies/\(west)/purchase-orders/\(first.id)"
            let missing = "companies/\(west)/purchase-orders/\(UUID())"
            for base in [wrong, missing] {
                for suffix in ["", "/draft", "/revisions", "/revisions/1"] {
                    #expect(try await po.org.call(.GET, base + suffix, token: reader.token).status == .notFound)
                }
                #expect(try await po.org.call(.PUT, base + "/draft", body: body, token: reader.token).status == .notFound)
                #expect(try await po.org.call(.DELETE, base + "/draft", token: reader.token).status == .notFound)
                #expect(try await po.org.call(.POST, base + "/draft", body: PurchaseOrderAmendmentDTO(), token: reader.token).status == .notFound)
                #expect(try await po.org.call(.POST, base + "/issue", body: PurchaseOrderIssueDTO(draftId: first.id, edit: 1), token: reader.token).status == .notFound)
            }
            for path in [po.orders, po.rules, "\(po.orders)/\(first.id)", "companies/\(UUID())/purchase-orders"] {
                #expect(try await po.org.call(.GET, path, token: reader.token).status == .forbidden)
            }
            let empty = try await po.org.call(.GET, "companies/\(west)/purchase-orders", token: reader.token)
            #expect(try empty.content.decode(Page<PurchaseOrderDTO>.self).metadata.total == 0)
        }
    }

    @Test func purchaseOrderStorageIsScopedAndImmutable() async throws {
        try await withApp { app in
            let po = try await PurchasingFixture(app)
            let other = try await PurchasingFixture(app, code: "OTHER")
            try await po.policy()
            let order = try await po.order(), draft = try await po.order()
            #expect(try await po.issue(order.id).status == .ok)
            let issuedID = try #require(try await po.get(order.id).currentIssue?.id)
            let issued = try #require(try await PurchaseOrderRevision.find(issuedID, on: app.db))
            let line = try #require(try await issued.lines(on: app.db).first)
            let draftID = try #require(draft.draft?.id)
            let sql = try app.db.requireSQL()
            let west = try await createCompany(app.db, po.org.organizationID, "WEST")

            // Composite references keep every row in one organization, company, vendor and order.
            let misplacedLine = line.copyForTest(to: draftID)
            await #expect(throws: (any Error).self) { try await misplacedLine.create(on: app.db) }
            let foreignAccount = try #require(try await PurchaseOrderRevision.find(draftID, on: app.db)?.lines(on: app.db).first).copyForTest(to: draftID)
            foreignAccount.glAccountID = other.account
            foreignAccount.lineNumber = 2
            await #expect(throws: (any Error).self) { try await foreignAccount.create(on: app.db) }
            let wrongCompany = try DocumentAction(.write, on: issued, actorID: po.org.requester.requireID())
            wrongCompany.companyID = west
            await #expect(throws: (any Error).self) { try await wrongCompany.create(on: app.db) }
            let foreignVendor = try PurchaseOrder(company: #require(await Company.find(po.org.companyID, on: app.db)), vendorID: other.vendorID,
                                                  importSource: nil, actorID: po.org.requester.requireID())
            await #expect(throws: (any Error).self) { try await foreignVendor.create(on: app.db) }
            let orderID = order.id, vendorVersion = try #require(issued.vendorVersionID), lineID = try line.requireID()
            let secondID = draft.id

            for statement: SQLQueryString in [
                "UPDATE purchase_order_revisions SET total = 1 WHERE id = \(bind: issuedID)",
                "UPDATE purchase_order_revisions SET duty_evidence = '{}' WHERE id = \(bind: issuedID)",
                "DELETE FROM purchase_order_revisions WHERE id = \(bind: issuedID)",
                "UPDATE purchase_order_revision_lines SET total = 1 WHERE id = \(bind: lineID)",
                "DELETE FROM purchase_order_revision_lines WHERE id = \(bind: lineID)",
                "UPDATE purchase_order_lines SET created_at = now()",
                "DELETE FROM purchase_order_lines",
                "UPDATE document_actions SET edit = 2", "DELETE FROM document_actions",
                "TRUNCATE purchase_order_revision_lines", "TRUNCATE document_actions",
                "UPDATE purchase_orders SET number = 9 WHERE id = \(bind: orderID)",
                "UPDATE purchase_orders SET company_id = \(bind: west) WHERE id = \(bind: secondID)",
                "UPDATE purchase_orders SET revision = 3 WHERE id = \(bind: orderID)",
                "DELETE FROM purchase_orders WHERE id = \(bind: secondID)",
                "UPDATE purchase_order_revisions SET vendor_version_id = \(bind: vendorVersion) WHERE id = \(bind: draftID)",
            ] {
                await #expect(throws: (any Error).self) { try await sql.raw(statement).run() }
            }
        }
    }
}

private extension PurchaseOrderRevisionLine {
    func copyForTest(to revisionID: UUID) -> PurchaseOrderRevisionLine {
        let draft = PurchaseOrderRevision()
        draft.id = revisionID
        return try! copy(to: draft)
    }
}
