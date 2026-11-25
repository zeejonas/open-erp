import Fluent
import Vapor
import VaporToOpenAPI

private struct PurchaseOrderFilters: ListFilters {
    static let keys: Set<String> = ["status", "vendorId"]
    var status: PurchaseOrderStatus?
    var vendorId: UUID?

    static func validations(_ validations: inout Validations) {
        validations.add("status", as: String.self, is: .in(PurchaseOrderStatus.allCases.map(\.rawValue)), required: false)
        validations.add("vendorId", as: UUID.self, required: false)
    }
}

struct PurchaseOrderController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let orders = routes.grouped(AuthMiddleware(), OrganizationMiddleware()).grouped("companies", ":companyID", "purchase-orders")
        let order = orders.grouped(":orderID")
        let headers = OpenAPIParameters.type(OrganizationHeaders.self)
        orders.get(use: list).openAPI(
            summary: "List purchase orders",
            description: "Requires purchase_order:read at the company. Exact status and vendorId filters. Ordered by updatedAt descending and id ascending. Orders are returned without lines.",
            query: [.type(ListPage.self), .type(PurchaseOrderFilters.self)], headers: headers,
            response: .type(of: PurchaseOrderDTO.listExample), auth: .bearer()
        ).problemResponses(.badRequest)
        orders.on(.POST, body: .collect(maxSize: "256kb"), use: create).openAPI(
            summary: "Create draft purchase order",
            description: "Requires purchase_order:create at the company. Accepts 1 to 200 ordered lines and a body of up to 256 KB. The server computes totals. Set importSource for an order opened in another system.",
            headers: headers, body: .type(PurchaseOrderCreateDTO.self), response: .type(PurchaseOrderDTO.self), auth: .bearer()
        ).problemResponses(.badRequest, .notFound, .payloadTooLarge, .unsupportedMediaType)
        order.get(use: show).openAPI(
            summary: "Get purchase order",
            description: "Requires purchase_order:read at the company. Refers to the current issue and the working draft.",
            headers: headers, response: .type(PurchaseOrderDTO.self), auth: .bearer()
        ).problemResponses(.badRequest, .notFound)

        order.get("draft", use: showDraft).openAPI(
            summary: "Get purchase order draft", description: "Requires purchase_order:read at the company. Includes ordered lines.",
            headers: headers, response: .type(PurchaseOrderRevisionDTO.self), auth: .bearer()
        ).problemResponses(.badRequest, .notFound)
        order.post("draft", use: amend).openAPI(
            summary: "Open purchase order amendment",
            description: "Requires purchase_order:create at the company. Copies the current issue into a draft. A closeReason proposes closing the remaining commitment.",
            headers: headers, body: .type(PurchaseOrderAmendmentDTO.self), response: .type(PurchaseOrderRevisionDTO.self), auth: .bearer()
        ).problemResponses(.badRequest, .notFound, .conflict, .payloadTooLarge, .unsupportedMediaType)
        order.on(.PUT, "draft", body: .collect(maxSize: "256kb"), use: replaceDraft).openAPI(
            summary: "Replace purchase order draft",
            description: "Requires purchase_order:create at the company and the current draftId and edit. Replaces all terms and advances the edit. A line keeps its identity when its id is sent. Accepts a body of up to 256 KB.",
            headers: headers, body: .type(PurchaseOrderDraftDTO.self), response: .type(PurchaseOrderRevisionDTO.self), auth: .bearer()
        ).problemResponses(.badRequest, .notFound, .conflict, .payloadTooLarge, .unsupportedMediaType)
        order.delete("draft", use: discardDraft).openAPI(
            summary: "Discard purchase order draft",
            description: "Requires purchase_order:create at the company. An order that was never issued becomes discarded. Otherwise the current issue stays in effect.",
            headers: headers, responseDescription: "Discarded", statusCode: 204, auth: .bearer()
        ).problemResponses(.badRequest, .notFound)
        order.post("issue", use: issue).ledgerTransitionDocumentation(
            "Issue purchase order",
            description: "Requires purchase_order:issue at the company and a matching approval policy. Only a person can issue. Set adopt to take responsibility for a draft that a service account edited.",
            body: .type(PurchaseOrderIssueDTO.self)
        )

        let revisions = order.grouped("revisions")
        revisions.get(use: listRevisions).openAPI(
            summary: "List issued purchase order revisions",
            description: "Requires purchase_order:read at the company. Ordered by createdAt descending and id ascending. Revisions are returned without lines.",
            query: .type(ListPage.self), headers: headers, response: .type(of: PurchaseOrderRevisionDTO.listExample), auth: .bearer()
        ).problemResponses(.badRequest, .notFound)
        revisions.get(":revision", use: showRevision).openAPI(
            summary: "Get issued purchase order revision",
            description: "Requires purchase_order:read at the company. Identified by its revision number. Includes ordered lines.",
            headers: headers, response: .type(PurchaseOrderRevisionDTO.self), auth: .bearer()
        ).problemResponses(.badRequest, .notFound)
    }

    @Sendable func list(req: Request) async throws -> Page<PurchaseOrderDTO> {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.purchaseOrderRead, at: companyID)
        let (filters, page) = try req.listParameters(PurchaseOrderFilters.self)
        let query = PurchaseOrder.scoped(req.organizationID, companyID: companyID, on: req.db)
        if let status = filters.status { query.filter(\.$status == status) }
        if let vendorID = filters.vendorId { query.filter(\.$vendorID == vendorID) }
        let results = try await query.newestFirst(\.$updatedAt).paginate(page)
        return try await Page(items: PurchaseOrderDTO.load(results.items, on: req.db), metadata: results.metadata)
    }

    @Sendable func create(req: Request) async throws -> PurchaseOrderDTO {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.purchaseOrderCreate, at: companyID)
        _ = try req.content.decode(ClientTotals.self)
        let terms = try req.content.decode(PurchaseOrderCreateDTO.self)
        let actor = req.user, organizationID = req.organizationID
        return try await req.db.auditedTransaction(req.auditContext()) { db in
            let order = try await PurchaseOrderChanges.create(terms, companyID: companyID, organizationID: organizationID, actor: actor, on: db)
            return try await PurchaseOrderDTO.load(order, on: db)
        }
    }

    @Sendable func show(req: Request) async throws -> PurchaseOrderDTO {
        try await PurchaseOrderDTO.load(readable(req), on: req.db)
    }

    @Sendable func showDraft(req: Request) async throws -> PurchaseOrderRevisionDTO {
        try await PurchaseOrderRevisionDTO.detail(PurchaseOrderChanges.requireDraft(readable(req), on: req.db), on: req.db)
    }

    @Sendable func amend(req: Request) async throws -> PurchaseOrderRevisionDTO {
        let closeReason = try req.content.decode(PurchaseOrderAmendmentDTO.self).closeReason
        return try await write(req) { order, actor, db in
            let draft = try await PurchaseOrderChanges.amend(order, closeReason: closeReason, actor: actor, on: db)
            return try await .detail(draft, on: db)
        }
    }

    @Sendable func replaceDraft(req: Request) async throws -> PurchaseOrderRevisionDTO {
        _ = try req.content.decode(ClientTotals.self)
        let terms = try req.content.decode(PurchaseOrderDraftDTO.self)
        return try await write(req) { order, actor, db in
            let draft = try await PurchaseOrderChanges.replace(terms, of: order, actor: actor, on: db)
            return try await .detail(draft, on: db)
        }
    }

    @Sendable func discardDraft(req: Request) async throws -> HTTPStatus {
        try await write(req) { order, actor, db in
            try await PurchaseOrderChanges.discard(order, actor: actor, on: db)
            return .noContent
        }
    }

    @Sendable func issue(req: Request) async throws -> ApprovalOutcome<GetApprovalRequestDTO> {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.purchaseOrderIssue, at: companyID)
        try req.requirePerson()
        let body = try req.content.decode(PurchaseOrderIssueDTO.self)
        let requesterID = try req.userID(), orderID = try req.ledgerID("orderID"), organizationID = req.organizationID
        let approval = try await req.db.auditedTransaction(req.auditContext()) { db in
            try await PurchaseOrderChanges.lockDocuments(of: orderID, companyID: companyID, organizationID: organizationID, on: db)
            let order = try await PurchaseOrderChanges.require(orderID, companyID: companyID, organizationID: organizationID, on: db)
            let draft = try await PurchaseOrderChanges.requireDraft(order, id: body.draftId, edit: body.edit, on: db)
            if body.adopt == true, try await ProcurementDuties.needsAdoption(draft, on: db) {
                try await DocumentAction(.adopt, on: draft, actorID: requesterID).create(on: db)
            }
            let issue = try await PurchaseOrderChanges.proposeIssue(order, draft: draft, on: db)
            return try await submitTransition(
                Transition(
                    organizationID: organizationID, permission: .purchaseOrderIssue, companyID: companyID,
                    amount: draft.total, currency: order.currency, containsTwoWay: issue.containsTwoWay
                ),
                change: .purchaseOrderIssue(issue), requesterID: requesterID, on: db
            )
        }
        return approval.transitionOutcome
    }

    @Sendable func listRevisions(req: Request) async throws -> Page<PurchaseOrderRevisionDTO> {
        let order = try await readable(req)
        let (_, page) = try req.listParameters(NoFilters.self)
        return try await PurchaseOrderRevision.issued(order.requireID(), on: req.db)
            .newestFirst(\.$createdAt).paginate(page).map(PurchaseOrderRevisionDTO.init)
    }

    @Sendable func showRevision(req: Request) async throws -> PurchaseOrderRevisionDTO {
        let order = try await readable(req)
        guard let number = req.parameters.get("revision", as: Int.self) else {
            throw Abort(.badRequest, reason: "revision must be a number")
        }
        guard let revision = try await PurchaseOrderRevision.issued(order.requireID(), on: req.db).filter(\.$revision == number).first() else {
            throw Abort(.notFound, reason: "Issued revision not found")
        }
        return try await .detail(revision, on: req.db)
    }

    private func readable(_ req: Request) async throws -> PurchaseOrder {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.purchaseOrderRead, at: companyID)
        return try await PurchaseOrderChanges.require(
            req.ledgerID("orderID"), companyID: companyID, organizationID: req.organizationID, on: req.db
        )
    }

    /// Runs a draft change under the company and order locks.
    private func write<T: Sendable>(
        _ req: Request, _ change: @escaping @Sendable (PurchaseOrder, User, any Database) async throws -> T
    ) async throws -> T {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.purchaseOrderCreate, at: companyID)
        let actor = req.user, orderID = try req.ledgerID("orderID"), organizationID = req.organizationID
        return try await req.db.auditedTransaction(req.auditContext()) { db in
            _ = try await Company.requireLedgerCompany(companyID, organizationID: organizationID, lock: true, on: db)
            let order = try await PurchaseOrderChanges.require(
                orderID, companyID: companyID, organizationID: organizationID, lock: true, on: db
            )
            return try await change(order, actor, db)
        }
    }
}
