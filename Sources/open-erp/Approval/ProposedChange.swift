import Fluent
import Vapor

enum ProposedChange: Codable, Equatable, Sendable {
    case organizationUpdate(id: UUID, before: CodeNameSnapshot, after: CodeNameSnapshot)
    case organizationDelete(id: UUID, before: CodeNameSnapshot)
    case companyCreate(CompanyCreateSnapshot)
    case companyUpdate(id: UUID, before: CodeNameSnapshot, after: CodeNameSnapshot)
    case companyDelete(id: UUID, before: CodeNameSnapshot)
    case vendorCreate(VendorFields)
    case vendorUpdate(id: UUID, before: VendorFields, after: VendorFields)
    case vendorBankCreate(vendorID: UUID, VendorBankFields)
    case vendorBankUpdate(id: UUID, vendorID: UUID, before: VendorBankFields, after: VendorBankFields)
    case glAccountCreate(GLAccountDraft)
    case glAccountUpdate(id: UUID, before: GLAccountSnapshot, after: GLAccountSnapshot)
    case fiscalPeriodCreate(FiscalPeriodCreation)
    case fiscalPeriodClose(id: UUID, companyID: UUID)
    case fiscalPeriodReopen(id: UUID, companyID: UUID)
    case glEntryPost(id: UUID, companyID: UUID, revision: Int)
    case glEntryReverse(id: UUID, companyID: UUID, postingDate: CalendarDate)
    case purchaseOrderIssue(PurchaseOrderIssue)
    case procurementDutyRuleUpdate(companyID: UUID, before: DutyRuleSet, after: DutyRuleSet)
    case organizationUserDelete(userID: UUID)
    case organizationInvitationCreate(InvitationDraft)
    case organizationInvitationDelete(id: UUID)
    case roleCreate(RoleDraft)
    case roleUpdate(id: UUID, before: RoleSnapshot, after: RoleSnapshot)
    case roleDelete(id: UUID, before: RoleSnapshot)
    case groupCreate(name: String)
    case groupUpdate(id: UUID, before: GroupSnapshot, after: GroupSnapshot)
    case groupDelete(id: UUID, before: GroupSnapshot)
    case groupMemberCreate(GroupMemberDraft)
    case groupMemberDelete(GroupMemberDraft)
    case groupRoleCreate(GroupRoleDraft)
    case groupRoleDelete(GroupRoleDraft)
    case groupCompanyCreate(GroupCompanyDraft)
    case groupCompanyDelete(GroupCompanyDraft)
    case approvalPolicyCreate(ApprovalPolicyDefinition)
    case approvalPolicyUpdate(id: UUID, before: ApprovalPolicyDefinition, after: ApprovalPolicyDefinition)
    case approvalPolicyDelete(id: UUID, before: ApprovalPolicyDefinition)

    case webhookSubscriptionCreate(WebhookConfiguration)
    case webhookSubscriptionUpdate(id: UUID, expectedRevisionID: UUID, before: WebhookConfiguration, after: WebhookConfiguration, rotateSecret: Bool)
    case webhookSubscriptionDelete(id: UUID, expectedRevisionID: UUID)

    case serviceAccountCreate(ServiceAccountSnapshot)
    case serviceAccountUpdate(id: UUID, before: ServiceAccountSnapshot, after: ServiceAccountSnapshot)
    case serviceAccountDelete(id: UUID, before: ServiceAccountSnapshot)

    var permission: Permission {
        switch self {
        case .webhookSubscriptionCreate: .webhookSubscriptionCreate
        case .webhookSubscriptionUpdate: .webhookSubscriptionUpdate
        case .webhookSubscriptionDelete: .webhookSubscriptionDelete
        case .serviceAccountCreate: .serviceAccountCreate
        case .serviceAccountUpdate: .serviceAccountUpdate
        case .serviceAccountDelete: .serviceAccountDelete
        case .organizationUpdate: .organizationUpdate
        case .organizationDelete: .organizationDelete
        case .companyCreate: .companyCreate
        case .companyUpdate: .companyUpdate
        case .companyDelete: .companyDelete
        case .vendorCreate: .vendorCreate
        case .vendorUpdate: .vendorUpdate
        case .vendorBankCreate: .vendorBankCreate
        case .vendorBankUpdate: .vendorBankUpdate
        case .glAccountCreate: .glAccountCreate
        case .glAccountUpdate: .glAccountUpdate
        case .fiscalPeriodCreate: .fiscalPeriodCreate
        case .fiscalPeriodClose: .fiscalPeriodClose
        case .fiscalPeriodReopen: .fiscalPeriodReopen
        case .glEntryPost: .glEntryPost
        case .glEntryReverse: .glEntryReverse
        case .purchaseOrderIssue: .purchaseOrderIssue
        case .procurementDutyRuleUpdate: .procurementDutyRuleUpdate
        case .organizationUserDelete: .organizationUserDelete
        case .organizationInvitationCreate: .organizationInvitationCreate
        case .organizationInvitationDelete: .organizationInvitationDelete
        case .roleCreate: .roleCreate
        case .roleUpdate: .roleUpdate
        case .roleDelete: .roleDelete
        case .groupCreate: .groupCreate
        case .groupUpdate: .groupUpdate
        case .groupDelete: .groupDelete
        case .groupMemberCreate: .groupMemberCreate
        case .groupMemberDelete: .groupMemberDelete
        case .groupRoleCreate: .groupRoleCreate
        case .groupRoleDelete: .groupRoleDelete
        case .groupCompanyCreate: .groupCompanyCreate
        case .groupCompanyDelete: .groupCompanyDelete
        case .approvalPolicyCreate: .approvalPolicyCreate
        case .approvalPolicyUpdate: .approvalPolicyUpdate
        case .approvalPolicyDelete: .approvalPolicyDelete
        }
    }

    /// Permissions whose policies govern this change. An invitation into a group adds a group member on acceptance.
    var gatingPermissions: Set<Permission> {
        if case .organizationInvitationCreate(let draft) = self, draft.groupId != nil {
            return [.organizationInvitationCreate, .groupMemberCreate]
        }
        return [permission]
    }

    var targetID: UUID? {
        switch self {
        case .webhookSubscriptionUpdate(let id, _, _, _, _), .webhookSubscriptionDelete(let id, _): id
        case .webhookSubscriptionCreate: nil
        case .serviceAccountUpdate(let id, _, _), .serviceAccountDelete(let id, _): id
        case .serviceAccountCreate: nil
        case .organizationUpdate(let id, _, _), .organizationDelete(let id, _): id
        case .companyUpdate(let id, _, _), .companyDelete(let id, _): id
        case .glAccountUpdate(let id, _, _): id
        case .vendorUpdate(let id, _, _), .vendorBankUpdate(let id, _, _, _): id
        case .vendorCreate, .vendorBankCreate, .glAccountCreate, .fiscalPeriodCreate: nil
        case .fiscalPeriodClose(let id, _), .fiscalPeriodReopen(let id, _): id
        case .glEntryPost(let id, _, _), .glEntryReverse(let id, _, _): id
        case .purchaseOrderIssue(let issue): issue.purchaseOrderId
        case .procurementDutyRuleUpdate(let companyID, _, _): companyID
        case .organizationUserDelete(let userID): userID
        case .organizationInvitationDelete(let id): id
        case .roleUpdate(let id, _, _), .roleDelete(let id, _): id
        case .groupUpdate(let id, _, _), .groupDelete(let id, _): id
        case .groupMemberCreate(let draft), .groupMemberDelete(let draft): draft.groupId
        case .groupRoleCreate(let draft), .groupRoleDelete(let draft): draft.groupId
        case .groupCompanyCreate(let draft), .groupCompanyDelete(let draft): draft.groupId
        case .approvalPolicyUpdate(let id, _, _), .approvalPolicyDelete(let id, _): id
        case .companyCreate, .organizationInvitationCreate, .roleCreate, .groupCreate, .approvalPolicyCreate:
            nil
        }
    }

    /// Fields whose value differs. Set-valued fields such as `permissions` compare as sets.
    func changedFields() -> Set<String> {
        switch self {
        case .webhookSubscriptionUpdate(_, _, let before, let after, let rotate):
            return after.changedFields(from: before).union(rotate ? ["rotateSecret"] : [])
        case .serviceAccountUpdate(_, let before, let after):
            return after.changedFields(from: before)
        case .organizationUpdate(_, let before, let after), .companyUpdate(_, let before, let after):
            return differing(["code": before.code != after.code, "name": before.name != after.name])
        case .vendorUpdate(_, let before, let after):
            return after.changes(from: before)
        case .vendorBankUpdate(_, _, let before, let after):
            return after.changes(from: before)
        case .glAccountUpdate(_, let before, let after):
            return differing(["code": before.code != after.code, "name": before.name != after.name, "active": before.active != after.active])
        case .procurementDutyRuleUpdate(_, let before, let after):
            return differing(["rules": Set(before.rules.map(Set.init)) != Set(after.rules.map(Set.init))])
        case .roleUpdate(_, let before, let after):
            return differing([
                "name": before.name != after.name,
                "permissions": Set(before.permissions) != Set(after.permissions),
            ])
        case .groupUpdate(_, let before, let after):
            return differing(["name": before.name != after.name])
        case .approvalPolicyUpdate(_, let before, let after):
            return after.changedFields(from: before)
        default:
            return []
        }
    }

    func companyContext(on db: any Database) async throws -> Set<UUID> {
        switch self {
        case .companyUpdate(let id, _, _), .companyDelete(let id, _):
            return [id]
        case .fiscalPeriodCreate(let creation):
            return [creation.companyId]
        case .fiscalPeriodClose(_, let companyID), .fiscalPeriodReopen(_, let companyID),
             .glEntryPost(_, let companyID, _), .glEntryReverse(_, let companyID, _),
             .procurementDutyRuleUpdate(let companyID, _, _):
            return [companyID]
        case .purchaseOrderIssue(let issue):
            return [issue.companyId]
        case .groupCompanyCreate(let draft), .groupCompanyDelete(let draft):
            return [draft.companyId]
        case .groupUpdate(let id, _, _), .groupDelete(let id, _):
            return try await eligibleCompanies(groupID: id, on: db)
        case .groupMemberCreate(let draft), .groupMemberDelete(let draft):
            return try await eligibleCompanies(groupID: draft.groupId, on: db)
        case .groupRoleCreate(let draft), .groupRoleDelete(let draft):
            return try await eligibleCompanies(groupID: draft.groupId, on: db)
        case .organizationInvitationCreate(let draft):
            guard let groupID = draft.groupId else { return [] }
            return try await eligibleCompanies(groupID: groupID, on: db)
        default:
            return []
        }
    }
}

func differing(_ fields: [String: Bool]) -> Set<String> {
    Set(fields.compactMap { name, changed in changed ? name : nil })
}

private func eligibleCompanies(groupID: UUID, on db: any Database) async throws -> Set<UUID> {
    let links = try await GroupCompany.query(on: db).filter(\.$group.$id == groupID).all()
    return Set(links.map(\.$company.id))
}

extension ProposedChange {
    private enum CodingKeys: String, CodingKey {
        case permission
        case targetId
        case before
        case after
        case vendorId
        case expectedRevisionId, rotateSecret, companyId, revision, postingDate
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(permission.rawValue, forKey: .permission)
        if let targetID {
            try container.encode(targetID, forKey: .targetId)
        }
        switch self {
        case .webhookSubscriptionCreate(let after):
            try container.encode(after, forKey: .after)
        case .webhookSubscriptionUpdate(_, let expected, let before, let after, let rotate):
            try container.encode(expected, forKey: .expectedRevisionId)
            try container.encode(before, forKey: .before)
            try container.encode(after, forKey: .after)
            try container.encode(rotate, forKey: .rotateSecret)
        case .webhookSubscriptionDelete(_, let expected):
            try container.encode(expected, forKey: .expectedRevisionId)
        case .serviceAccountCreate(let after):
            try container.encode(after, forKey: .after)
        case .serviceAccountUpdate(_, let before, let after):
            try container.encode(before, forKey: .before)
            try container.encode(after, forKey: .after)
        case .serviceAccountDelete(_, let before):
            try container.encode(before, forKey: .before)
        case .organizationUpdate(_, let before, let after), .companyUpdate(_, let before, let after):
            try container.encode(before, forKey: .before)
            try container.encode(after, forKey: .after)
        case .organizationDelete(_, let before), .companyDelete(_, let before):
            try container.encode(before, forKey: .before)
        case .companyCreate(let after):
            try container.encode(after, forKey: .after)
        case .vendorCreate(let after):
            try container.encode(after, forKey: .after)
        case .vendorUpdate(_, let before, let after):
            try container.encode(before, forKey: .before)
            try container.encode(after, forKey: .after)
        case .vendorBankCreate(let vendorID, let after):
            try container.encode(vendorID, forKey: .vendorId)
            try container.encode(after, forKey: .after)
        case .vendorBankUpdate(_, let vendorID, let before, let after):
            try container.encode(vendorID, forKey: .vendorId)
            try container.encode(before, forKey: .before)
            try container.encode(after, forKey: .after)
        case .glAccountCreate(let after):
            try container.encode(after, forKey: .after)
        case .glAccountUpdate(_, let before, let after):
            try container.encode(before, forKey: .before)
            try container.encode(after, forKey: .after)
        case .fiscalPeriodCreate(let creation):
            try container.encode(creation, forKey: .after)
        case .fiscalPeriodClose(_, let companyID), .fiscalPeriodReopen(_, let companyID):
            try container.encode(companyID, forKey: .companyId)
        case .glEntryPost(_, let companyID, let revision):
            try container.encode(companyID, forKey: .companyId)
            try container.encode(revision, forKey: .revision)
        case .glEntryReverse(_, let companyID, let postingDate):
            try container.encode(companyID, forKey: .companyId)
            try container.encode(postingDate, forKey: .postingDate)
        case .purchaseOrderIssue(let issue):
            try container.encode(issue, forKey: .after)
        case .procurementDutyRuleUpdate(_, let before, let after):
            try container.encode(before, forKey: .before)
            try container.encode(after, forKey: .after)
        case .organizationUserDelete:
            break
        case .organizationInvitationCreate(let draft):
            try container.encode(draft, forKey: .after)
        case .organizationInvitationDelete:
            break
        case .roleCreate(let draft):
            try container.encode(draft, forKey: .after)
        case .roleUpdate(_, let before, let after):
            try container.encode(before, forKey: .before)
            try container.encode(after, forKey: .after)
        case .roleDelete(_, let before):
            try container.encode(before, forKey: .before)
        case .groupCreate(let name):
            try container.encode(GroupSnapshot(name: name), forKey: .after)
        case .groupUpdate(_, let before, let after):
            try container.encode(before, forKey: .before)
            try container.encode(after, forKey: .after)
        case .groupDelete(_, let before):
            try container.encode(before, forKey: .before)
        case .groupMemberCreate(let draft), .groupMemberDelete(let draft):
            try container.encode(draft, forKey: .after)
        case .groupRoleCreate(let draft), .groupRoleDelete(let draft):
            try container.encode(draft, forKey: .after)
        case .groupCompanyCreate(let draft), .groupCompanyDelete(let draft):
            try container.encode(draft, forKey: .after)
        case .approvalPolicyCreate(let definition):
            try container.encode(definition, forKey: .after)
        case .approvalPolicyUpdate(_, let before, let after):
            try container.encode(before, forKey: .before)
            try container.encode(after, forKey: .after)
        case .approvalPolicyDelete(_, let before):
            try container.encode(before, forKey: .before)
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawPermission = try container.decode(String.self, forKey: .permission)
        guard let permission = Permission(rawValue: rawPermission) else {
            throw DecodingError.dataCorruptedError(
                forKey: .permission,
                in: container,
                debugDescription: "Unknown permission \(rawPermission)"
            )
        }
        switch permission {
        case .webhookSubscriptionCreate:
            self = .webhookSubscriptionCreate(try container.decode(WebhookConfiguration.self, forKey: .after))
        case .webhookSubscriptionUpdate:
            self = .webhookSubscriptionUpdate(id: try container.decode(UUID.self, forKey: .targetId),
                expectedRevisionID: try container.decode(UUID.self, forKey: .expectedRevisionId),
                before: try container.decode(WebhookConfiguration.self, forKey: .before),
                after: try container.decode(WebhookConfiguration.self, forKey: .after),
                rotateSecret: try container.decode(Bool.self, forKey: .rotateSecret))
        case .webhookSubscriptionDelete:
            self = .webhookSubscriptionDelete(id: try container.decode(UUID.self, forKey: .targetId),
                expectedRevisionID: try container.decode(UUID.self, forKey: .expectedRevisionId))
        case .serviceAccountCreate:
            self = .serviceAccountCreate(try container.decode(ServiceAccountSnapshot.self, forKey: .after))
        case .serviceAccountUpdate:
            self = .serviceAccountUpdate(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(ServiceAccountSnapshot.self, forKey: .before),
                after: try container.decode(ServiceAccountSnapshot.self, forKey: .after)
            )
        case .serviceAccountDelete:
            self = .serviceAccountDelete(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(ServiceAccountSnapshot.self, forKey: .before)
            )
        case .organizationUpdate:
            self = .organizationUpdate(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(CodeNameSnapshot.self, forKey: .before),
                after: try container.decode(CodeNameSnapshot.self, forKey: .after)
            )
        case .organizationDelete:
            self = .organizationDelete(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(CodeNameSnapshot.self, forKey: .before)
            )
        case .companyCreate:
            self = .companyCreate(try container.decode(CompanyCreateSnapshot.self, forKey: .after))
        case .companyUpdate:
            self = .companyUpdate(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(CodeNameSnapshot.self, forKey: .before),
                after: try container.decode(CodeNameSnapshot.self, forKey: .after)
            )
        case .companyDelete:
            self = .companyDelete(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(CodeNameSnapshot.self, forKey: .before)
            )
        case .vendorCreate:
            self = .vendorCreate(try container.decode(VendorFields.self, forKey: .after))
        case .vendorUpdate:
            self = .vendorUpdate(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(VendorFields.self, forKey: .before),
                after: try container.decode(VendorFields.self, forKey: .after)
            )
        case .vendorBankCreate:
            self = .vendorBankCreate(
                vendorID: try container.decode(UUID.self, forKey: .vendorId),
                try container.decode(VendorBankFields.self, forKey: .after)
            )
        case .vendorBankUpdate:
            self = .vendorBankUpdate(
                id: try container.decode(UUID.self, forKey: .targetId),
                vendorID: try container.decode(UUID.self, forKey: .vendorId),
                before: try container.decode(VendorBankFields.self, forKey: .before),
                after: try container.decode(VendorBankFields.self, forKey: .after)
            )
        case .glAccountCreate:
            self = .glAccountCreate(try container.decode(GLAccountDraft.self, forKey: .after))
        case .glAccountUpdate:
            self = .glAccountUpdate(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(GLAccountSnapshot.self, forKey: .before),
                after: try container.decode(GLAccountSnapshot.self, forKey: .after)
            )
        case .fiscalPeriodCreate:
            self = .fiscalPeriodCreate(try container.decode(FiscalPeriodCreation.self, forKey: .after))
        case .fiscalPeriodClose, .fiscalPeriodReopen:
            let id = try container.decode(UUID.self, forKey: .targetId)
            let companyID = try container.decode(UUID.self, forKey: .companyId)
            self = permission == .fiscalPeriodClose ? .fiscalPeriodClose(id: id, companyID: companyID) : .fiscalPeriodReopen(id: id, companyID: companyID)
        case .glEntryPost:
            self = .glEntryPost(
                id: try container.decode(UUID.self, forKey: .targetId),
                companyID: try container.decode(UUID.self, forKey: .companyId),
                revision: try container.decode(Int.self, forKey: .revision)
            )
        case .glEntryReverse:
            self = .glEntryReverse(
                id: try container.decode(UUID.self, forKey: .targetId),
                companyID: try container.decode(UUID.self, forKey: .companyId),
                postingDate: try container.decode(CalendarDate.self, forKey: .postingDate)
            )
        case .purchaseOrderIssue:
            self = .purchaseOrderIssue(try container.decode(PurchaseOrderIssue.self, forKey: .after))
        case .procurementDutyRuleUpdate:
            self = .procurementDutyRuleUpdate(
                companyID: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(DutyRuleSet.self, forKey: .before),
                after: try container.decode(DutyRuleSet.self, forKey: .after)
            )
        case .organizationUserDelete:
            self = .organizationUserDelete(userID: try container.decode(UUID.self, forKey: .targetId))
        case .organizationInvitationCreate:
            self = .organizationInvitationCreate(try container.decode(InvitationDraft.self, forKey: .after))
        case .organizationInvitationDelete:
            self = .organizationInvitationDelete(id: try container.decode(UUID.self, forKey: .targetId))
        case .roleCreate:
            self = .roleCreate(try container.decode(RoleDraft.self, forKey: .after))
        case .roleUpdate:
            self = .roleUpdate(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(RoleSnapshot.self, forKey: .before),
                after: try container.decode(RoleSnapshot.self, forKey: .after)
            )
        case .roleDelete:
            self = .roleDelete(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(RoleSnapshot.self, forKey: .before)
            )
        case .groupCreate:
            self = .groupCreate(name: try container.decode(GroupSnapshot.self, forKey: .after).name)
        case .groupUpdate:
            self = .groupUpdate(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(GroupSnapshot.self, forKey: .before),
                after: try container.decode(GroupSnapshot.self, forKey: .after)
            )
        case .groupDelete:
            self = .groupDelete(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(GroupSnapshot.self, forKey: .before)
            )
        case .groupMemberCreate:
            self = .groupMemberCreate(try container.decode(GroupMemberDraft.self, forKey: .after))
        case .groupMemberDelete:
            self = .groupMemberDelete(try container.decode(GroupMemberDraft.self, forKey: .after))
        case .groupRoleCreate:
            self = .groupRoleCreate(try container.decode(GroupRoleDraft.self, forKey: .after))
        case .groupRoleDelete:
            self = .groupRoleDelete(try container.decode(GroupRoleDraft.self, forKey: .after))
        case .groupCompanyCreate:
            self = .groupCompanyCreate(try container.decode(GroupCompanyDraft.self, forKey: .after))
        case .groupCompanyDelete:
            self = .groupCompanyDelete(try container.decode(GroupCompanyDraft.self, forKey: .after))
        case .approvalPolicyCreate:
            self = .approvalPolicyCreate(try container.decode(ApprovalPolicyDefinition.self, forKey: .after))
        case .approvalPolicyUpdate:
            self = .approvalPolicyUpdate(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(ApprovalPolicyDefinition.self, forKey: .before),
                after: try container.decode(ApprovalPolicyDefinition.self, forKey: .after)
            )
        case .approvalPolicyDelete:
            self = .approvalPolicyDelete(
                id: try container.decode(UUID.self, forKey: .targetId),
                before: try container.decode(ApprovalPolicyDefinition.self, forKey: .before)
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .permission,
                in: container,
                debugDescription: "Permission \(rawPermission) is not a proposed change"
            )
        }
    }
}
