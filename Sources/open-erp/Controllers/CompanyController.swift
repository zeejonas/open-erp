import Fluent
import FluentSQL
import Vapor
import VaporToOpenAPI

struct CompanyController: RouteCollection {
    static let sort = ListSortOrder<Company>(
        fields: [
            "code": { $0.sort(\.$code, $1) },
            "name": { $0.sort(\.$name, $1) },
            "updatedAt": { $0.sort(\.$updatedAt, $1) },
        ],
        default: "-updatedAt"
    )

    func boot(routes: any RoutesBuilder) throws {
        let companies = routes.grouped(AuthMiddleware(), OrganizationMiddleware()).grouped("companies")

        companies.get(use: self.index)
            .openAPI(
                summary: "List companies",
                description: "Requires company:read. \(Self.sort.documentation) Ties use id ascending. page defaults to 1; per defaults to 25 (maximum 100). Invalid sorts and unknown or repeated query parameters return 400.",
                query: [.type(ListPage.self), .type(CompanyListFilters.self), Self.sort.openAPIParameter],
                headers: .type(OrganizationHeaders.self),
                response: .type(Page<GetCompanyDTO>.self),
                auth: .bearer()
            )
            .problemResponses(.badRequest)
        companies.post(use: self.create)
            .openAPI(
                summary: "Create company",
                description: "Requires company:create. Returns 202 with an approval request when approval is required; otherwise applies the change immediately.",
                headers: .type(OrganizationHeaders.self),
                body: .type(CreateCompanyDTO.self),
                response: .type(GetCompanyDTO.self),
                auth: .bearer()
            )
            .problemResponses(.badRequest, .payloadTooLarge, .unsupportedMediaType, .conflict)
            .response(statusCode: 202, body: .type(GetApprovalRequestDTO.self), description: "Waiting for approval")
        companies.group(":companyID") { company in
            company.get(use: self.show)
                .openAPI(
                    summary: "Get company",
                    description: "Requires company:read.",
                    headers: .type(OrganizationHeaders.self),
                    response: .type(GetCompanyDTO.self),
                    auth: .bearer()
                )
                .problemResponses(.badRequest, .notFound)
            company.get("access", use: self.access)
                .openAPI(
                    summary: "List company access",
                    description: "Requires company_access:read at the company. Lists active members holding company-level permissions there. Newest membership createdAt first, then membership id ascending. page defaults to 1; per defaults to 25 (maximum 100). Unknown or repeated query parameters return 400.",
                    query: [.type(ListPage.self), .type(CompanyAccessListFilters.self)],
                    headers: .type(OrganizationHeaders.self),
                    response: .type(Page<CompanyAccessDTO>.self),
                    auth: .bearer()
                )
                .problemResponses(.badRequest)
            company.patch(use: self.patch)
                .openAPI(
                    summary: "Update company",
                    description: "Requires company:update. Returns 202 with an approval request when approval is required; otherwise applies the change immediately.",
                    headers: .type(OrganizationHeaders.self),
                    body: .type(PatchCompanyDTO.self),
                    response: .type(GetCompanyDTO.self),
                    auth: .bearer()
                )
                .problemResponses(.badRequest, .payloadTooLarge, .unsupportedMediaType, .notFound, .conflict)
                .response(statusCode: 202, body: .type(GetApprovalRequestDTO.self), description: "Waiting for approval")
            company.delete(use: self.delete)
                .openAPI(
                    summary: "Delete company",
                    description: "Requires company:delete. Returns 202 with an approval request when approval is required; otherwise applies the change immediately.",
                    headers: .type(OrganizationHeaders.self),
                    responseDescription: "Deleted",
                    statusCode: 204,
                    auth: .bearer()
                )
                .problemResponses(.badRequest, .notFound, .conflict)
                .response(statusCode: 202, body: .type(GetApprovalRequestDTO.self), description: "Waiting for approval")
        }
    }

    @Sendable
    func index(req: Request) async throws -> Page<GetCompanyDTO> {
        try req.require(.companyRead)
        let (filters, page, order) = try req.listParameters(CompanyListFilters.self, sort: Self.sort)
        return try await Company.query(on: req.db, organizationID: req.organizationID)
            .filter(\.$code, contains: filters.code)
            .filter(\.$name, contains: filters.name)
            .sorted(by: order)
            .paginate(page)
            .map { $0.toGetDTO() }
    }

    @Sendable
    func create(req: Request) async throws -> ApprovalOutcome<GetCompanyDTO> {
        try req.require(.companyCreate)
        try CreateCompanyDTO.validate(content: req)
        let dto = try req.content.decode(CreateCompanyDTO.self)
        return try await req.approvals.submit(.companyCreate(.init(code: dto.code, name: dto.name, baseCurrency: dto.baseCurrency)))
    }

    @Sendable
    func show(req: Request) async throws -> GetCompanyDTO {
        try req.require(.companyRead)
        let company = try await self.findCompany(req: req)
        return company.toGetDTO()
    }

    @Sendable
    func access(req: Request) async throws -> Page<CompanyAccessDTO> {
        let companyID = try companyID(req: req)
        try await req.require(.companyAccessRead, at: companyID)
        let (filters, page) = try req.listParameters(CompanyAccessListFilters.self)

        var permissionsByGroup: [UUID: Set<Permission>] = [:]
        for grant in try await companyGrants(organizationID: req.organizationID, on: req.db)
            .filter(Company.self, \.$id == companyID)
            .all()
        {
            if let permission = grant.granted, permission.level == .company {
                permissionsByGroup[try grant.joined(AccessGroup.self).requireID(), default: []].insert(permission)
            }
        }
        let grantingIDs = Array(permissionsByGroup.keys)
        let listedIDs = grantingIDs.filter { groupID in
            filters.permission.map { raw in permissionsByGroup[groupID, default: []].contains { $0.rawValue == raw } } ?? true
        }

        let members = try await OrganizationUser.query(on: req.db, organizationID: req.organizationID)
            .join(User.self, on: \OrganizationUser.$user.$id == \User.$id)
            .filter(.sql(embed: """
                EXISTS (
                    SELECT 1 FROM group_members
                    WHERE group_members.organization_user_id = organization_users.id
                    AND group_members.group_id = ANY(\(bind: listedIDs))
                    AND group_members.deleted_at IS NULL
                )
                """))
            .newestFirst(\.$createdAt)
            .paginate(page)
        let links = try await GroupMember.query(on: req.db)
            .filter(\.$organizationUser.$id ~~ members.items.map { try $0.requireID() })
            .filter(\.$group.$id ~~ grantingIDs)
            .all()
        let groupIDs = Dictionary(grouping: links, by: \.$organizationUser.id).mapValues { $0.map(\.$group.id) }
        return try members.map { member in
            let groups = groupIDs[try member.requireID()] ?? []
            return CompanyAccessDTO(
                userId: member.$user.id,
                userKind: try member.joined(User.self).kind,
                permissions: Set(groups.flatMap { permissionsByGroup[$0] ?? [] }).map(\.rawValue).sorted(),
                groupIds: groups.sorted { $0.uuidString < $1.uuidString }
            )
        }
    }

    @Sendable
    func patch(req: Request) async throws -> ApprovalOutcome<GetCompanyDTO> {
        try req.require(.companyUpdate)
        try PatchCompanyDTO.validate(content: req)
        let dto = try req.content.decode(PatchCompanyDTO.self)
        let company = try await self.findCompany(req: req)
        let before = CodeNameSnapshot(code: company.code, name: company.name)
        var after = before
        if let code = dto.code { after.code = code }
        if let name = dto.name { after.name = name }
        return try await req.approvals.submit(.companyUpdate(id: try company.requireID(), before: before, after: after))
    }

    @Sendable
    func delete(req: Request) async throws -> ApprovalOutcome<HTTPStatus> {
        try req.require(.companyDelete)
        let company = try await self.findCompany(req: req)
        return try await req.approvals.submit(.companyDelete(
            id: try company.requireID(),
            before: CodeNameSnapshot(code: company.code, name: company.name)
        ))
    }

    private func companyID(req: Request) throws -> UUID {
        guard let companyID = req.parameters.get("companyID", as: UUID.self) else {
            throw Abort(.badRequest, reason: "Invalid company ID")
        }
        return companyID
    }

    private func findCompany(req: Request) async throws -> Company {
        let companyID = try companyID(req: req)
        guard let company = try await Company.query(on: req.db, organizationID: req.organizationID)
            .filter(\.$id == companyID)
            .first()
        else {
            throw Abort(.notFound)
        }
        return company
    }
}
