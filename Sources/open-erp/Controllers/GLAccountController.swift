import Fluent
import Vapor
import VaporToOpenAPI

struct GLAccountDTO: Content {
    var id: UUID
    var organizationId: UUID
    var code: String
    var name: String
    var type: AccountType
    var parentId: UUID?
    var isControl: Bool
    var active: Bool
    var createdAt: Date?
    var updatedAt: Date?

    init(_ account: GLAccount) throws {
        id = try account.requireID()
        organizationId = account.$organization.id
        code = account.code
        name = account.name
        type = account.type
        parentId = account.$parentAccount.id
        isControl = account.isControl
        active = account.active
        createdAt = account.createdAt
        updatedAt = account.updatedAt
    }
}

struct PatchGLAccountDTO: Content {
    var code: String?
    var name: String?
    var active: Bool?
}

private struct GLAccountListFilters: ListFilters {
    static let keys: Set<String> = ["code", "name", "type", "active"]
    var code: String?
    var name: String?
    var type: AccountType?
    var active: Bool?

    static func validations(_ validations: inout Validations) {
        validations.add("code", as: String.self, is: !.empty, required: false)
        validations.add("name", as: String.self, is: !.empty, required: false)
        validations.add("type", as: String.self, is: .in(AccountType.allCases.map(\.rawValue)), required: false)
        validations.add("active", as: Bool.self, required: false)
    }
}

struct GLAccountController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let accounts = routes.grouped(AuthMiddleware(), OrganizationMiddleware()).grouped("gl-accounts")
        accounts.get(use: index)
            .openAPI(
                summary: "List GL accounts",
                description: "Requires gl_account:read. Ordered by updatedAt descending and id ascending.",
                query: [.type(ListPage.self), .type(GLAccountListFilters.self)],
                headers: .type(OrganizationHeaders.self),
                response: .type(Page<GLAccountDTO>.self),
                auth: .bearer()
            )
            .problemResponses(.badRequest)
        accounts.post(use: create)
            .openAPI(
                summary: "Create GL account",
                description: "Requires gl_account:create. A new account starts active.",
                headers: .type(OrganizationHeaders.self),
                body: .type(GLAccountDraft.self),
                response: .type(GLAccountDTO.self),
                auth: .bearer()
            )
            .problemResponses(.badRequest, .payloadTooLarge, .unsupportedMediaType, .conflict)
            .response(statusCode: 202, body: .type(GetApprovalRequestDTO.self), description: "Waiting for approval")
        accounts.group(":accountID") { account in
            account.get(use: show)
                .openAPI(
                    summary: "Get GL account",
                    description: "Requires gl_account:read.",
                    headers: .type(OrganizationHeaders.self),
                    response: .type(GLAccountDTO.self),
                    auth: .bearer()
                )
                .problemResponses(.badRequest, .notFound)
            account.patch(use: patch)
                .openAPI(
                    summary: "Update GL account",
                    description: "Requires gl_account:update. Supports changing code, name, and active status.",
                    headers: .type(OrganizationHeaders.self),
                    body: .type(PatchGLAccountDTO.self),
                    response: .type(GLAccountDTO.self),
                    auth: .bearer()
                )
                .problemResponses(.badRequest, .payloadTooLarge, .unsupportedMediaType, .notFound, .conflict)
                .response(statusCode: 202, body: .type(GetApprovalRequestDTO.self), description: "Waiting for approval")
        }
    }

    @Sendable
    func index(req: Request) async throws -> Page<GLAccountDTO> {
        try req.require(.glAccountRead)
        let (filters, page) = try req.listParameters(GLAccountListFilters.self)
        let query = GLAccount.query(on: req.db, organizationID: req.organizationID)
            .filter(\.$code, contains: filters.code)
            .filter(\.$name, contains: filters.name)
        if let type = filters.type { query.filter(\.$type == type) }
        if let active = filters.active { query.filter(\.$active == active) }
        return try await query.newestFirst(\.$updatedAt).paginate(page).map(GLAccountDTO.init)
    }

    @Sendable
    func create(req: Request) async throws -> ApprovalOutcome<GLAccountDTO> {
        try req.require(.glAccountCreate)
        return try await req.approvals.submit(.glAccountCreate(req.content.decode(GLAccountDraft.self)))
    }

    @Sendable
    func show(req: Request) async throws -> GLAccountDTO {
        try req.require(.glAccountRead)
        return try await GLAccountDTO(account(req))
    }

    @Sendable
    func patch(req: Request) async throws -> ApprovalOutcome<GLAccountDTO> {
        try req.require(.glAccountUpdate)
        let dto = try req.content.decode(PatchGLAccountDTO.self)
        let account = try await self.account(req)
        let before = GLAccountSnapshot(account)
        var after = before
        if let code = dto.code { after.code = code }
        if let name = dto.name { after.name = name }
        if let active = dto.active { after.active = active }
        return try await req.approvals.submit(.glAccountUpdate(id: try account.requireID(), before: before, after: after))
    }

    private func account(_ req: Request) async throws -> GLAccount {
        let id = try req.ledgerID("accountID")
        return try await GLAccountChanges.require(id, organizationID: req.organizationID, on: req.db)
    }
}

extension Request {
    func ledgerID(_ parameter: String) throws -> UUID {
        guard let id = parameters.get(parameter, as: UUID.self) else {
            throw Abort(.badRequest, reason: "Invalid \(parameter)")
        }
        return id
    }
}
