import Vapor

enum RoleLevel: String, Codable, CaseIterable, Sendable {
    case organization
    case company
}

enum Permission: String, Codable, CaseIterable, Sendable {
    case organizationRead = "organization:read"
    case organizationUpdate = "organization:update"
    case organizationDelete = "organization:delete"
    case companyCreate = "company:create"
    case companyRead = "company:read"
    case companyUpdate = "company:update"
    case companyDelete = "company:delete"
    case organizationUserRead = "organization_user:read"
    case organizationUserDelete = "organization_user:delete"
    case organizationInvitationCreate = "organization_invitation:create"
    case organizationInvitationRead = "organization_invitation:read"
    case organizationInvitationDelete = "organization_invitation:delete"
    case roleCreate = "role:create"
    case roleRead = "role:read"
    case roleUpdate = "role:update"
    case roleDelete = "role:delete"
    case groupCreate = "group:create"
    case groupRead = "group:read"
    case groupUpdate = "group:update"
    case groupDelete = "group:delete"
    case groupMemberCreate = "group_member:create"
    case groupMemberRead = "group_member:read"
    case groupMemberDelete = "group_member:delete"
    case groupRoleCreate = "group_role:create"
    case groupRoleDelete = "group_role:delete"
    case groupCompanyCreate = "group_company:create"
    case groupCompanyDelete = "group_company:delete"
    case approvalPolicyCreate = "approval_policy:create"
    case approvalPolicyRead = "approval_policy:read"
    case approvalPolicyUpdate = "approval_policy:update"
    case approvalPolicyDelete = "approval_policy:delete"
    case approvalRequestRead = "approval_request:read"
    case approvalOverrideCreate = "approval_override:create"
    case auditEventRead = "audit_event:read"
    case webhookSubscriptionCreate = "webhook_subscription:create"
    case webhookSubscriptionRead = "webhook_subscription:read"
    case webhookSubscriptionUpdate = "webhook_subscription:update"
    case webhookSubscriptionDelete = "webhook_subscription:delete"
    case webhookSubscriptionDisable = "webhook_subscription:disable"
    case webhookEventRead = "webhook_event:read"
    case webhookPayloadRead = "webhook_payload:read"
    case webhookDeliveryRead = "webhook_delivery:read"
    case webhookSecretRead = "webhook_secret:read"
    case serviceAccountCreate = "service_account:create"
    case serviceAccountRead = "service_account:read"
    case serviceAccountUpdate = "service_account:update"
    case serviceAccountDelete = "service_account:delete"
    case serviceAccountDisable = "service_account:disable"
    case vendorRead = "vendor:read"
    case vendorCreate = "vendor:create"
    case vendorUpdate = "vendor:update"
    case vendorBankRead = "vendor_bank_account:read"
    case vendorBankCreate = "vendor_bank_account:create"
    case vendorBankUpdate = "vendor_bank_account:update"
    case glAccountCreate = "gl_account:create"
    case glAccountRead = "gl_account:read"
    case glAccountUpdate = "gl_account:update"
    case fiscalPeriodCreate = "fiscal_period:create"
    case fiscalPeriodRead = "fiscal_period:read"
    case fiscalPeriodClose = "fiscal_period:close"
    case fiscalPeriodReopen = "fiscal_period:reopen"
    case glEntryCreate = "gl_entry:create"
    case glEntryRead = "gl_entry:read"
    case glEntryPost = "gl_entry:post"
    case glEntryReverse = "gl_entry:reverse"
    case purchaseOrderCreate = "purchase_order:create"
    case purchaseOrderRead = "purchase_order:read"
    case purchaseOrderIssue = "purchase_order:issue"
    case procurementDutyRuleRead = "procurement_duty_rule:read"
    case procurementDutyRuleUpdate = "procurement_duty_rule:update"
    case companyAccessRead = "company_access:read"

    var level: RoleLevel {
        switch self {
        case .companyAccessRead, .fiscalPeriodCreate, .fiscalPeriodRead, .fiscalPeriodClose, .fiscalPeriodReopen,
             .glEntryCreate, .glEntryRead, .glEntryPost, .glEntryReverse,
             .purchaseOrderCreate, .purchaseOrderRead, .purchaseOrderIssue,
             .procurementDutyRuleRead, .procurementDutyRuleUpdate: .company
        default: .organization
        }
    }

    static let organizationLevel = allCases.filter { $0.level == .organization }
    static let companyLevel = allCases.filter { $0.level == .company }

    var isRead: Bool { rawValue.hasSuffix(":read") }
}

struct RoleTemplate: Sendable {
    var key: String
    var name: String
    var level: RoleLevel
    var permissions: [Permission]

    static let organizationAdministrator = RoleTemplate(
        key: "org_admin",
        name: "Organization Administrator",
        level: .organization,
        permissions: Permission.organizationLevel
    )

    static let organizationViewer = RoleTemplate(
        key: "org_viewer",
        name: "Organization Viewer",
        level: .organization,
        permissions: Permission.organizationLevel.filter {
            $0.isRead && $0 != .webhookPayloadRead && $0 != .webhookSecretRead
        }
    )

    static let all = [organizationAdministrator, organizationViewer]
}

struct GroupTemplate: Sendable {
    var key: String
    var name: String
    var roleKeys: [String]

    static let organizationAdministrators = GroupTemplate(
        key: "org_admins",
        name: "Organization Administrators",
        roleKeys: [RoleTemplate.organizationAdministrator.key]
    )

    static let organizationViewers = GroupTemplate(
        key: "org_viewers",
        name: "Organization Viewers",
        roleKeys: [RoleTemplate.organizationViewer.key]
    )

    static let all = [organizationAdministrators, organizationViewers]
}

func permissions(from rawValues: [String], level: RoleLevel) throws -> [Permission] {
    var resolved: [Permission] = []
    var seen: Set<Permission> = []
    for rawValue in rawValues {
        guard let permission = Permission(rawValue: rawValue) else {
            throw Abort(.badRequest, reason: "Unknown permission \(rawValue)")
        }
        guard permission.level == level else {
            throw Abort(.badRequest, reason: "Permission \(rawValue) does not match role level \(level.rawValue)")
        }
        if seen.insert(permission).inserted {
            resolved.append(permission)
        }
    }
    return resolved
}
