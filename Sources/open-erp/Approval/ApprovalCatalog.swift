import Vapor

struct ApprovalCatalogEntry: Content {
    var permission: String
    var mode: ApprovalMode
    var fields: [String]
    var companyScope: Bool
}

/// What happens to a write on a permission when no approval policy matches it.
enum ApprovalMode: String, Codable, CaseIterable, Sendable {
    /// Policies cannot name the permission.
    case never
    /// The write applies.
    case optional
    /// The transition is rejected.
    case required
}

extension Permission {
    var approvalMode: ApprovalMode {
        switch self {
        case .fiscalPeriodClose, .fiscalPeriodReopen, .glEntryPost, .glEntryReverse, .purchaseOrderIssue:
            .required
        case .vendorCreate, .vendorUpdate, .vendorBankCreate, .vendorBankUpdate,
             .organizationUpdate, .organizationDelete, .companyCreate, .companyUpdate, .companyDelete,
             .organizationUserDelete, .organizationInvitationCreate, .organizationInvitationDelete,
             .roleCreate, .roleUpdate, .roleDelete, .groupCreate, .groupUpdate, .groupDelete,
             .groupMemberCreate, .groupMemberDelete, .groupRoleCreate, .groupRoleDelete,
             .groupCompanyCreate, .groupCompanyDelete, .approvalPolicyCreate, .approvalPolicyUpdate,
             .approvalPolicyDelete, .webhookSubscriptionCreate, .webhookSubscriptionUpdate, .webhookSubscriptionDelete,
             .serviceAccountCreate, .serviceAccountUpdate, .serviceAccountDelete, .glAccountCreate, .glAccountUpdate, .fiscalPeriodCreate,
             .procurementDutyRuleUpdate:
            .optional
        default: .never
        }
    }
}

enum ApprovalRequestStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case applied
    case rejected
    case withdrawn
    case failed
}

enum ApprovalTrackStatus: String, Codable, Sendable {
    case pending
    case approved
}

enum ApprovalDecisionKind: String, Codable, CaseIterable, Sendable {
    case approve
    case reject
    case override
}

enum ApprovalCatalog {
    static let companyScoped: Set<Permission> = [
        .companyUpdate,
        .companyDelete,
        .fiscalPeriodCreate,
        .groupUpdate,
        .groupDelete,
        .groupMemberCreate,
        .groupMemberDelete,
        .groupRoleCreate,
        .groupRoleDelete,
        .groupCompanyCreate,
        .groupCompanyDelete,
        .procurementDutyRuleUpdate,
    ]

    static let updateFields: [Permission: [String]] = [
        .vendorUpdate: ["code", "legalName", "dbaName", "taxId", "active", "allowNewPurchasingTxns", "allowNewBills", "allowNewPayments"],
        .vendorBankUpdate: ["label", "method", "accountNumber", "routingCode", "active"],
        .organizationUpdate: ["code", "name"],
        .companyUpdate: ["code", "name"],
        .glAccountUpdate: ["code", "name", "active"],
        .roleUpdate: ["name", "permissions"],
        .groupUpdate: ["name"],
        .approvalPolicyUpdate: ["name", "fields", "companyId", "currency", "minAmount", "maxAmount", "containsTwoWay", "stages"],
        .procurementDutyRuleUpdate: ["rules"],
        .webhookSubscriptionUpdate: ["name", "url", "eventTypes", "companyIds", "enabled", "rotateSecret"],
        .serviceAccountUpdate: ["name", "description", "ownerId", "subject", "enabled"],
    ]

    static func supportsCompanyScope(_ permission: Permission) -> Bool {
        permission.approvalMode == .required || companyScoped.contains(permission)
    }

    static func fields(for permission: Permission) -> [String] {
        updateFields[permission] ?? []
    }

    static var entries: [ApprovalCatalogEntry] {
        Permission.allCases.filter { $0.approvalMode != .never }.map { permission in
            ApprovalCatalogEntry(
                permission: permission.rawValue,
                mode: permission.approvalMode,
                fields: fields(for: permission),
                companyScope: supportsCompanyScope(permission)
            )
        }
    }
}

struct ApprovalSlotDTO: Content, Equatable {
    var groupId: UUID
    var required: Int
}

struct ApprovalStageDTO: Content, Equatable {
    var slots: [ApprovalSlotDTO]
}

struct ApprovalPolicyDefinition: Content, Equatable {
    var name: String
    var permission: String
    var fields: [String]
    var companyId: UUID?
    var currency: String?
    /// Inclusive. Amounts are strings so that no client rounds them through a binary float.
    var minAmount: String?
    /// Exclusive.
    var maxAmount: String?
    /// Limits a purchase order policy to orders with, or without, a two-way line.
    var containsTwoWay: Bool?
    var stages: [ApprovalStageDTO]

    func normalized() -> ApprovalPolicyDefinition {
        var copy = self
        copy.fields = Array(Set(fields)).sorted()
        // Equal amounts compare equal as text. Validation rejects a malformed amount, so it stays as sent.
        copy.minAmount = minAmount.map { Decimal(amount: $0)?.description ?? $0 }
        copy.maxAmount = maxAmount.map { Decimal(amount: $0)?.description ?? $0 }
        copy.stages = stages.map { stage in
            ApprovalStageDTO(slots: stage.slots.sorted { $0.groupId.uuidString < $1.groupId.uuidString })
        }
        return copy
    }

    func changedFields(from before: ApprovalPolicyDefinition) -> Set<String> {
        let after = normalized()
        let prior = before.normalized()
        var changed: Set<String> = []
        if prior.name != after.name { changed.insert("name") }
        if Set(prior.fields) != Set(after.fields) { changed.insert("fields") }
        if prior.companyId != after.companyId { changed.insert("companyId") }
        if prior.currency != after.currency { changed.insert("currency") }
        if prior.minAmount != after.minAmount { changed.insert("minAmount") }
        if prior.maxAmount != after.maxAmount { changed.insert("maxAmount") }
        if prior.containsTwoWay != after.containsTwoWay { changed.insert("containsTwoWay") }
        if prior.stages != after.stages { changed.insert("stages") }
        return changed
    }
}

extension Decimal {
    /// At most 15 digits with at most 4 decimal places and no sign. `Decimal(string:)` alone reads "12abc" as 12.
    init?(amount: String) {
        guard amount.wholeMatch(of: /[0-9]{1,15}(\.[0-9]{1,4})?/) != nil else { return nil }
        self.init(string: amount)
    }
}

extension ApprovalPolicyDefinition: Validatable {
    static func validations(_ validations: inout Validations) {
        validations.add(
            "name",
            as: String.self,
            is: !.empty && .count(1...100),
            customFailureDescription: "Name must be 1-100 characters"
        )
        validations.add("permission", as: String.self, is: !.empty, customFailureDescription: "permission is required")
    }
}

struct CodeNameSnapshot: Codable, Equatable, Sendable {
    var code: String
    var name: String
}

struct CompanyCreateSnapshot: Codable, Equatable, Sendable {
    var code: String
    var name: String
    var baseCurrency: String
}

struct RoleSnapshot: Codable, Equatable, Sendable {
    var name: String
    var permissions: [String]
}

struct RoleDraft: Codable, Equatable, Sendable {
    var name: String
    var level: String
    var permissions: [String]
}

struct GroupSnapshot: Codable, Equatable, Sendable {
    var name: String
}

struct InvitationDraft: Codable, Equatable, Sendable {
    var email: String
    var firstName: String
    var lastName: String
    var groupId: UUID?
    var invitationId: UUID?
}

struct GroupMemberDraft: Codable, Equatable, Sendable {
    var groupId: UUID
    var userId: UUID
}

struct GroupRoleDraft: Codable, Equatable, Sendable {
    var groupId: UUID
    var roleId: UUID
}

struct GroupCompanyDraft: Codable, Equatable, Sendable {
    var groupId: UUID
    var companyId: UUID
}
