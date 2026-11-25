import Fluent
import Vapor

struct PurchaseOrderLineDraft: Content {
    /// The stable ID of an existing line. Omit it to add a line.
    var id: UUID?
    var description: String
    var itemType: PurchaseItemType
    var glAccountId: UUID
    var matchBasis: MatchBasis
    var matchPolicy: MatchPolicy?
    var unit: String?
    var quantity: String?
    var unitPrice: String?
    var fee: String?
    var tax: String?
    var freight: String?
    var manufacturer: String?
    var partNumber: String?
    var vendorSku: String?
}

protocol PurchaseOrderTerms: Content {
    var currency: String { get }
    var issueDate: CalendarDate { get }
    var expectedByDate: CalendarDate? { get }
    var lines: [PurchaseOrderLineDraft] { get }
}

struct PurchaseOrderCreateDTO: PurchaseOrderTerms {
    var vendorId: UUID
    var importSource: String?
    var currency: String
    var issueDate: CalendarDate
    var expectedByDate: CalendarDate?
    var lines: [PurchaseOrderLineDraft]
}

struct PurchaseOrderDraftDTO: PurchaseOrderTerms {
    var draftId: UUID
    var edit: Int
    var currency: String
    var issueDate: CalendarDate
    var expectedByDate: CalendarDate?
    var lines: [PurchaseOrderLineDraft]
}

struct PurchaseOrderAmendmentDTO: Content {
    /// Proposes closing the remaining commitment instead of changing terms.
    var closeReason: String?
}

struct PurchaseOrderIssueDTO: Content {
    var draftId: UUID
    var edit: Int
    /// Accepts responsibility for a draft that a service account edited.
    var adopt: Bool?
}

/// Rejects totals, which only the server computes.
struct ClientTotals: Decodable {
    private enum CodingKeys: String, CodingKey { case total, lines }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard !container.contains(.total) else { throw Abort(.badRequest, reason: "total is computed by the server") }
        _ = try container.decodeIfPresent([ClientTotals].self, forKey: .lines)
    }
}

struct PurchaseOrderLineDTO: Content, Equatable {
    var id: UUID
    var lineNumber: Int
    var description: String
    var itemType: PurchaseItemType
    var glAccountId: UUID
    var matchBasis: MatchBasis
    var matchPolicy: MatchPolicy
    var unit: String?
    var quantity: String?
    var unitPrice: String?
    var fee: String?
    var tax: String
    var freight: String
    var total: String
    var manufacturer: String?
    var partNumber: String?
    var vendorSku: String?

    init(_ line: PurchaseOrderRevisionLine) {
        id = line.lineID
        lineNumber = line.lineNumber
        description = line.lineDescription
        itemType = line.itemType
        glAccountId = line.glAccountID
        matchBasis = line.matchBasis
        matchPolicy = line.matchPolicy
        unit = line.unit
        quantity = line.quantity?.description
        unitPrice = line.unitPrice?.description
        fee = line.fee?.description
        tax = line.tax.description
        freight = line.freight.description
        total = line.total.description
        manufacturer = line.manufacturer
        partNumber = line.partNumber
        vendorSku = line.vendorSKU
    }
}

struct PurchaseOrderRevisionDTO: Content {
    var id: UUID
    var purchaseOrderId: UUID
    var status: PurchaseOrderRevisionStatus
    var edit: Int
    var baseRevision: Int?
    var revision: Int?
    var issueDate: CalendarDate
    var expectedByDate: CalendarDate?
    var closeReason: String?
    var total: String
    /// A draft's service account edit that a person has yet to adopt.
    var needsAdoption: Bool?
    var vendorVersionId: UUID?
    var dutyEvidence: DutyEvidence?
    var approvalRequestId: UUID?
    var issuedAt: Date?
    var createdById: UUID
    var updatedById: UUID
    var createdAt: Date?
    var updatedAt: Date?
    var lines: [PurchaseOrderLineDTO]?

    init(_ revision: PurchaseOrderRevision) throws {
        id = try revision.requireID()
        purchaseOrderId = revision.purchaseOrderID
        status = revision.status
        edit = revision.edit
        baseRevision = revision.baseRevision
        self.revision = revision.revision
        issueDate = revision.issueDate
        expectedByDate = revision.expectedByDate
        closeReason = revision.closeReason
        total = revision.total.description
        vendorVersionId = revision.vendorVersionID
        dutyEvidence = revision.dutyEvidence
        approvalRequestId = revision.approvalRequestID
        issuedAt = revision.issuedAt
        createdById = revision.createdBy
        updatedById = revision.updatedBy
        createdAt = revision.createdAt
        updatedAt = revision.updatedAt
    }

    static func detail(_ revision: PurchaseOrderRevision, on db: any Database) async throws -> Self {
        var dto = try Self(revision)
        dto.lines = try await revision.lines(on: db).map(PurchaseOrderLineDTO.init)
        if revision.status == .draft {
            dto.needsAdoption = try await ProcurementDuties.needsAdoption(revision, on: db)
        }
        return dto
    }
}

struct PurchaseOrderDTO: Content {
    struct Issue: Content {
        var id: UUID
        var revision: Int
        var issueDate: CalendarDate
        var total: String
    }

    struct Draft: Content {
        var id: UUID
        var edit: Int
        var total: String
    }

    var id: UUID
    var companyId: UUID
    var vendorId: UUID
    var number: Int64?
    var status: PurchaseOrderStatus
    var currency: String
    var importSource: String?
    var currentIssue: Issue?
    var draft: Draft?
    var createdById: UUID
    var updatedById: UUID
    var createdAt: Date?
    var updatedAt: Date?

    init(_ order: PurchaseOrder, revisions: [PurchaseOrderRevision]) throws {
        id = try order.requireID()
        companyId = order.companyID
        vendorId = order.vendorID
        number = order.number
        status = order.status
        currency = order.currency
        importSource = order.importSource
        for revision in revisions {
            let revisionID = try revision.requireID()
            if revision.status == .draft {
                draft = Draft(id: revisionID, edit: revision.edit, total: revision.total.description)
            } else if let issued = revision.revision, issued == order.revision {
                currentIssue = Issue(id: revisionID, revision: issued, issueDate: revision.issueDate, total: revision.total.description)
            }
        }
        createdById = order.createdBy
        updatedById = order.updatedBy
        createdAt = order.createdAt
        updatedAt = order.updatedAt
    }

    static func load(_ orders: [PurchaseOrder], on db: any Database) async throws -> [Self] {
        let orderIDs = try orders.map { try $0.requireID() }
        guard !orderIDs.isEmpty else { return [] }
        let revisions = try await PurchaseOrderRevision.query(on: db)
            .join(PurchaseOrder.self, on: \PurchaseOrderRevision.$purchaseOrderID == \PurchaseOrder.$id)
            .filter(\.$purchaseOrderID ~~ orderIDs)
            .group(.or) { $0.filter(\.$status == .draft).filter(\PurchaseOrderRevision.$revision == \PurchaseOrder.$revision) }
            .all()
        let grouped = Dictionary(grouping: revisions, by: \.purchaseOrderID)
        return try orders.map { try Self($0, revisions: grouped[$0.requireID()] ?? []) }
    }

    static func load(_ order: PurchaseOrder, on db: any Database) async throws -> Self {
        guard let dto = try await load([order], on: db).first else { throw Abort(.notFound) }
        return dto
    }
}

struct DutyRulesDTO: Content {
    var expectedVersion: Int
    var rules: [[Duty]]
}
