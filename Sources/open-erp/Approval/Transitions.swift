import Fluent
import Vapor

/// A document moving to a new state, authorized by the approval policies that match it.
struct Transition {
    var organizationID: UUID
    var permission: Permission
    var companyID: UUID
    /// Zero or greater. A document with a negative total uses the total's magnitude.
    var amount: Decimal
    var currency: String
    /// Whether any line skips receipt matching, for a purchase order.
    var containsTwoWay: Bool?

    func matchingPolicies(_ policies: [ApprovalPolicy]) -> [ApprovalPolicy] {
        policies.filter(isMatched)
    }

    private func isMatched(by policy: ApprovalPolicy) -> Bool {
        guard amount >= 0,
              policy.$organization.id == organizationID,
              policy.permission == permission.rawValue,
              policy.$company.id == nil || policy.$company.id == companyID
        else { return false }
        if let condition = policy.containsTwoWay, condition != containsTwoWay { return false }
        guard let policyCurrency = policy.currency else { return true }
        return policyCurrency == currency
            && policy.minAmount.map { amount >= $0 } ?? true
            && policy.maxAmount.map { amount < $0 } ?? true
    }
}

/// Applies or holds the change, leaving an approval request either way. Runs in the caller's audited transaction.
func submitTransition(
    _ transition: Transition,
    change: ProposedChange,
    requesterID: UUID,
    on db: any Database
) async throws -> GetApprovalRequestDTO {
    let organizationID = transition.organizationID
    try await change.check(on: db, organizationID: organizationID)
    let policies = try await ApprovalPolicy.query(on: db, organizationID: organizationID)
        .filter(\.$permission == transition.permission.rawValue)
        .all()
    let matches = transition.matchingPolicies(policies)
    guard !matches.isEmpty else {
        throw Abort(.conflict, reason: "No approval policy on \(transition.permission.rawValue) covers this transition")
    }
    let approval = try await createRequest(
        for: change,
        permission: transition.permission,
        policies: matches,
        requesterID: requesterID,
        organizationID: organizationID,
        on: db
    )
    if case .purchaseOrderIssue(let issue) = change {
        _ = try await ProcurementDuties.evidence(of: approval, issue: issue, on: db)
        try await ProcurementDuties.requireStaffing(of: approval, issue: issue, on: db)
    }
    // Use the same immutable policy versions for execution and evidence.
    if try await pendingTrackCount(approval, on: db) == 0 {
        try await applyChange(of: approval, on: db)
    }
    return try await approval.detailedDTO(on: db)
}
