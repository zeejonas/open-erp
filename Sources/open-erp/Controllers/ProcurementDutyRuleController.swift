import Fluent
import Vapor
import VaporToOpenAPI

struct ProcurementDutyRuleController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let rules = routes.grouped(AuthMiddleware(), OrganizationMiddleware())
            .grouped("companies", ":companyID", "procurement-duty-rules")
        let headers = OpenAPIParameters.type(OrganizationHeaders.self)
        rules.get(use: show).openAPI(
            summary: "Get procurement duty rules",
            description: "Requires procurement_duty_rule:read at the company. Version 0 with no rules is the initial state.",
            headers: headers, response: .type(DutyRuleSet.self), auth: .bearer()
        ).problemResponses(.badRequest, .notFound)
        rules.put(use: replace).openAPI(
            summary: "Propose replacement procurement duty rules",
            description: "Requires procurement_duty_rule:update at the company and approval from another person who holds it there. Each rule is a set of at least two duties that no one person may perform on one purchase order revision. An empty list removes every rule.",
            headers: headers, body: .type(DutyRulesDTO.self), response: .type(GetApprovalRequestDTO.self), statusCode: 202, auth: .bearer()
        ).problemResponses(.badRequest, .notFound, .conflict, .payloadTooLarge, .unsupportedMediaType)
    }

    @Sendable func show(req: Request) async throws -> DutyRuleSet {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.procurementDutyRuleRead, at: companyID)
        return try await ProcurementDuties.currentRules(companyID: companyID, organizationID: req.organizationID, on: req.db)
    }

    @Sendable func replace(req: Request) async throws -> ApprovalOutcome<DutyRuleSet> {
        let companyID = try req.ledgerID("companyID")
        try await req.require(.procurementDutyRuleUpdate, at: companyID)
        try req.requirePerson()
        let body = try req.content.decode(DutyRulesDTO.self)
        let current = try await ProcurementDuties.currentRules(companyID: companyID, organizationID: req.organizationID, on: req.db)
        try throwIfStale(current.version != body.expectedVersion)
        let rules = body.rules.map { $0.sorted() }
        return try await req.approvals.submit(.procurementDutyRuleUpdate(
            companyID: companyID, before: current, after: DutyRuleSet(version: current.version + 1, rules: rules)
        ))
    }
}
