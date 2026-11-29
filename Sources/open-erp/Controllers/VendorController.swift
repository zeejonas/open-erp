import Fluent
import Vapor
import VaporToOpenAPI

private struct VendorFilters: ListFilters {
    static let keys: Set<String> = ["code", "active"]
    var code: String?
    var active: Bool?
    static func validations(_ v: inout Validations) {
        v.add("code", as: String.self, is: !.empty, required: false)
        v.add("active", as: Bool.self, required: false)
    }
}

private struct BankFilters: ListFilters {
    static let keys: Set<String> = ["active"]
    var active: Bool?
    static func validations(_ v: inout Validations) { v.add("active", as: Bool.self, required: false) }
}

struct VendorController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let vendors = routes.grouped(AuthMiddleware(), OrganizationMiddleware()).grouped("vendors")
        let vendor = vendors.grouped(":vendorID")
        let banks = vendor.grouped("bank-accounts")
        let headers = OpenAPIParameters.type(OrganizationHeaders.self)
        vendors.get(use: list).openAPI(summary: "List vendors", description: "Requires vendor:read. Exact code and active filters. Ordered by updatedAt descending and id ascending.",
            query: [.type(ListPage.self), .type(VendorFilters.self)], headers: headers, response: .type(Page<VendorDTO>.self), auth: .bearer())
            .problemResponses(.badRequest)
        vendor.get(use: detail).openAPI(summary: "Get vendor", description: "Requires vendor:read.",
            headers: headers, response: .type(VendorDTO.self), auth: .bearer()).problemResponses(.badRequest, .notFound)
        vendors.post(use: create).openAPI(summary: "Create vendor", description: "Requires vendor:create.",
            headers: headers, body: .type(VendorCreateDTO.self), response: .type(VendorDTO.self), auth: .bearer()).vendorWriteResponses()
        vendor.patch(use: patch).openAPI(summary: "Update vendor", description: "Requires vendor:update. Send null to remove a tax identifier or DBA name.",
            headers: headers, body: .type(VendorPatchDTO.self), response: .type(VendorDTO.self), auth: .bearer()).vendorWriteResponses()
        banks.get(use: listBanks).openAPI(summary: "List bank accounts", description: "Requires vendor_bank_account:read. Exact active filter. Ordered by updatedAt descending and id ascending.",
            query: [.type(ListPage.self), .type(BankFilters.self)], headers: headers, response: .type(Page<VendorBankDTO>.self), auth: .bearer())
            .problemResponses(.badRequest, .notFound)
        banks.get(":accountID", use: bankDetail).openAPI(summary: "Get bank account", description: "Requires vendor_bank_account:read.",
            headers: headers, response: .type(VendorBankDTO.self), auth: .bearer()).problemResponses(.badRequest, .notFound)
        banks.post(use: createBank).openAPI(summary: "Propose bank account", description: "Requires vendor_bank_account:create and independent approval.",
            headers: headers, body: .type(VendorBankCreateDTO.self), response: .type(GetApprovalRequestDTO.self), statusCode: 202, auth: .bearer())
            .problemResponses(.badRequest, .payloadTooLarge, .unsupportedMediaType, .notFound, .conflict)
        banks.patch(":accountID", use: patchBank).openAPI(summary: "Propose bank account change or retirement",
            description: "Requires vendor_bank_account:update and independent approval. Send active false to retire the account permanently.",
            headers: headers, body: .type(VendorBankPatchDTO.self), response: .type(GetApprovalRequestDTO.self), statusCode: 202, auth: .bearer())
            .problemResponses(.badRequest, .payloadTooLarge, .unsupportedMediaType, .notFound, .conflict)
    }

    @Sendable func list(_ req: Request) async throws -> Page<VendorDTO> {
        try req.require(.vendorRead)
        let (filters, page) = try req.listParameters(VendorFilters.self)
        let query = Vendor.scoped(req.organizationID, on: req.db)
        if let code = filters.code { query.filter(\.$code == code) }
        if let active = filters.active { query.filter(\.$active == active) }
        return try await query.newestFirst(\.$updatedAt).paginate(page).map(VendorDTO.init)
    }

    @Sendable func detail(_ req: Request) async throws -> VendorDTO {
        try req.require(.vendorRead)
        return try await VendorDTO(vendor(req))
    }

    @Sendable func create(_ req: Request) async throws -> ApprovalOutcome<VendorDTO> {
        try req.require(.vendorCreate)
        try req.requirePerson()
        return try await req.approvals.submit(.vendorCreate(req.content.decode(VendorCreateDTO.self).fields))
    }

    @Sendable func patch(_ req: Request) async throws -> ApprovalOutcome<VendorDTO> {
        try req.require(.vendorUpdate)
        try req.requirePerson()
        let patch = try req.content.decode(VendorPatchDTO.self)
        let vendor = try await vendor(req)
        return try await req.approvals.submit(
            .vendorUpdate(id: vendor.requireID(), before: vendor.fields, after: patch.applying(to: vendor.fields))
        )
    }

    @Sendable func listBanks(_ req: Request) async throws -> Page<VendorBankDTO> {
        try req.require(.vendorBankRead)
        let (filters, page) = try req.listParameters(BankFilters.self)
        let query = try await VendorBankVersion.current(vendorID: vendor(req).requireID(), organizationID: req.organizationID, on: req.db)
        if let active = filters.active { query.filter(\.$active == active) }
        return try await query.newestFirst(VendorBankAccount.self, \.$updatedAt).paginate(page).map(VendorBankDTO.init)
    }

    @Sendable func bankDetail(_ req: Request) async throws -> VendorBankDTO {
        try req.require(.vendorBankRead)
        return try await VendorBankDTO(bank(req))
    }

    @Sendable func createBank(_ req: Request) async throws -> ApprovalOutcome<VendorBankDTO> {
        try req.require(.vendorBankCreate)
        try req.requirePerson()
        let fields = try req.content.decode(VendorBankCreateDTO.self).fields
        return try await req.approvals.submit(.vendorBankCreate(vendorID: req.ledgerID("vendorID"), fields))
    }

    @Sendable func patchBank(_ req: Request) async throws -> ApprovalOutcome<VendorBankDTO> {
        try req.require(.vendorBankUpdate)
        try req.requirePerson()
        let patch = try req.content.decode(VendorBankPatchDTO.self)
        let current = try await bank(req)
        try throwIfStale(current.id != patch.expectedVersionId)
        return try await req.approvals.submit(.vendorBankUpdate(
            id: current.accountID, vendorID: current.vendorID, before: current.fields, after: patch.applying(to: current.fields)
        ))
    }

    private func vendor(_ req: Request) async throws -> Vendor {
        try await VendorChanges.require(req.ledgerID("vendorID"), organizationID: req.organizationID, on: req.db)
    }

    private func bank(_ req: Request) async throws -> VendorBankVersion {
        try await VendorChanges.requireBank(
            req.ledgerID("accountID"), vendorID: req.ledgerID("vendorID"), organizationID: req.organizationID, on: req.db
        )
    }
}

private extension Route {
    func vendorWriteResponses() {
        problemResponses(.badRequest, .payloadTooLarge, .unsupportedMediaType, .notFound, .conflict)
            .response(statusCode: 202, body: .type(GetApprovalRequestDTO.self), description: "Waiting for approval")
    }
}
