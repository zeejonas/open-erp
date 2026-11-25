import Fluent
import SQLKit
import Vapor

/// Who performed each duty on one revision and its pinned vendor version.
struct DutyChain {
    var actors: [Duty: Set<UUID>]
    var skipped: Set<Duty> = []

    /// The first rule whose remaining duties were all performed by one person. A pending duty has no actor yet.
    func violatedRule(in rules: [[Duty]]) -> [Duty]? {
        rules.first { rule in
            let remaining = Set(rule).subtracting(skipped)
            return remaining.count >= 2 && actors.values.joined().contains { person in
                remaining.allSatisfy { actors[$0]?.contains(person) == true }
            }
        }
    }

    /// The first rule the person would break by approving. Conflicts of earlier approvers fail the issue when it applies.
    func violatedRule(in rules: [[Duty]], approving person: UUID) -> [Duty]? {
        DutyChain(
            actors: actors.mapValues { $0.intersection([person]) }.merging([.poApprove: [person]]) { $1 }, skipped: skipped
        ).violatedRule(in: rules)
    }
}

enum ProcurementDuties {
    static func currentRules(companyID: UUID, organizationID: UUID, on db: any Database) async throws -> DutyRuleSet {
        try await ProcurementDutyRuleVersion.query(on: db)
            .filter(\.$organizationID == organizationID).filter(\.$companyID == companyID)
            .sort(\.$version, .descending).first()?.ruleSet ?? DutyRuleSet(version: 0, rules: [])
    }

    static func checkUpdate(companyID: UUID, before: DutyRuleSet, after: DutyRuleSet, organizationID: UUID, on db: any Database) async throws {
        _ = try await Company.requireLedgerCompany(companyID, organizationID: organizationID, lock: true, on: db)
        try await throwIfStale(currentRules(companyID: companyID, organizationID: organizationID, on: db) != before)
        guard after.rules.allSatisfy({ Set($0).count >= 2 && Set($0).count == $0.count }) else {
            throw Abort(.badRequest, reason: "A rule needs at least two distinct duties")
        }
        guard Set(after.rules.map(Set.init)).count == after.rules.count else {
            throw Abort(.badRequest, reason: "Duplicate rules are not allowed")
        }
    }

    static func update(companyID: UUID, to rules: DutyRuleSet, organizationID: UUID, actorID: UUID, on db: any Database) async throws -> DutyRuleSet {
        let version = ProcurementDutyRuleVersion()
        version.organizationID = organizationID
        version.companyID = companyID
        version.version = rules.version
        version.ruleSet = rules
        version.createdBy = actorID
        try await version.create(on: db)
        return rules
    }

    static func actions(on revisionID: UUID, orderID: UUID, organizationID: UUID, on db: any Database) -> QueryBuilder<DocumentAction> {
        DocumentAction.query(on: db)
            .filter(\.$organizationID == organizationID).filter(\.$documentID == orderID).filter(\.$revisionID == revisionID)
    }

    /// A service account edit counts for no one until a person adopts the latest edit.
    static func needsAdoption(_ draft: PurchaseOrderRevision, on db: any Database) async throws -> Bool {
        let actions = try await actions(
            on: draft.requireID(), orderID: draft.purchaseOrderID, organizationID: draft.organizationID, on: db
        ).filter(\.$kind ~~ [.machineWrite, .adopt]).all()
        return actions.contains { $0.kind == .machineWrite }
            && !actions.contains { $0.kind == .adopt && $0.edit == draft.edit }
    }

    static func writers(_ draft: PurchaseOrderRevision, on db: any Database) async throws -> Set<UUID> {
        let actions = try await actions(
            on: draft.requireID(), orderID: draft.purchaseOrderID, organizationID: draft.organizationID, on: db
        ).filter(\.$kind ~~ [.write, .adopt]).all()
        return Set(actions.map(\.actorID))
    }

    static func chain(of approval: ApprovalRequest, issue: PurchaseOrderIssue, on db: any Database) async throws -> DutyChain {
        let organizationID = approval.$organization.id
        let actions = try await actions(
            on: issue.draftId, orderID: issue.purchaseOrderId, organizationID: organizationID, on: db
        ).filter(\.$kind != .machineWrite).all()
        guard let vendor = try await VendorVersion.query(on: db)
            .filter(\.$organizationID == organizationID).filter(\.$id == issue.vendorVersionId).first()
        else { throw Abort(.internalServerError, reason: "Vendor version unavailable") }
        let approvers = actions.filter { $0.kind == .approve && $0.approvalRequestID == approval.id }
        let tracks = try await ApprovalRequestTrack.query(on: db)
            .filter(\.$request.$id == approval.requireID()).with(\.$policyVersion).all()
        let needsApproval = tracks.contains { $0.policyVersion?.definition.stages.isEmpty != true }
        return DutyChain(
            actors: [
                .vendorWrite: Set(vendor.fieldWriters.values),
                .poWrite: Set(actions.filter { $0.kind != .approve }.map(\.actorID)),
                .poApprove: Set(approvers.map(\.actorID)),
            ],
            skipped: needsApproval ? [] : [.poApprove]
        )
    }

    /// The governing rule version when the person may approve the issue, otherwise nil.
    static func ruleVersion(
        approving approval: ApprovalRequest, issue: PurchaseOrderIssue, userID: UUID, on db: any Database
    ) async throws -> Int? {
        guard try await User.find(userID, on: db)?.kind == .person else { return nil }
        let rules = try await currentRules(companyID: issue.companyId, organizationID: approval.$organization.id, on: db)
        let chain = try await chain(of: approval, issue: issue, on: db)
        return chain.violatedRule(in: rules.rules, approving: userID) == nil ? rules.version : nil
    }

    /// Checks everyone's actions, including decisions made under earlier rules.
    static func evidence(of approval: ApprovalRequest, issue: PurchaseOrderIssue, on db: any Database) async throws -> DutyEvidence {
        let organizationID = approval.$organization.id
        let rules = try await currentRules(companyID: issue.companyId, organizationID: organizationID, on: db)
        let chain = try await chain(of: approval, issue: issue, on: db)
        if let rule = chain.violatedRule(in: rules.rules) {
            throw Abort(.conflict, reason: "One person performed every remaining duty of the rule \(rule.map(\.rawValue).joined(separator: ", "))")
        }
        let order = try await PurchaseOrderChanges.require(
            issue.purchaseOrderId, companyID: issue.companyId, organizationID: organizationID, on: db
        )
        let isImport = order.importSource != nil && issue.baseRevision == nil
        if isImport && chain.skipped.contains(.poApprove) {
            throw Abort(.conflict, reason: "The first issue of an imported order needs a person's approval")
        }
        func sorted(_ duty: Duty) -> [UUID] {
            (chain.actors[duty] ?? []).sorted { $0.uuidString < $1.uuidString }
        }
        return DutyEvidence(
            ruleVersion: rules.version, vendorWriters: sorted(.vendorWrite), orderWriters: sorted(.poWrite),
            approvers: sorted(.poApprove), skipped: chain.skipped.sorted(), unknown: isImport ? [.poWrite] : []
        )
    }

    /// Requires enough eligible people to complete every stage of every track.
    static func requireStaffing(of approval: ApprovalRequest, issue: PurchaseOrderIssue, on db: any Database) async throws {
        let organizationID = approval.$organization.id
        let access = try await AccessSnapshot.load(organizationID: organizationID, on: db)
        let rules = try await currentRules(companyID: issue.companyId, organizationID: organizationID, on: db)
        let chain = try await chain(of: approval, issue: issue, on: db)
        let people = access.groupsByMember.filter {
            !access.servicePrincipals.contains($0.key) && $0.key != approval.$requestedBy.id
        }
        let allowed = people.filter { chain.violatedRule(in: rules.rules, approving: $0.key) == nil }
        let tracks = try await ApprovalRequestTrack.query(on: db)
            .filter(\.$request.$id == approval.requireID()).with(\.$policyVersion).all()
        for definition in tracks.compactMap(\.policyVersion?.definition) {
            guard let stage = unstaffedStage(definition.stages, people: Array(allowed.values)) else { continue }
            let ruleCaused = unstaffedStage(definition.stages, people: Array(people.values)) == nil
            throw Abort(.conflict, reason: "Stage \(stage) of policy \(definition.name) has too few eligible people"
                + (ruleCaused ? " under the company's duty rules" : ""))
        }
    }

    /// The first stage that people cannot complete after filling the stages before it. A person signs a track once.
    static func unstaffedStage(_ stages: [ApprovalStageDTO], people: [Set<UUID>]) -> Int? {
        var groupsBySeat: [UUID: UUID] = [:]
        var slots: [(groupID: UUID, required: Int)] = []
        for (index, stage) in stages.enumerated() {
            for slot in stage.slots {
                let seat = UUID()
                groupsBySeat[seat] = slot.groupId
                slots.append((seat, slot.required))
            }
            let approvers = people.map { groups in Set(groupsBySeat.filter { groups.contains($0.value) }.keys) }
            if !stageIsComplete(approvers: approvers, slots: slots) { return index + 1 }
        }
        return nil
    }
}
