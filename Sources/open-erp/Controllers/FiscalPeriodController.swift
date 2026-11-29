import Fluent
import Vapor
import VaporToOpenAPI

struct FiscalPeriodDTO: Content {
    var id: UUID
    var companyId: UUID
    var name: String
    var startDate: CalendarDate
    var endDate: CalendarDate
    var status: FiscalPeriodStatus
    var createdAt: Date?
    var updatedAt: Date?

    init(_ period: FiscalPeriod) throws {
        id = try period.requireID()
        companyId = period.$company.id
        name = period.name
        startDate = period.startDate
        endDate = period.endDate
        status = period.status
        createdAt = period.createdAt
        updatedAt = period.updatedAt
    }
}

private struct FiscalPeriodListFilters: ListFilters {
    static let keys: Set<String> = ["status"]
    var status: FiscalPeriodStatus?

    static func validations(_ validations: inout Validations) {
        validations.add("status", as: String.self, is: .in(FiscalPeriodStatus.allCases.map(\.rawValue)), required: false)
    }
}

struct FiscalPeriodController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let periods = routes.grouped(AuthMiddleware(), OrganizationMiddleware())
            .grouped("companies", ":companyID", "fiscal-periods")
        periods.get(use: index)
            .openAPI(
                summary: "List fiscal periods",
                description: "Requires fiscal_period:read at the company. Ordered by updatedAt descending and id ascending.",
                query: [.type(ListPage.self), .type(FiscalPeriodListFilters.self)],
                headers: .type(OrganizationHeaders.self),
                response: .type(of: Page(items: [FiscalPeriodDTO.example], metadata: LedgerExamples.page)),
                auth: .bearer()
            )
            .problemResponses(.badRequest)
        periods.post(use: create)
            .openAPI(
                summary: "Create fiscal period",
                description: "Requires fiscal_period:create at the company. After the first period, the start date must follow the latest period's end date by one day.",
                headers: .type(OrganizationHeaders.self),
                body: .type(FiscalPeriodDraft.self),
                response: .type(FiscalPeriodDTO.self),
                auth: .bearer()
            )
            .problemResponses(.badRequest, .payloadTooLarge, .unsupportedMediaType, .conflict)
            .response(statusCode: 202, body: .type(GetApprovalRequestDTO.self), description: "Waiting for approval")
        let period = periods.grouped(":periodID")
        period.post("close") { req async throws in
            try await transition(req, permission: .fiscalPeriodClose)
        }.ledgerTransitionDocumentation(
            "Close fiscal period", description: "Requires fiscal_period:close at the company and a matching approval policy."
        )
        period.post("reopen") { req async throws in
            try await transition(req, permission: .fiscalPeriodReopen)
        }.ledgerTransitionDocumentation(
            "Reopen fiscal period", description: "Requires fiscal_period:reopen at the company and a matching approval policy."
        )
    }

    @Sendable
    func index(req: Request) async throws -> Page<FiscalPeriodDTO> {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.fiscalPeriodRead, at: companyID)
        let (filters, page) = try req.listParameters(FiscalPeriodListFilters.self)
        let query = FiscalPeriod.query(on: req.db, organizationID: req.organizationID, companyID: companyID)
        if let status = filters.status { query.filter(\.$status == status) }
        return try await query.newestFirst(\.$updatedAt).paginate(page).map(FiscalPeriodDTO.init)
    }

    @Sendable
    func create(req: Request) async throws -> ApprovalOutcome<FiscalPeriodDTO> {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.fiscalPeriodCreate, at: companyID)
        let draft = try req.content.decode(FiscalPeriodDraft.self)
        return try await req.approvals.submit(.fiscalPeriodCreate(.init(companyId: companyID, period: draft)))
    }

    private func transition(_ req: Request, permission: Permission) async throws -> ApprovalOutcome<GetApprovalRequestDTO> {
        let companyID = try req.ledgerID("companyID")
        try await req.require(permission, at: companyID)
        let periodID = try req.ledgerID("periodID")
        let organizationID = req.organizationID
        let change: ProposedChange = permission == .fiscalPeriodClose
            ? .fiscalPeriodClose(id: periodID, companyID: companyID)
            : .fiscalPeriodReopen(id: periodID, companyID: companyID)
        let requesterID = try req.userID()
        let approval = try await req.db.auditedTransaction(req.auditContext()) { db in
            _ = try await FiscalPeriodChanges.require(periodID, companyID: companyID, organizationID: organizationID, on: db)
            let company = try await Company.requireLedgerCompany(companyID, organizationID: organizationID, on: db)
            return try await submitTransition(
                Transition(organizationID: organizationID, permission: permission, companyID: companyID, amount: 0, currency: company.baseCurrency),
                change: change, requesterID: requesterID, on: db
            )
        }
        return approval.transitionOutcome
    }
}

extension GetApprovalRequestDTO {
    var transitionOutcome: ApprovalOutcome<Self> {
        status == ApprovalRequestStatus.pending.rawValue ? .held(self) : .applied(self)
    }
}

extension Route {
    @discardableResult
    func ledgerTransitionDocumentation(
        _ summary: String, description: String, body: OpenAPIBody? = nil
    ) -> Route {
        let route = openAPI(
            summary: summary, description: description, headers: .type(OrganizationHeaders.self),
            body: body, response: .type(GetApprovalRequestDTO.self), auth: .bearer()
        )
        route.problemResponses(.badRequest, .notFound, .conflict)
        if body != nil { route.problemResponses(.payloadTooLarge, .unsupportedMediaType) }
        return route.response(statusCode: 202, body: .type(GetApprovalRequestDTO.self), description: "Waiting for approval")
    }
}
