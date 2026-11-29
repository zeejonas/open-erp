@testable import open_erp
import Fluent
import Testing
import VaporTesting

extension OpenERPTests {
    @Test("Company-level permissions apply only at eligible companies")
    func companyLevelEnforcement() async throws {
        try await withApp { app in
            let orgID = try await createOrganization(on: app.db, code: "ACME", name: "Acme").requireID()
            let otherOrgID = try await createOrganization(on: app.db, code: "OTHER", name: "Other").requireID()
            let east = try await createCompany(app.db, orgID, "EAST")
            let west = try await createCompany(app.db, orgID, "WEST")
            let foreign = try await createCompany(app.db, otherOrgID, "FOREIGN")
            let deleted = try await createCompany(app.db, orgID, "GONE")

            let reviewer = try await createMember(on: app.db, organizationID: orgID, email: "reviewer@example.com", subject: "reviewer", permissions: [])
            try await createAccess(app.db, orgID, companies: [east, deleted], members: [reviewer])
            // Grants at the same user's other organization do not carry over.
            try await OrganizationUser(organizationID: otherOrgID, userID: reviewer.requireID()).create(on: app.db)
            try await createAccess(app.db, otherOrgID, companies: [foreign], members: [reviewer])
            try await Company.find(deleted, on: app.db)?.delete(on: app.db)

            let split = try await createMember(on: app.db, organizationID: orgID, email: "split@example.com", subject: "split", permissions: [])
            try await createAccess(app.db, orgID, companies: [], members: [split])
            try await createAccess(app.db, orgID, permissions: [], companies: [east], members: [split])

            let admin = try await createMember(on: app.db, organizationID: orgID, email: "admin@example.com", subject: "admin", permissions: Permission.organizationLevel)
            // A stored grant on an organization-level role is still not honored.
            try await createAccess(app.db, orgID, level: .organization, companies: [east], members: [admin])

            let reviewerToken = try await signAccessToken(on: app, subject: "reviewer")
            try await authorizedGet(app, "companies/\(east)/access", token: reviewerToken, organizationID: orgID) { res async in
                #expect(res.status == .ok)
            }
            try await authorizedGet(app, "companies/not-a-uuid/access", token: reviewerToken, organizationID: orgID) { res async in
                #expect(res.status == .badRequest)
            }
            var details: Set<String> = []
            for company in [west, foreign, deleted, UUID()] {
                try await authorizedGet(app, "companies/\(company)/access", token: reviewerToken, organizationID: orgID) { res async throws in
                    #expect(res.status == .forbidden)
                    details.insert(try res.content.decode(Problem.self, as: .json).detail)
                }
            }
            #expect(details == ["Missing permission company_access:read"])
            for subject in ["split", "admin"] {
                let token = try await signAccessToken(on: app, subject: subject)
                try await authorizedGet(app, "companies/\(east)/access", token: token, organizationID: orgID) { res async in
                    #expect(res.status == .forbidden, "\(subject)")
                }
                let access = try await callerAccess(app, token: token, organizationID: orgID)
                #expect(access.companies.isEmpty, "\(subject)")
                #expect(!access.permissions.contains(Permission.companyAccessRead.rawValue))
            }

            let snapshot = try await AccessSnapshot.load(organizationID: orgID, on: app.db)
            let expectations: [(User, Set<Permission>)] = [(reviewer, [.companyAccessRead]), (split, []), (admin, [])]
            for (user, expected) in expectations {
                let userID = try user.requireID()
                #expect(snapshot.permissions(for: userID, at: east) == expected)
                #expect(snapshot.permissions(for: userID, at: west).isEmpty)
                #expect(snapshot.permissions(for: userID, at: deleted).isEmpty)
                #expect(!snapshot.permissions(for: userID).contains(.companyAccessRead))
            }
        }
    }

    @Test("Removing any link in the grant path removes company access on the next request", arguments: CompanyAccessLink.allCases)
    func companyAccessRevocation(link: CompanyAccessLink) async throws {
        try await withApp { app in
            let orgID = try await createOrganization(on: app.db, code: "ACME", name: "Acme").requireID()
            let east = try await createCompany(app.db, orgID, "EAST")
            let member = try await createMember(on: app.db, organizationID: orgID, email: "member@example.com", subject: "member", permissions: [])
            try await createAccess(app.db, orgID, companies: [east], members: [member])
            let token = try await signAccessToken(on: app, subject: "member")
            let memberID = try member.requireID()
            let before = try await AccessSnapshot.load(organizationID: orgID, on: app.db)
            #expect(before.permissions(for: memberID, at: east) == [.companyAccessRead])
            #expect(try await callerAccess(app, token: token, organizationID: orgID).companies.map(\.companyId) == [east])

            switch link {
            case .role: try await Role.query(on: app.db).delete()
            case .rolePermission: try await RolePermission.query(on: app.db).delete()
            case .group: try await AccessGroup.query(on: app.db).delete()
            case .groupRole: try await GroupRole.query(on: app.db).delete()
            case .groupCompany: try await GroupCompany.query(on: app.db).delete()
            case .groupMember: try await GroupMember.query(on: app.db).delete()
            case .company: try await Company.query(on: app.db).delete()
            }

            #expect(try await callerAccess(app, token: token, organizationID: orgID).companies.isEmpty)
            try await authorizedGet(app, "companies/\(east)/access", token: token, organizationID: orgID) { res async in
                #expect(res.status == .forbidden)
            }
            let after = try await AccessSnapshot.load(organizationID: orgID, on: app.db)
            #expect(after.permissions(for: memberID, at: east).isEmpty)
        }
    }

    @Test("Company access review lists each holder once with the granting groups")
    func companyAccessReview() async throws {
        try await withApp { app in
            let orgID = try await createOrganization(on: app.db, code: "ACME", name: "Acme").requireID()
            let otherOrgID = try await createOrganization(on: app.db, code: "OTHER", name: "Other").requireID()
            let east = try await createCompany(app.db, orgID, "EAST")
            let west = try await createCompany(app.db, orgID, "WEST")
            let reviewer = try await createMember(on: app.db, organizationID: orgID, email: "reviewer@example.com", subject: "reviewer", permissions: [])
            let reviewerID = try reviewer.requireID()
            let removed = try await createMember(on: app.db, organizationID: orgID, email: "removed@example.com", subject: "removed", permissions: [])
            let account = try await createServiceAccount(on: app.db, organizationID: orgID, subject: "bot", ownerID: reviewerID)
            let accountID = try account.requireID()
            let bot = try #require(try await User.find(accountID, on: app.db))
            try await createMember(on: app.db, organizationID: orgID, email: "plain@example.com", subject: "plain", permissions: Permission.organizationLevel)
            let first = try await createAccess(app.db, orgID, companies: [east], members: [reviewer, removed])
            let second = try await createAccess(app.db, orgID, companies: [east, west], members: [reviewer, bot])
            // These memberships grant nothing at East.
            try await createAccess(app.db, orgID, companies: [west], members: [reviewer])
            try await createAccess(app.db, orgID, permissions: [], companies: [east], members: [reviewer])
            try await OrganizationUser(organizationID: otherOrgID, userID: reviewerID).create(on: app.db)
            let foreign = try await createCompany(app.db, otherOrgID, "FOREIGN")
            try await createAccess(app.db, otherOrgID, companies: [foreign], members: [reviewer])
            try await OrganizationUser.query(on: app.db).filter(\.$user.$id == removed.requireID()).delete()

            let token = try await signAccessToken(on: app, subject: "reviewer")
            let permission = Permission.companyAccessRead.rawValue
            let bothGroups = [first, second].sorted { $0.uuidString < $1.uuidString }
            for query in [nil, "permission=\(permission)"] {
                try await authorizedGet(app, "companies/\(east)/access", query: query, token: token, organizationID: orgID) { res async throws in
                    #expect(res.status == .ok)
                    let page = try res.content.decode(Page<CompanyAccessDTO>.self)
                    #expect(page.metadata.total == 2)
                    #expect(page.items.map(\.userId) == [accountID, reviewerID])
                    #expect(page.items.map(\.userKind) == [.service, .person])
                    #expect(page.items.map(\.permissions) == [[permission], [permission]])
                    #expect(page.items.map(\.groupIds) == [[second], bothGroups])
                }
            }
            for (number, expected) in [(1, [accountID]), (2, [reviewerID]), (3, [])] {
                try await authorizedGet(app, "companies/\(east)/access", query: "per=1&page=\(number)", token: token, organizationID: orgID) { res async throws in
                    #expect(res.status == .ok)
                    #expect(try res.content.decode(Page<CompanyAccessDTO>.self).items.map(\.userId) == expected)
                }
            }
            for value in ["company:read", "nope:read"] {
                try await authorizedGet(app, "companies/\(east)/access", query: "permission=\(value)", token: token, organizationID: orgID) { res async throws in
                    try expectBadRequest(res, naming: "permission")
                }
            }

            let access = try await callerAccess(app, token: token, organizationID: orgID)
            #expect(access.companies.map(\.companyId) == [east, west].sorted { $0.uuidString < $1.uuidString })
            #expect(access.companies.map(\.permissions) == [[permission], [permission]])
        }
    }

    @Test("company_access:read belongs only in company-level roles")
    func companyPermissionRoleLevel() async throws {
        try await withApp { app in
            let orgID = try await createOrganization(on: app.db, code: "ACME", name: "Acme").requireID()
            try await createMember(on: app.db, organizationID: orgID, email: "admin@example.com", subject: "admin", permissions: [.roleCreate])
            let token = try await signAccessToken(on: app, subject: "admin")
            for (level, status) in [("organization", HTTPStatus.badRequest), ("company", .ok)] {
                try await app.testing().test(.POST, "roles", beforeRequest: { req in
                    authorize(&req, token: token, organizationID: orgID)
                    try req.content.encode(CreateRoleDTO(name: "Reviewer", level: level, permissions: ["company_access:read"]))
                }, afterResponse: { res async in
                    #expect(res.status == status, "\(level)")
                })
            }
            #expect(RoleTemplate.all.allSatisfy { !$0.permissions.contains(.companyAccessRead) })
        }
    }
}

enum CompanyAccessLink: CaseIterable {
    case role, rolePermission, group, groupRole, groupCompany, groupMember, company
}

func createCompany(_ db: any Database, _ organizationID: UUID, _ code: String) async throws -> UUID {
    let company = Company(code: code, name: code, baseCurrency: "USD", organizationID: organizationID, createdBy: nil, updatedBy: nil, deletedBy: nil)
    try await company.create(on: db)
    return try company.requireID()
}

/// Creates a group holding one role, eligible at the companies, and returns its ID.
@discardableResult
func createAccess(
    _ db: any Database,
    _ organizationID: UUID,
    level: RoleLevel = .company,
    permissions: [Permission] = [.companyAccessRead],
    companies: [UUID],
    members: [User]
) async throws -> UUID {
    let role = Role(organizationID: organizationID, name: "role-\(UUID())", level: level)
    try await role.create(on: db)
    for permission in permissions {
        try await RolePermission(organizationID: organizationID, roleID: role.requireID(), permission: permission.rawValue).create(on: db)
    }
    let group = AccessGroup(organizationID: organizationID, name: "group-\(UUID())")
    try await group.create(on: db)
    let groupID = try group.requireID()
    try await GroupRole(organizationID: organizationID, groupID: groupID, roleID: role.requireID()).create(on: db)
    for companyID in companies {
        try await GroupCompany(organizationID: organizationID, groupID: groupID, companyID: companyID).create(on: db)
    }
    for user in members {
        let membership = try #require(try await OrganizationUser.query(on: db, organizationID: organizationID)
            .filter(\.$user.$id == user.requireID()).first())
        try await GroupMember(organizationID: organizationID, groupID: groupID, organizationUserID: membership.requireID()).create(on: db)
    }
    return groupID
}

private func callerAccess(_ app: Application, token: String, organizationID: UUID) async throws -> CallerAccessDTO {
    let response = try await app.sendRequest(.GET, "me/access", beforeRequest: { authorize(&$0, token: token, organizationID: organizationID) })
    #expect(response.status == .ok)
    return try response.content.decode(CallerAccessDTO.self)
}
