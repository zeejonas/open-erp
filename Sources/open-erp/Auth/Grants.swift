import Fluent
import Vapor

/// Role permissions of one level that an active group grants in the organization.
/// Fluent soft-deletes only the base model, so every joined table filters `deleted_at` itself.
func grants(level: RoleLevel, organizationID: UUID, on db: any Database) -> QueryBuilder<RolePermission> {
    RolePermission.query(on: db)
        .join(Role.self, on: \RolePermission.$role.$id == \Role.$id)
        .join(GroupRole.self, on: \Role.$id == \GroupRole.$role.$id)
        .join(AccessGroup.self, on: \GroupRole.$group.$id == \AccessGroup.$id)
        .filter(Role.self, \.$organization.$id == organizationID)
        .filter(Role.self, \.$level == level.rawValue)
        .filter(Role.self, \.$deletedAt == nil)
        .filter(GroupRole.self, \.$deletedAt == nil)
        .filter(AccessGroup.self, \.$organization.$id == organizationID)
        .filter(AccessGroup.self, \.$deletedAt == nil)
}

/// Company-level grants, one row per active company where the granting group is eligible.
func companyGrants(organizationID: UUID, on db: any Database) -> QueryBuilder<RolePermission> {
    grants(level: .company, organizationID: organizationID, on: db)
        .join(GroupCompany.self, on: \AccessGroup.$id == \GroupCompany.$group.$id)
        .join(Company.self, on: \GroupCompany.$company.$id == \Company.$id)
        .filter(GroupCompany.self, \.$deletedAt == nil)
        .filter(Company.self, \.$organization.$id == organizationID)
        .filter(Company.self, \.$deletedAt == nil)
}

extension QueryBuilder where Model == RolePermission {
    /// Keeps the grants that reach the user through an active group membership.
    func held(by userID: UUID, organizationID: UUID) -> Self {
        join(GroupMember.self, on: \AccessGroup.$id == \GroupMember.$group.$id)
            .join(OrganizationUser.self, on: \GroupMember.$organizationUser.$id == \OrganizationUser.$id)
            .filter(GroupMember.self, \.$deletedAt == nil)
            .filter(OrganizationUser.self, \.$user.$id == userID)
            .filter(OrganizationUser.self, \.$organization.$id == organizationID)
            .filter(OrganizationUser.self, \.$deletedAt == nil)
    }
}

func loadPermissions(userID: UUID, organizationID: UUID, on db: any Database) async throws -> Set<Permission> {
    let grants = try await grants(level: .organization, organizationID: organizationID, on: db)
        .held(by: userID, organizationID: organizationID)
        .all()
    return Set(grants.compactMap(\.granted).filter { $0.level == .organization })
}

func loadCompanyPermissions(userID: UUID, organizationID: UUID, on db: any Database) async throws -> [UUID: Set<Permission>] {
    let grants = try await companyGrants(organizationID: organizationID, on: db)
        .held(by: userID, organizationID: organizationID)
        .all()
    var permissions: [UUID: Set<Permission>] = [:]
    for grant in grants {
        if let permission = grant.granted, permission.level == .company {
            permissions[try grant.joined(GroupCompany.self).$company.id, default: []].insert(permission)
        }
    }
    return permissions
}
