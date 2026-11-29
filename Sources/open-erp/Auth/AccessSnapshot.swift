import Fluent
import Vapor

struct AccessSnapshot {
    var groupsByMember: [UUID: Set<UUID>]
    var rolesByGroup: [UUID: Set<UUID>]
    var permissionsByRole: [UUID: Set<Permission>]
    var companiesByGroup: [UUID: Set<UUID>] = [:]
    /// Owner of each service account. Service accounts hold permissions like members but never count as administrators.
    var ownersByServiceAccount: [UUID: UUID] = [:]

    /// Users that are not people.
    var servicePrincipals: Set<UUID> = []

    static func load(organizationID: UUID, on db: any Database) async throws -> Self {
        let members = try await OrganizationUser.query(on: db, organizationID: organizationID).all()
        let groups = try await AccessGroup.query(on: db, organizationID: organizationID).all()
        let roles = try await Role.query(on: db, organizationID: organizationID).all()
        let groupIDs = try groups.map { try $0.requireID() }
        let levels = try Dictionary(uniqueKeysWithValues: roles.map { (try $0.requireID(), $0.level) })
        let roleIDs = Array(levels.keys)
        let usersByMembership = try Dictionary(uniqueKeysWithValues: members.map {
            (try $0.requireID(), $0.$user.id)
        })

        var snapshot = Self(
            groupsByMember: Dictionary(uniqueKeysWithValues: usersByMembership.values.map { ($0, []) }),
            rolesByGroup: [:],
            permissionsByRole: [:]
        )
        let memberships = try await GroupMember.query(on: db)
            .filter(\.$group.$id ~~ groupIDs)
            .filter(\.$organizationUser.$id ~~ Array(usersByMembership.keys)).all()
        for link in memberships {
            if let userID = usersByMembership[link.$organizationUser.id] {
                snapshot.groupsByMember[userID, default: []].insert(link.$group.id)
            }
        }
        let attachments = try await GroupRole.query(on: db)
            .filter(\.$group.$id ~~ groupIDs).filter(\.$role.$id ~~ roleIDs).all()
        for link in attachments {
            snapshot.rolesByGroup[link.$group.id, default: []].insert(link.$role.id)
        }
        for account in try await ServiceAccount.query(on: db, organizationID: organizationID).all() {
            snapshot.ownersByServiceAccount[try account.requireID()] = account.$owner.id
        }
        let services = try await User.query(on: db)
            .filter(\.$id ~~ Array(usersByMembership.values)).filter(\.$kind == .service).all()
        snapshot.servicePrincipals = try Set(services.map { try $0.requireID() })
        let grants = try await RolePermission.query(on: db).filter(\.$role.$id ~~ roleIDs).all()
        for grant in grants {
            if let permission = grant.granted, permission.level.rawValue == levels[grant.$role.id] {
                snapshot.permissionsByRole[grant.$role.id, default: []].insert(permission)
            }
        }
        let eligibility = try await GroupCompany.query(on: db)
            .join(Company.self, on: \GroupCompany.$company.$id == \Company.$id)
            .filter(\.$group.$id ~~ groupIDs)
            .filter(Company.self, \.$organization.$id == organizationID)
            .filter(Company.self, \.$deletedAt == nil).all()
        for link in eligibility {
            snapshot.companiesByGroup[link.$group.id, default: []].insert(link.$company.id)
        }
        return snapshot
    }

    /// Organization-level permissions.
    func permissions(for memberID: UUID) -> Set<Permission> {
        permissions(of: groupsByMember[memberID] ?? [], level: .organization)
    }

    /// Company-level permissions, granted only by groups eligible at the company.
    func permissions(for memberID: UUID, at companyID: UUID) -> Set<Permission> {
        let groups = groupsByMember[memberID] ?? []
        return permissions(of: groups.filter { companiesByGroup[$0]?.contains(companyID) == true }, level: .company)
    }

    private func permissions(of groups: Set<UUID>, level: RoleLevel) -> Set<Permission> {
        let roles = groups.flatMap { rolesByGroup[$0] ?? [] }
        return Set(roles.flatMap { permissionsByRole[$0] ?? [] }.filter { $0.level == level })
    }

    /// The member themself, or the owner when the member is a service account.
    func person(for memberID: UUID) -> UUID {
        ownersByServiceAccount[memberID] ?? memberID
    }

    func holders(of permission: Permission) -> Set<UUID> {
        Set(groupsByMember.keys.filter { permissions(for: $0).contains(permission) })
    }

    func holders(of permission: Permission, at companyID: UUID) -> Set<UUID> {
        Set(groupsByMember.keys.filter { permissions(for: $0, at: companyID).contains(permission) })
    }

    /// Only people request and approve a purchase order issue.
    func eligibleMembers(for permission: Permission) -> [UUID: Set<UUID>] {
        guard permission == .purchaseOrderIssue else { return groupsByMember }
        return groupsByMember.filter { !servicePrincipals.contains($0.key) }
    }

    var administrators: Set<UUID> {
        Set(groupsByMember.keys.filter {
            ownersByServiceAccount[$0] == nil && permissions(for: $0).isSuperset(of: Permission.organizationLevel)
        })
    }

    mutating func removeMember(_ memberID: UUID) {
        groupsByMember.removeValue(forKey: memberID)
    }

    mutating func removeGroupMember(_ memberID: UUID, from groupID: UUID) {
        groupsByMember[memberID]?.remove(groupID)
    }

    mutating func removeGroupRole(_ roleID: UUID, from groupID: UUID) {
        rolesByGroup[groupID]?.remove(roleID)
    }

    mutating func replaceRolePermissions(_ roleID: UUID, with permissions: Set<Permission>) {
        permissionsByRole[roleID] = permissions
    }
}
