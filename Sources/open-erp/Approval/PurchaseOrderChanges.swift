import Fluent
import SQLKit
import Vapor

/// The exact draft and evidence an issue was submitted with.
struct PurchaseOrderIssue: Content, Equatable {
    var companyId: UUID
    var purchaseOrderId: UUID
    var draftId: UUID
    var edit: Int
    var baseRevision: Int?
    var vendorVersionId: UUID
    var currency: String
    var total: String
    var containsTwoWay: Bool
    var issueDate: CalendarDate
    var expectedByDate: CalendarDate?
    var closeReason: String?
    /// Everyone who wrote or adopted the draft.
    var contributorIds: [UUID]
    var lines: [PurchaseOrderLineDTO]
}

/// What receipts and bills have taken from a line, in its units or fee amount.
struct LineConsumption {
    var received: Decimal
    var billed: Decimal
}

enum PurchaseOrderChanges {
    static func require(
        _ id: UUID, companyID: UUID, organizationID: UUID, lock: Bool = false, on db: any Database
    ) async throws -> PurchaseOrder {
        if lock {
            try await db.requireSQL().raw("""
                SELECT id FROM purchase_orders
                WHERE id = \(bind: id) AND company_id = \(bind: companyID) AND organization_id = \(bind: organizationID)
                FOR NO KEY UPDATE
                """).run()
        }
        guard let order = try await PurchaseOrder.scoped(organizationID, companyID: companyID, on: db).filter(\.$id == id).first() else {
            throw Abort(.notFound, reason: "Purchase order not found")
        }
        return order
    }

    /// Locks the order's company, vendor and order in that order, so rules and evidence hold still for a decision.
    static func lockDocuments(of orderID: UUID, companyID: UUID, organizationID: UUID, on db: any Database) async throws {
        let sql = try db.requireSQL()
        try await sql.raw("""
            SELECT id FROM companies WHERE id = \(bind: companyID) AND organization_id = \(bind: organizationID) FOR NO KEY UPDATE
            """).run()
        try await sql.raw("""
            SELECT id FROM vendors WHERE organization_id = \(bind: organizationID) AND id = (
                SELECT vendor_id FROM purchase_orders
                WHERE id = \(bind: orderID) AND company_id = \(bind: companyID) AND organization_id = \(bind: organizationID)
            ) FOR SHARE
            """).run()
        try await sql.raw("""
            SELECT id FROM purchase_orders
            WHERE id = \(bind: orderID) AND company_id = \(bind: companyID) AND organization_id = \(bind: organizationID)
            FOR NO KEY UPDATE
            """).run()
    }

    static func requireDraft(_ order: PurchaseOrder, on db: any Database) async throws -> PurchaseOrderRevision {
        guard let draft = try await PurchaseOrderRevision.working(order.requireID(), on: db).first() else {
            throw Abort(.notFound, reason: "Purchase order has no draft")
        }
        return draft
    }

    /// A stale draft ID or edit conflicts, including when the draft is gone.
    static func requireDraft(_ order: PurchaseOrder, id: UUID, edit: Int, on db: any Database) async throws -> PurchaseOrderRevision {
        guard let draft = try await PurchaseOrderRevision.working(order.requireID(), on: db)
            .filter(\.$id == id).filter(\.$edit == edit).first()
        else { throw Abort(.conflict, reason: "The draft changed; reload it and try again") }
        return draft
    }

    static func create(_ terms: PurchaseOrderCreateDTO, companyID: UUID, organizationID: UUID, actor: User, on db: any Database) async throws -> PurchaseOrder {
        let company = try await Company.requireLedgerCompany(companyID, organizationID: organizationID, on: db)
        guard try await Vendor.scoped(organizationID, on: db).filter(\.$id == terms.vendorId).first() != nil else {
            throw Abort(.badRequest, reason: "vendorId must identify a vendor in this organization")
        }
        if let source = terms.importSource, source.isBlank {
            throw Abort(.badRequest, reason: "importSource cannot be blank")
        }
        let order = try PurchaseOrder(company: company, vendorID: terms.vendorId, importSource: terms.importSource, actorID: actor.requireID())
        try await order.create(on: db)
        let draft = try PurchaseOrderRevision(
            order: order, issueDate: terms.issueDate, expectedByDate: terms.expectedByDate, actorID: actor.requireID()
        )
        let lines = try await terms.makeLines(for: draft, order: order, on: db)
        draft.total = lines.reduce(0) { $0 + $1.total }
        try await draft.create(on: db)
        try await lines.create(on: db)
        try await recordWrite(draft, actor: actor, on: db)
        return order
    }

    static func replace(_ terms: PurchaseOrderDraftDTO, of order: PurchaseOrder, actor: User, on db: any Database) async throws -> PurchaseOrderRevision {
        let draft = try await requireDraft(order, id: terms.draftId, edit: terms.edit, on: db)
        guard draft.closeReason == nil else {
            throw Abort(.conflict, reason: "A short-close retains the issued terms; discard it to amend the order")
        }
        let lines = try await terms.makeLines(for: draft, order: order, on: db)
        try await PurchaseOrderRevisionLine.query(on: db).filter(\.$revisionID == draft.requireID()).delete()
        try await lines.create(on: db)
        draft.issueDate = terms.issueDate
        draft.expectedByDate = terms.expectedByDate
        draft.total = lines.reduce(0) { $0 + $1.total }
        draft.edit += 1
        draft.updatedBy = try actor.requireID()
        try await draft.update(on: db)
        try await recordWrite(draft, actor: actor, on: db)
        try await touch(order, actor: actor, on: db)
        return draft
    }

    /// Opens a draft from the current issue, to change its terms or to close what remains.
    static func amend(_ order: PurchaseOrder, closeReason: String?, actor: User, on db: any Database) async throws -> PurchaseOrderRevision {
        if let closeReason, closeReason.isBlank {
            throw Abort(.badRequest, reason: "closeReason cannot be blank")
        }
        guard order.status == .open else {
            throw Abort(.conflict, reason: "Only an open purchase order can be amended")
        }
        guard try await PurchaseOrderRevision.working(order.requireID(), on: db).first() == nil else {
            throw Abort(.conflict, reason: "The purchase order already has a draft")
        }
        let current = try await currentIssue(order, on: db)
        let draft = try PurchaseOrderRevision(
            order: order, issueDate: current.issueDate, expectedByDate: current.expectedByDate,
            closeReason: closeReason, actorID: actor.requireID()
        )
        draft.total = current.total
        try await draft.create(on: db)
        try await current.lines(on: db).map { try $0.copy(to: draft) }.create(on: db)
        try await recordWrite(draft, actor: actor, on: db)
        try await touch(order, actor: actor, on: db)
        return draft
    }

    static func discard(_ order: PurchaseOrder, actor: User, on db: any Database) async throws {
        let draft = try await requireDraft(order, on: db)
        draft.status = .discarded
        draft.updatedBy = try actor.requireID()
        try await draft.update(on: db)
        if order.status == .draft { order.status = .discarded }
        try await touch(order, actor: actor, on: db)
    }

    static func currentIssue(_ order: PurchaseOrder, on db: any Database) async throws -> PurchaseOrderRevision {
        guard let current = try await PurchaseOrderRevision.issued(order.requireID(), on: db)
            .filter(\.$revision == order.revision).first()
        else { throw Abort(.internalServerError, reason: "Current issue unavailable") }
        return current
    }

    private static func recordWrite(_ draft: PurchaseOrderRevision, actor: User, on db: any Database) async throws {
        let kind: DocumentActionKind = actor.kind == .person ? .write : .machineWrite
        try await DocumentAction(kind, on: draft, actorID: actor.requireID()).create(on: db)
    }

    /// Orders list by their latest activity, so every draft change advances `updatedAt`.
    private static func touch(_ order: PurchaseOrder, actor: User, on db: any Database) async throws {
        order.updatedBy = try actor.requireID()
        order.updatedAt = Date()
        try await order.update(on: db)
    }
}

extension PurchaseOrderChanges {
    /// Pins the draft, vendor version and contributors under the document locks.
    static func proposeIssue(_ order: PurchaseOrder, draft: PurchaseOrderRevision, on db: any Database) async throws -> PurchaseOrderIssue {
        let vendor = try await VendorChanges.require(order.vendorID, organizationID: order.organizationID, on: db)
        let lines = try await draft.lines(on: db)
        return try await PurchaseOrderIssue(
            companyId: order.companyID, purchaseOrderId: order.requireID(), draftId: draft.requireID(), edit: draft.edit,
            baseRevision: draft.baseRevision, vendorVersionId: VendorChanges.currentVersion(of: vendor, on: db).requireID(),
            currency: order.currency, total: draft.total.description, containsTwoWay: lines.contains { $0.matchPolicy == .twoWay },
            issueDate: draft.issueDate, expectedByDate: draft.expectedByDate, closeReason: draft.closeReason,
            contributorIds: ProcurementDuties.writers(draft, on: db).sorted { $0.uuidString < $1.uuidString },
            lines: lines.map(PurchaseOrderLineDTO.init)
        )
    }

    static func checkIssue(_ issue: PurchaseOrderIssue, organizationID: UUID, on db: any Database) async throws {
        try await lockDocuments(of: issue.purchaseOrderId, companyID: issue.companyId, organizationID: organizationID, on: db)
        _ = try await Company.requireLedgerCompany(issue.companyId, organizationID: organizationID, on: db)
        let order = try await require(issue.purchaseOrderId, companyID: issue.companyId, organizationID: organizationID, on: db)
        let draft = try await requireDraft(order, id: issue.draftId, edit: issue.edit, on: db)
        guard try await proposeIssue(order, draft: draft, on: db) == issue, order.revision == issue.baseRevision else {
            throw Abort(.conflict, reason: "The draft, its contributors or the vendor changed; submit it again")
        }
        guard try await !ProcurementDuties.needsAdoption(draft, on: db) else {
            throw Abort(.conflict, reason: "A service account edited this draft; a person must adopt the current edit")
        }
        guard order.status == (issue.baseRevision == nil ? .draft : .open) else {
            throw Abort(.conflict, reason: "A \(order.status.rawValue) purchase order cannot be issued")
        }
        guard issue.closeReason == nil else { return }

        let vendor = try await VendorChanges.require(order.vendorID, organizationID: organizationID, on: db)
        guard vendor.active, vendor.allowNewPurchasingTxns else {
            throw Abort(.conflict, reason: "The vendor does not permit new purchasing transactions")
        }
        let accountIDs = Set(issue.lines.map(\.glAccountId))
        try await db.requireSQL().raw("""
            SELECT id FROM gl_accounts WHERE organization_id = \(bind: organizationID) AND id IN (\(binds: Array(accountIDs)))
            ORDER BY id FOR SHARE
            """).run()
        let eligible = try await GLAccount.query(on: db, organizationID: organizationID)
            .filter(\.$id ~~ Array(accountIDs)).filter(\.$active == true).count()
        guard eligible == accountIDs.count else {
            throw Abort(.conflict, reason: "Every line needs an active GL account")
        }
        if issue.baseRevision != nil {
            let current = try await currentIssue(order, on: db).lines(on: db)
            try await checkFloors(
                current: current, proposed: draft.lines(on: db), consumption: consumption(order, on: db)
            )
        }
    }

    /// Receiving and billing will read their posted rows here under the order lock.
    static func consumption(_ order: PurchaseOrder, on db: any Database) async throws -> [UUID: LineConsumption] { [:] }

    /// A consumed line keeps its identity and at least the commitment already received or billed.
    static func checkFloors(
        current: [PurchaseOrderRevisionLine], proposed: [PurchaseOrderRevisionLine], consumption: [UUID: LineConsumption]
    ) throws {
        let proposed = Dictionary(uniqueKeysWithValues: proposed.map { ($0.lineID, $0) })
        for before in current {
            guard let used = consumption[before.lineID] else { continue }
            guard let after = proposed[before.lineID] else {
                throw Abort(.conflict, reason: "Line \(before.lineNumber) has been consumed and cannot be removed")
            }
            guard after.matchBasis == before.matchBasis, after.unit == before.unit, after.matchPolicy == before.matchPolicy else {
                throw Abort(.conflict, reason: "Line \(before.lineNumber) has been consumed; its basis, unit and match policy are fixed")
            }
            guard after.commitment >= max(used.received, used.billed) else {
                throw Abort(.conflict, reason: "Line \(before.lineNumber) cannot commit less than has been received or billed")
            }
        }
    }

    static func applyIssue(_ issue: PurchaseOrderIssue, approval: ApprovalRequest, on db: any Database) async throws {
        let organizationID = approval.$organization.id
        let order = try await require(issue.purchaseOrderId, companyID: issue.companyId, organizationID: organizationID, on: db)
        let draft = try await requireDraft(order, id: issue.draftId, edit: issue.edit, on: db)
        let revision = (issue.baseRevision ?? 0) + 1
        draft.status = .issued
        draft.revision = revision
        draft.vendorVersionID = issue.vendorVersionId
        draft.dutyEvidence = try await ProcurementDuties.evidence(of: approval, issue: issue, on: db)
        draft.approvalRequestID = try approval.requireID()
        draft.issuedAt = Date()
        draft.updatedBy = approval.$requestedBy.id
        try await draft.update(on: db)
        if order.number == nil {
            // The company lock held since checkIssue serializes numbering.
            let latest = try await PurchaseOrder.scoped(organizationID, companyID: issue.companyId, on: db).max(\.$number)
            order.number = (latest ?? 0) + 1
        }
        order.revision = revision
        order.status = issue.closeReason == nil ? .open : .closed
        order.updatedBy = approval.$requestedBy.id
        try await order.update(on: db)
    }
}

extension PurchaseOrderRevisionLine {
    /// What the line commits to, in its units or fee amount.
    var commitment: Decimal { quantity ?? fee ?? 0 }

    func copy(to draft: PurchaseOrderRevision) throws -> PurchaseOrderRevisionLine {
        let copy = PurchaseOrderRevisionLine()
        copy.organizationID = organizationID
        copy.purchaseOrderID = purchaseOrderID
        copy.revisionID = try draft.requireID()
        copy.lineID = lineID
        copy.lineNumber = lineNumber
        copy.lineDescription = lineDescription
        copy.itemType = itemType
        copy.glAccountID = glAccountID
        copy.matchBasis = matchBasis
        copy.matchPolicy = matchPolicy
        copy.unit = unit
        copy.quantity = quantity
        copy.unitPrice = unitPrice
        copy.fee = fee
        copy.tax = tax
        copy.freight = freight
        copy.total = total
        copy.manufacturer = manufacturer
        copy.partNumber = partNumber
        copy.vendorSKU = vendorSKU
        return copy
    }
}
