import Fluent
import Vapor

extension Permission {
    static let requiringApproval = Set(allCases.filter { $0.approvalMode == .required })
}

extension ProposedChange {
    /// Whether the change decides who holds company-level permissions or who approves transitions.
    /// Run after `check`, whose organization lock keeps the answer true until the transaction ends.
    func isControlled(
        organizationID: UUID,
        transitions: Set<Permission> = Permission.requiringApproval,
        on db: any Database
    ) async throws -> Bool {
        switch self {
        case .vendorBankCreate, .vendorBankUpdate, .procurementDutyRuleUpdate:
            return true
        case .groupMemberCreate(let draft), .groupMemberDelete(let draft):
            return try await isControlledGroup(in: [draft.groupId], transitions: transitions, on: db)
        case .groupCompanyCreate(let draft), .groupCompanyDelete(let draft):
            return try await isControlledGroup(in: [draft.groupId], transitions: transitions, on: db)
        case .groupRoleCreate(let draft):
            if try await isCompanyLevel(roleID: draft.roleId, on: db) { return true }
            return try await isControlledGroup(in: [draft.groupId], transitions: transitions, on: db)
        case .groupRoleDelete(let draft):
            return try await isControlledGroup(in: [draft.groupId], transitions: transitions, on: db)
        case .organizationInvitationCreate(let draft):
            guard let groupID = draft.groupId else { return false }
            return try await isControlledGroup(in: [groupID], transitions: transitions, on: db)
        case .roleUpdate(let id, _, _):
            return try await isCompanyLevel(roleID: id, on: db)
        case .serviceAccountUpdate(let id, _, _):
            guard !changedFields().isDisjoint(with: ["subject", "ownerId", "enabled"]) else { return false }
            let groupIDs = try await activeGroupIDs(userID: id, organizationID: organizationID, on: db)
            return try await isControlledGroup(in: groupIDs, transitions: transitions, on: db)
        case .approvalPolicyCreate(let definition), .approvalPolicyUpdate(_, _, let definition),
             .approvalPolicyDelete(_, let definition):
            return transitions.contains { $0.rawValue == definition.permission }
        default:
            return false
        }
    }
}

/// A group is controlled when it holds a company-level role or an active policy on a transition names it.
func isControlledGroup(
    in groupIDs: Set<UUID>,
    transitions: Set<Permission> = Permission.requiringApproval,
    on db: any Database
) async throws -> Bool {
    let holdsCompanyRole = try await GroupRole.query(on: db)
        .join(Role.self, on: \GroupRole.$role.$id == \Role.$id)
        .filter(\.$group.$id ~~ groupIDs)
        .filter(Role.self, \.$level == RoleLevel.company.rawValue)
        .filter(Role.self, \.$deletedAt == nil)
        .first() != nil
    if holdsCompanyRole { return true }
    return try await ApprovalPolicySlot.query(on: db)
        .join(ApprovalPolicy.self, on: \ApprovalPolicySlot.$policy.$id == \ApprovalPolicy.$id)
        .filter(\.$group.$id ~~ groupIDs)
        .filter(ApprovalPolicy.self, \.$permission ~~ transitions.map(\.rawValue))
        .filter(ApprovalPolicy.self, \.$deletedAt == nil)
        .first() != nil
}

private func isCompanyLevel(roleID: UUID, on db: any Database) async throws -> Bool {
    try await Role.query(on: db)
        .filter(\.$id == roleID)
        .filter(\.$level == RoleLevel.company.rawValue)
        .first() != nil
}

extension ApprovalRequest {
    /// The second-person track is the one that no policy version requires.
    func hasSecondPersonTrack(on db: any Database) async throws -> Bool {
        try await ApprovalRequestTrack.query(on: db)
            .filter(\.$request.$id == requireID())
            .filter(\.$policyVersion.$id == nil)
            .first() != nil
    }

    /// The groups that make a user eligible as the second person, or none when they are not.
    func secondPersonGroups(for userID: UUID, on db: any Database) async throws -> Set<UUID> {
        guard let user = try await User.find(userID, on: db), user.kind == .person,
              try await !isRequester(userID, on: db)
        else {
            return []
        }
        let query: QueryBuilder<RolePermission>
        if let companyID = try await grantCompanyID(on: db) {
            query = companyGrants(organizationID: $organization.id, on: db).filter(Company.self, \.$id == companyID)
        } else {
            query = grants(level: .organization, organizationID: $organization.id, on: db)
        }
        let held = try await query
            .held(by: userID, organizationID: $organization.id)
            .filter(\.$permission == permission)
            .all()
        return Set(try held.map { try $0.joined(AccessGroup.self).requireID() })
    }

    /// The company where a second person must hold a company-level permission.
    private func grantCompanyID(on db: any Database) async throws -> UUID? {
        guard Permission(rawValue: permission)?.level == .company else { return nil }
        return try await change.companyContext(on: db).first
    }

    func hasEligibleSecondPerson(on db: any Database) async throws -> Bool {
        guard let permission = Permission(rawValue: permission) else { return false }
        let access = try await AccessSnapshot.load(organizationID: $organization.id, on: db)
        let holders = try await grantCompanyID(on: db).map { access.holders(of: permission, at: $0) } ?? access.holders(of: permission)
        for userID in holders
        where try await !secondPersonGroups(for: userID, on: db).isEmpty {
            return true
        }
        return false
    }
}
