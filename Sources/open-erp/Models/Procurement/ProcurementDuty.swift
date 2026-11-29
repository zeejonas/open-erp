import Fluent
import Vapor

enum Duty: String, Codable, CaseIterable, Comparable, Sendable {
    case vendorWrite = "vendor.write"
    case poWrite = "po.write"
    case poApprove = "po.approve"

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Each rule is a set of duties that no one person may perform together on one revision.
struct DutyRuleSet: Content, Equatable {
    /// Zero until a company configures its first rules.
    var version: Int
    var rules: [[Duty]]
}

/// The actors, rule version and skipped duties that governed an issued revision.
struct DutyEvidence: Content {
    var ruleVersion: Int
    var vendorWriters: [UUID]
    var orderWriters: [UUID]
    var approvers: [UUID]
    var skipped: [Duty]
    /// Duties whose history predates this system, because the order was imported.
    var unknown: [Duty]
}

/// One immutable replacement of a company's rules.
final class ProcurementDutyRuleVersion: Model, @unchecked Sendable {
    static let schema = "procurement_duty_rule_versions"

    @ID(key: .id) var id: UUID?
    @Field(key: "organization_id") var organizationID: UUID
    @Field(key: "company_id") var companyID: UUID
    @Field(key: "version") var version: Int
    @Field(key: "rule_set") var ruleSet: DutyRuleSet
    @Field(key: "created_by") var createdBy: UUID
    @OptionalField(key: "approval_request_id") var approvalRequestID: UUID?
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?

    init() {}
}

enum DocumentActionKind: String, Codable, Sendable {
    case write
    case machineWrite = "machine_write"
    case adopt
    case approve
}

/// Append-only evidence of who acted on one draft or issued revision. The database derives its duty from `kind`.
final class DocumentAction: Model, @unchecked Sendable {
    static let schema = "document_actions"

    @ID(key: .id) var id: UUID?
    @Field(key: "organization_id") var organizationID: UUID
    @Field(key: "company_id") var companyID: UUID
    @Field(key: "document_id") var documentID: UUID
    @Field(key: "revision_id") var revisionID: UUID
    @Field(key: "edit") var edit: Int
    @Field(key: "kind") var kind: DocumentActionKind
    @Field(key: "actor_id") var actorID: UUID
    @OptionalField(key: "approval_request_id") var approvalRequestID: UUID?
    @OptionalField(key: "approval_decision_id") var approvalDecisionID: UUID?
    @OptionalField(key: "duty_rule_version") var dutyRuleVersion: Int?
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?

    init() {}

    init(organizationID: UUID, companyID: UUID, documentID: UUID, revisionID: UUID, edit: Int, kind: DocumentActionKind, actorID: UUID) {
        self.organizationID = organizationID
        self.companyID = companyID
        self.documentID = documentID
        self.revisionID = revisionID
        self.edit = edit
        self.kind = kind
        self.actorID = actorID
    }

    convenience init(_ kind: DocumentActionKind, on draft: PurchaseOrderRevision, actorID: UUID) throws {
        try self.init(
            organizationID: draft.organizationID, companyID: draft.companyID, documentID: draft.purchaseOrderID,
            revisionID: draft.requireID(), edit: draft.edit, kind: kind, actorID: actorID
        )
    }
}
