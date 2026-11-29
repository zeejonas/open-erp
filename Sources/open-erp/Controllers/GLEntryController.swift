import Fluent
import SQLKit
import Vapor
import VaporToOpenAPI

struct GLEntryDraft: Content {
    var postingDate: CalendarDate
    var currency: String
    var description: String?
    var lines: [GLEntryLineDraft]

    func makeLines(
        company: Company, entryID: UUID, actorID: UUID, on db: any Database
    ) async throws -> [GLEntryLine] {
        guard currency == company.baseCurrency else {
            throw Abort(.badRequest, reason: "currency must match the company base currency")
        }
        guard (1...200).contains(lines.count) else {
            throw Abort(.badRequest, reason: "lines must contain 1 to 200 items")
        }
        let organizationID = company.$organization.id
        let accountIDs = Set(lines.map(\.accountId))
        let accountCount = try await GLAccount.query(on: db, organizationID: organizationID)
            .filter(\.$id ~~ Array(accountIDs)).count()
        guard accountCount == accountIDs.count else {
            throw Abort(.badRequest, reason: "All accountId values must identify GL accounts in this organization")
        }

        return try lines.enumerated().map { index, line in
            let lineNumber = index + 1
            guard (line.debit == nil) != (line.credit == nil),
                  let amount = line.debit ?? line.credit,
                  let value = Decimal(amount: amount), value > 0,
                  (amount.split(separator: ".").dropFirst().first?.count ?? 0) <= LedgerCurrency.minorUnits(for: currency)
            else {
                throw Abort(.badRequest, reason: "Line \(lineNumber) needs one positive debit or credit decimal string within \(currency) precision")
            }
            return GLEntryLine(
                organizationID: organizationID, entryID: entryID, lineNumber: lineNumber,
                glAccountID: line.accountId, description: line.description,
                debit: line.debit == nil ? 0 : value, credit: line.credit == nil ? 0 : value, createdByID: actorID
            )
        }
    }
}

struct GLEntryLineDraft: Content {
    var accountId: UUID
    var description: String?
    var debit: String?
    var credit: String?
}

struct GLEntryLineDTO: Content {
    var lineNumber: Int
    var accountId: UUID
    var description: String?
    var debit: String?
    var credit: String?

    init(_ line: GLEntryLine) {
        lineNumber = line.lineNumber
        accountId = line.$glAccount.id
        description = line.description
        debit = line.debit == 0 ? nil : line.debit.description
        credit = line.credit == 0 ? nil : line.credit.description
    }
}

struct GLEntryDTO: Content {
    var id: UUID
    var companyId: UUID
    var number: Int64?
    var source: GLEntrySource
    var postingDate: CalendarDate
    var currency: String
    var description: String?
    var status: GLEntryStatus
    var revision: Int
    var postedAt: Date?
    var reversesId: UUID?
    var reversedById: UUID?
    var createdById: UUID?
    var createdAt: Date?
    var updatedAt: Date?
    var lines: [GLEntryLineDTO]?

    init(_ entry: GLEntry, reversedByID: UUID? = nil, lines: [GLEntryLineDTO]? = nil) throws {
        id = try entry.requireID()
        companyId = entry.$company.id
        number = entry.number
        source = entry.source
        postingDate = entry.postingDate
        currency = entry.currency
        description = entry.description
        status = entry.status
        revision = entry.revision
        postedAt = entry.postedAt
        reversesId = entry.$reverses.id
        reversedById = reversedByID
        createdById = entry.$createdBy.id
        createdAt = entry.createdAt
        updatedAt = entry.updatedAt
        self.lines = lines
    }

    static func detail(_ entry: GLEntry, on db: any Database) async throws -> Self {
        let id = try entry.requireID()
        let reversal = try await postedReversals([id], on: db).first
        let lines = try await entry.$lines.query(on: db).sort(\.$lineNumber).all()
        return try Self(entry, reversedByID: reversal?.id, lines: lines.map(GLEntryLineDTO.init))
    }

    fileprivate static func postedReversals(_ originalIDs: [UUID], on db: any Database) async throws -> [GLEntry] {
        guard !originalIDs.isEmpty else { return [] }
        return try await GLEntry.query(on: db).filter(\.$reverses.$id ~~ originalIDs)
            .filter(\.$status == .posted).all()
    }
}

struct GLEntryReversalDraft: Content {
    var postingDate: CalendarDate
}

private struct GLEntryListFilters: ListFilters {
    static let keys: Set<String> = ["status"]
    var status: GLEntryStatus?

    static func validations(_ validations: inout Validations) {
        validations.add("status", as: String.self, is: .in(GLEntryStatus.allCases.map(\.rawValue)), required: false)
    }
}

struct GLEntryController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let entries = routes.grouped(AuthMiddleware(), OrganizationMiddleware())
            .grouped("companies", ":companyID", "gl-entries")
        entries.get(use: index)
            .openAPI(
                summary: "List GL entries",
                description: "Requires gl_entry:read at the company. Ordered by updatedAt descending and id ascending. Entries are returned without lines.",
                query: [.type(ListPage.self), .type(GLEntryListFilters.self)],
                headers: .type(OrganizationHeaders.self), response: .type(of: GLEntryDTO.listExample), auth: .bearer()
            ).problemResponses(.badRequest)
        entries.on(.POST, body: .collect(maxSize: "256kb"), use: create)
            .openAPI(
                summary: "Create draft GL entry",
                description: "Requires gl_entry:create at the company. Accepts 1 to 200 ordered lines and a body of up to 256 KB.",
                headers: .type(OrganizationHeaders.self), body: .type(GLEntryDraft.self),
                response: .type(GLEntryDTO.self), auth: .bearer()
            ).problemResponses(.badRequest, .notFound, .payloadTooLarge, .unsupportedMediaType)

        let entry = entries.grouped(":entryID")
        entry.get(use: show)
            .openAPI(
                summary: "Get GL entry", description: "Requires gl_entry:read at the company. Includes ordered entry lines.",
                headers: .type(OrganizationHeaders.self), response: .type(GLEntryDTO.self), auth: .bearer()
            ).problemResponses(.badRequest, .notFound)
        entry.on(.PUT, body: .collect(maxSize: "256kb"), use: replace)
            .openAPI(
                summary: "Replace draft GL entry",
                description: "Requires gl_entry:create at the company and ownership of the draft. Replaces all lines and increments the revision. Accepts a body of up to 256 KB.",
                headers: .type(OrganizationHeaders.self), body: .type(GLEntryDraft.self),
                response: .type(GLEntryDTO.self), auth: .bearer()
            ).problemResponses(.badRequest, .notFound, .conflict, .payloadTooLarge, .unsupportedMediaType)
        entry.delete(use: delete)
            .openAPI(
                summary: "Delete draft GL entry", description: "Requires gl_entry:create at the company.",
                headers: .type(OrganizationHeaders.self), responseDescription: "Deleted", statusCode: 204, auth: .bearer()
            ).problemResponses(.badRequest, .notFound, .conflict)
        entry.post("post", use: post).ledgerTransitionDocumentation(
            "Post draft GL entry", description: "Requires gl_entry:post at the company, ownership of the draft, and a matching approval policy."
        )
        entry.post("reverse", use: reverse).ledgerTransitionDocumentation(
            "Reverse posted GL entry", description: "Requires gl_entry:reverse at the company and a matching approval policy.",
            body: .type(GLEntryReversalDraft.self)
        )
    }

    @Sendable
    func index(req: Request) async throws -> Page<GLEntryDTO> {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.glEntryRead, at: companyID)
        let (filters, page) = try req.listParameters(GLEntryListFilters.self)
        let query = GLEntry.query(on: req.db, organizationID: req.organizationID, companyID: companyID)
        if let status = filters.status { query.filter(\.$status == status) }
        let results = try await query.newestFirst(\.$updatedAt).paginate(page)
        let reversals = try await GLEntryDTO.postedReversals(results.items.compactMap(\.id), on: req.db)
        var reversalIDs: [UUID: UUID] = [:]
        for reversal in reversals {
            if let original = reversal.$reverses.id { reversalIDs[original] = try reversal.requireID() }
        }
        return try results.map { entry in
            try GLEntryDTO(entry, reversedByID: reversalIDs[entry.requireID()])
        }
    }

    @Sendable
    func show(req: Request) async throws -> GLEntryDTO {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.glEntryRead, at: companyID)
        let entryID = try req.ledgerID("entryID"), organizationID = req.organizationID
        let entry = try await GLEntryChanges.require(entryID, companyID: companyID, organizationID: organizationID, on: req.db)
        return try await GLEntryDTO.detail(entry, on: req.db)
    }

    @Sendable
    func create(req: Request) async throws -> GLEntryDTO {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.glEntryCreate, at: companyID)
        let draft = try req.content.decode(GLEntryDraft.self)
        let actorID = try req.userID(), organizationID = req.organizationID
        return try await req.db.auditedTransaction(req.auditContext()) { db in
            let company = try await Company.requireLedgerCompany(companyID, organizationID: organizationID, on: db)
            let entry = GLEntry(organizationID: organizationID, companyID: companyID,
                postingDate: draft.postingDate, currency: draft.currency, description: draft.description, createdByID: actorID)
            try await entry.create(on: db)
            let lines = try await draft.makeLines(company: company, entryID: entry.requireID(), actorID: actorID, on: db)
            try await lines.create(on: db)
            return try await GLEntryDTO.detail(entry, on: db)
        }
    }

    @Sendable
    func replace(req: Request) async throws -> GLEntryDTO {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.glEntryCreate, at: companyID)
        let draft = try req.content.decode(GLEntryDraft.self)
        let actorID = try req.userID(), entryID = try req.ledgerID("entryID"), organizationID = req.organizationID
        return try await req.db.auditedTransaction(req.auditContext()) { db in
            let entry = try await GLEntryChanges.require(entryID, companyID: companyID, organizationID: organizationID, lock: true, on: db)
            try GLEntryChanges.checkDraft(entry)
            try GLEntryChanges.checkCreator(entry, actorID: actorID)
            let company = try await Company.requireLedgerCompany(companyID, organizationID: organizationID, on: db)
            let lines = try await draft.makeLines(company: company, entryID: entryID, actorID: actorID, on: db)
            try await entry.$lines.query(on: db).delete(force: true)
            try await lines.create(on: db)
            entry.postingDate = draft.postingDate
            entry.currency = draft.currency
            entry.description = draft.description
            entry.revision += 1
            entry.$updatedBy.id = actorID
            try await entry.update(on: db)
            return try await GLEntryDTO.detail(entry, on: db)
        }
    }

    @Sendable
    func delete(req: Request) async throws -> HTTPStatus {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.glEntryCreate, at: companyID)
        let actorID = try req.userID(), entryID = try req.ledgerID("entryID"), organizationID = req.organizationID
        return try await req.db.auditedTransaction(req.auditContext()) { db in
            let entry = try await GLEntryChanges.require(entryID, companyID: companyID, organizationID: organizationID, lock: true, on: db)
            try GLEntryChanges.checkDraft(entry)
            try await entry.softDelete(by: actorID, \.$deletedBy, on: db)
            return .noContent
        }
    }

    @Sendable
    func post(req: Request) async throws -> ApprovalOutcome<GetApprovalRequestDTO> {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.glEntryPost, at: companyID)
        let requesterID = try req.userID(), entryID = try req.ledgerID("entryID"), organizationID = req.organizationID
        let approval = try await req.db.auditedTransaction(req.auditContext()) { db in
            let entry = try await GLEntryChanges.require(entryID, companyID: companyID, organizationID: organizationID, lock: true, on: db)
            try GLEntryChanges.checkDraft(entry)
            try GLEntryChanges.checkCreator(entry, actorID: requesterID)
            let change = ProposedChange.glEntryPost(id: entryID, companyID: companyID, revision: entry.revision)
            let amount = try await GLEntryChanges.totalDebits(entryID, on: db)
            return try await submitTransition(
                Transition(organizationID: organizationID, permission: .glEntryPost, companyID: companyID, amount: amount, currency: entry.currency),
                change: change, requesterID: requesterID, on: db
            )
        }
        return approval.transitionOutcome
    }

    @Sendable
    func reverse(req: Request) async throws -> ApprovalOutcome<GetApprovalRequestDTO> {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.glEntryReverse, at: companyID)
        let date = try req.content.decode(GLEntryReversalDraft.self).postingDate
        let requesterID = try req.userID(), entryID = try req.ledgerID("entryID"), organizationID = req.organizationID
        let approval = try await req.db.auditedTransaction(req.auditContext()) { db in
            let entry = try await GLEntryChanges.require(entryID, companyID: companyID, organizationID: organizationID, lock: true, on: db)
            let change = ProposedChange.glEntryReverse(id: entryID, companyID: companyID, postingDate: date)
            let amount = try await GLEntryChanges.totalDebits(entryID, on: db)
            return try await submitTransition(
                Transition(organizationID: organizationID, permission: .glEntryReverse, companyID: companyID, amount: amount, currency: entry.currency),
                change: change, requesterID: requesterID, on: db
            )
        }
        return approval.transitionOutcome
    }
}
