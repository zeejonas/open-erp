import Fluent
import Vapor

struct ApprovalWriteResult: @unchecked Sendable {
    private let value: Any

    init(_ value: Any) {
        self.value = value
    }

    func cast<T>() throws -> T {
        guard let typed = value as? T else {
            throw Abort(.internalServerError, reason: "Unexpected approval result")
        }
        return typed
    }
}

enum ApprovalOutcome<T: AsyncResponseEncodable & Sendable>: AsyncResponseEncodable, Sendable {
    case applied(T)
    case held(GetApprovalRequestDTO)

    func encodeResponse(for request: Request) async throws -> Response {
        switch self {
        case .applied(let value):
            return try await value.encodeResponse(for: request)
        case .held(let body):
            let response = Response(status: .accepted)
            try response.content.encode(body)
            return response
        }
    }
}

struct NewDecision: Sendable {
    var trackID: UUID?
    var stage: Int?
    var kind: ApprovalDecisionKind
    var decidedByID: UUID?
    var operatorName: String?
    var qualifyingGroupIDs: [UUID]
    var comment: String?
    /// The duty rules that allowed a purchase order approval.
    var dutyRuleVersion: Int?

    func insert(for request: ApprovalRequest, on db: any Database) async throws {
        let decision = ApprovalDecision(
            organizationID: request.$organization.id,
            requestID: try request.requireID(),
            trackID: trackID,
            stage: stage,
            kind: kind.rawValue,
            decidedByID: decidedByID,
            operatorName: operatorName,
            qualifyingGroupIDs: qualifyingGroupIDs,
            comment: comment
        )
        try await decision.save(on: db)
        if case .purchaseOrderIssue(let issue) = request.change, let dutyRuleVersion, let decidedByID {
            let action = DocumentAction(
                organizationID: request.$organization.id, companyID: issue.companyId, documentID: issue.purchaseOrderId,
                revisionID: issue.draftId, edit: issue.edit, kind: .approve, actorID: decidedByID
            )
            action.approvalRequestID = try request.requireID()
            action.approvalDecisionID = try decision.requireID()
            action.dutyRuleVersion = dutyRuleVersion
            try await action.create(on: db)
        }
        try await request.emit(.approvalDecisionRecorded, decision: decision, on: db)
        if kind == .override { try await request.emit(.approvalRequestOverridden, decision: decision, on: db) }
    }
}

struct ApprovalApplyFailure: Error, Sendable {
    var reason: String
    var decisions: [NewDecision]
    var actorID: UUID?
}
