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

    enum Outcome {
        case rejected
        case allowed([ApprovalPolicy])
        case held([ApprovalPolicy])
    }

    /// Needs active policies with their slots loaded. Every matching policy applies, so none loosens another.
    func evaluate(_ policies: [ApprovalPolicy]) -> Outcome {
        let matches = policies.filter(isMatched)
        if matches.isEmpty { return .rejected }
        return matches.allSatisfy(\.slots.isEmpty) ? .allowed(matches) : .held(matches)
    }

    private func isMatched(by policy: ApprovalPolicy) -> Bool {
        guard amount >= 0,
              policy.$organization.id == organizationID,
              policy.permission == permission.rawValue,
              policy.$company.id == nil || policy.$company.id == companyID
        else { return false }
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
    let policies = try await ApprovalPolicy.query(on: db, organizationID: organizationID)
        .filter(\.$permission == transition.permission.rawValue)
        .with(\.$slots)
        .all()
    let matches: [ApprovalPolicy]
    let isAllowed: Bool
    switch transition.evaluate(policies) {
    case .rejected:
        throw Abort(.conflict, reason: "No approval policy on \(transition.permission.rawValue) covers this transition")
    case .allowed(let policies): (matches, isAllowed) = (policies, true)
    case .held(let policies): (matches, isAllowed) = (policies, false)
    }
    try await change.check(on: db, organizationID: organizationID)
    let approval = try await createRequest(
        for: change,
        permission: transition.permission,
        policies: matches,
        requesterID: requesterID,
        organizationID: organizationID,
        on: db
    )
    if isAllowed {
        try await applyChange(of: approval, on: db)
    }
    return try await approval.detailedDTO(on: db)
}
