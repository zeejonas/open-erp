@testable import open_erp
import Fluent
import Foundation
import Testing
import VaporTesting

extension OpenERPTests {
    @Test("A change is controlled when it decides who holds company-level permissions or approves transitions")
    func controlledChangeDetection() async throws {
        try await withApp { app in
            let org = try await ControlledOrganization(app, code: "ACME")
            let bot = try await createServiceAccount(on: app.db, organizationID: org.id, subject: "bot", ownerID: org.target)
            let botID = try bot.requireID()
            let organizationRole = Role(organizationID: org.id, name: "Viewer", level: .organization)
            try await organizationRole.create(on: app.db)
            let organizationRoleID = try organizationRole.requireID()

            // A policy on a transition names this group; `company:update` stands in for a transition.
            let approvers = try await org.makeGroup("Approvers", on: app.db)
            let definition = ApprovalPolicyDefinition(
                name: "Issue", permission: Permission.companyUpdate.rawValue, fields: [], companyId: nil,
                stages: [.init(slots: [.init(groupId: approvers, required: 1)])])
            let policy = ApprovalPolicy(
                organizationID: org.id, name: "Issue", permission: definition.permission, fields: [],
                companyID: nil, currentVersion: 1, createdByID: nil)
            try await policy.create(on: app.db)
            let policyID = try policy.requireID()
            try await ApprovalPolicySlot(
                organizationID: org.id, policyID: policyID, stage: 1, groupID: approvers, required: 1, createdByID: nil
            ).create(on: app.db)

            func isControlled(_ change: ProposedChange, transitions: Set<Permission> = [.companyUpdate]) async throws -> Bool {
                try await change.isControlled(organizationID: org.id, transitions: transitions, on: app.db)
            }
            func groupChanges(_ groupID: UUID) -> [ProposedChange] {
                let member = GroupMemberDraft(groupId: groupID, userId: org.target)
                let role = GroupRoleDraft(groupId: groupID, roleId: organizationRoleID)
                let company = GroupCompanyDraft(groupId: groupID, companyId: UUID())
                return [
                    .groupMemberCreate(member), .groupMemberDelete(member), .groupRoleCreate(role), .groupRoleDelete(role),
                    .groupCompanyCreate(company), .groupCompanyDelete(company),
                    .organizationInvitationCreate(.init(email: "a@example.com", firstName: "A", lastName: "B", groupId: groupID)),
                ]
            }
            for (groupID, expected) in [(org.controlledGroup, true), (approvers, true), (org.ordinaryGroup, false)] {
                for change in groupChanges(groupID) {
                    #expect(try await isControlled(change) == expected, "\(change)")
                }
            }
            for change in groupChanges(approvers) {
                #expect(try await !isControlled(change, transitions: []), "\(change)")
            }
            let attach = ProposedChange.groupRoleCreate(.init(groupId: org.ordinaryGroup, roleId: org.companyRole))
            #expect(try await isControlled(attach))

            let before = RoleSnapshot(name: "Before", permissions: [])
            let after = RoleSnapshot(name: "After", permissions: [])
            #expect(try await isControlled(.roleUpdate(id: org.companyRole, before: before, after: after)))
            #expect(try await !isControlled(.roleUpdate(id: organizationRoleID, before: before, after: after)))

            for change in [
                ProposedChange.approvalPolicyCreate(definition),
                .approvalPolicyUpdate(id: policyID, before: definition, after: definition),
                .approvalPolicyDelete(id: policyID, before: definition),
            ] {
                #expect(try await isControlled(change))
                #expect(try await !isControlled(change, transitions: []))
            }

            let account = ServiceAccountSnapshot(name: "Bot", description: nil, ownerId: org.target, subject: "bot", enabled: true)
            var renamed = account, rebound = account, reowned = account, disabled = account
            renamed.name = "Robot"
            rebound.subject = "other"
            reowned.ownerId = org.admin.id
            disabled.enabled = false
            for after in [renamed, rebound, reowned, disabled] {
                #expect(try await !isControlled(.serviceAccountUpdate(id: botID, before: account, after: after)))
            }
            try await org.join(botID, org.controlledGroup, on: app.db)
            #expect(try await !isControlled(.serviceAccountUpdate(id: botID, before: account, after: renamed)))
            for after in [rebound, reowned, disabled] {
                #expect(try await isControlled(.serviceAccountUpdate(id: botID, before: account, after: after)))
            }
            for change in [
                ProposedChange.organizationUserDelete(userID: org.target),
                .serviceAccountDelete(id: botID, before: account),
                .groupDelete(id: org.controlledGroup, before: .init(name: "Controlled")),
            ] {
                #expect(try await !isControlled(change), "\(change)")
            }

            // A deleted role or policy controls nothing.
            try await Role.find(org.companyRole, on: app.db)?.delete(on: app.db)
            try await policy.delete(on: app.db)
            for groupID in [org.controlledGroup, approvers] {
                #expect(try await !isControlledGroup(in: [groupID], transitions: [.companyUpdate], on: app.db))
            }
        }
    }

    @Test("Controlled changes are held without any policy, and other changes apply")
    func controlledChangesAreHeld() async throws {
        try await withApp { app in
            let org = try await ControlledOrganization(app, code: "ACME")
            let other = try await ControlledOrganization(app, code: "OTHER")
            let outsider = try await org.member(app, "outsider", permissions: [.groupRead])

            let addition = try await org.addMember(app, org.target, to: org.controlledGroup, as: org.admin)
            #expect(addition.status == .accepted)
            let held = try addition.content.decode(GetApprovalRequestDTO.self)
            #expect(held.status == "pending")
            #expect(held.tracks.count == 1)
            #expect(held.tracks.first?.policyVersionId == nil)
            #expect(held.tracks.first?.definition == nil)
            #expect(try await !org.isMember(org.target, of: org.controlledGroup, on: app.db))

            let attachment = try await org.send(
                app, .POST, "groups/\(org.ordinaryGroup)/roles", as: org.admin, AddGroupRoleDTO(roleId: org.companyRole))
            #expect(attachment.status == .accepted)
            #expect(try await GroupRole.query(on: app.db).filter(\.$group.$id == org.ordinaryGroup).count() == 0)

            let ordinary = try await org.addMember(app, org.target, to: org.ordinaryGroup, as: org.admin)
            #expect(ordinary.status == .ok)
            #expect(try await org.isMember(org.target, of: org.ordinaryGroup, on: app.db))

            let requests = try await ApprovalRequest.query(on: app.db).count()
            #expect(try await org.addMember(app, org.target, to: org.controlledGroup, as: outsider).status == .forbidden)
            #expect(try await other.addMember(app, other.target, to: org.controlledGroup, as: other.admin).status == .notFound)
            #expect(try await ApprovalRequest.query(on: app.db).count() == requests)

            // Access that only leaves is not delayed.
            let leaver = try await org.member(app, "leaver", permissions: [])
            try await org.join(leaver.id, org.controlledGroup, on: app.db)
            let removal = try await org.send(app, .DELETE, "organization-users/\(leaver.id)", as: org.admin)
            #expect(removal.status == .noContent || removal.status == .ok)
            #expect(try await !org.isMember(leaver.id, of: org.controlledGroup, on: app.db))
        }
    }

    @Test("A controlled change is refused when no second person could approve it")
    func noSecondPerson() async throws {
        try await withApp { app in
            let org = try await ControlledOrganization(app, code: "ACME", secondAdmin: false)
            // Neither a service account nor a person without the permission is a second person.
            try await createServiceAccount(
                on: app.db, organizationID: org.id, subject: "bot", ownerID: org.target, permissions: [.groupMemberCreate])
            #expect(try await org.addMember(app, org.target, to: org.controlledGroup, as: org.admin).status == .conflict)
            #expect(try await ApprovalRequest.query(on: app.db).count() == 0)
            #expect(try await BusinessEvent.query(on: app.db).filter(\.$resourceType == .approvalRequest).count() == 0)
            #expect(try await !org.isMember(org.target, of: org.controlledGroup, on: app.db))
        }
    }

    @Test("Only another person holding the permission can be the second person")
    func secondPersonEligibility() async throws {
        try await withApp { app in
            let org = try await ControlledOrganization(app, code: "ACME")
            let other = try await ControlledOrganization(app, code: "OTHER")
            try await createServiceAccount(
                on: app.db, organizationID: org.id, subject: "bot", ownerID: org.target, permissions: Permission.allCases)
            let bot = ControlledOrganization.Member(id: UUID(), token: try await signAccessToken(on: app, subject: "bot"))
            let former = try await org.member(app, "former", permissions: [.groupMemberCreate])
            let reader = try await org.member(app, "reader", permissions: [.groupMemberDelete])
            let held = try await org.hold(app, org.target, in: org.controlledGroup)

            #expect(try await org.awaiting(app, former) == [held])
            try await RolePermission.query(on: app.db)
                .join(Role.self, on: \RolePermission.$role.$id == \Role.$id)
                .filter(Role.self, \.$name == "permissions-former@example.com")
                .first()?.delete(on: app.db)

            for caller in [org.admin, bot, former, reader] {
                #expect(try await org.awaiting(app, caller).isEmpty)
                #expect(try await org.approve(app, held, as: caller).status == .forbidden)
                let rejection = try await org.send(
                    app, .POST, "approval-requests/\(held)/reject", as: caller, ApprovalCommentDTO(comment: "No"))
                #expect(rejection.status == .forbidden)
            }
            #expect(try await org.send(app, .GET, "approval-requests/\(held)", as: former).status == .forbidden)
            #expect(try await other.approve(app, held, as: other.admin).status == .notFound)
            #expect(try await ApprovalDecision.query(on: app.db).count() == 0)

            #expect(try await org.awaiting(app, org.second) == [held])
            let approval = try await org.approve(app, held, as: org.second)
            let applied = try approval.content.decode(GetApprovalRequestDTO.self)
            #expect(applied.status == "applied")
            let membership = try await GroupMember.query(on: app.db).filter(\.$group.$id == org.controlledGroup).first()
            #expect(membership?.$createdBy.id == org.admin.id)
            let decision = try #require(try await ApprovalDecision.query(on: app.db).first())
            #expect(decision.$decidedBy.id == org.second.id)
            let granting = try await AccessGroup.query(on: app.db).filter(\.$name == "permissions-acme-second@example.com").first()
            #expect(decision.qualifyingGroupIDs == [try #require(granting?.id)])

            let refused = try await org.hold(app, former.id, in: org.controlledGroup)
            let rejection = try await org.send(
                app, .POST, "approval-requests/\(refused)/reject", as: org.second, ApprovalCommentDTO(comment: "No"))
            #expect(try rejection.content.decode(GetApprovalRequestDTO.self).status == "rejected")
            #expect(try await !org.isMember(former.id, of: org.controlledGroup, on: app.db))
        }
    }

    @Test("A matching policy applies in addition to the second person")
    func secondPersonAndPolicy() async throws {
        try await withApp { app in
            let org = try await ControlledOrganization(app, code: "ACME")
            let approvers = try await org.makeGroup("Approvers", on: app.db)
            let approver = try await org.member(app, "approver", permissions: [])
            for userID in [approver.id, org.second.id] { try await org.join(userID, approvers, on: app.db) }
            let policy = try await org.send(app, .POST, "approval-policies", as: org.admin, ApprovalPolicyDefinition(
                name: "Members", permission: Permission.groupMemberCreate.rawValue, fields: [], companyId: nil,
                stages: [.init(slots: [.init(groupId: approvers, required: 1)])]))
            #expect(policy.status == .ok)

            let held = try await org.hold(app, org.target, in: org.controlledGroup)
            let first = try await org.approve(app, held, as: approver).content.decode(GetApprovalRequestDTO.self)
            #expect(first.status == "pending")
            #expect(Set(first.tracks.map { "\($0.policyVersionId == nil) \($0.status)" }) == ["false approved", "true pending"])
            #expect(try await !org.isMember(org.target, of: org.controlledGroup, on: app.db))
            let second = try await org.approve(app, held, as: org.second).content.decode(GetApprovalRequestDTO.self)
            #expect(second.status == "applied")

            // One approval counts in every track where the approver is eligible.
            let single = try await org.hold(app, approver.id, in: org.controlledGroup)
            let both = try await org.approve(app, single, as: org.second).content.decode(GetApprovalRequestDTO.self)
            #expect(both.status == "applied")
            #expect(both.decisions.count == 2)
        }
    }

    @Test("A held change fails when its group became controlled without a second person")
    func groupBecameControlled() async throws {
        try await withApp { app in
            let org = try await ControlledOrganization(app, code: "ACME")
            let approvers = try await org.makeGroup("Approvers", on: app.db)
            for userID in [org.second.id, org.target] { try await org.join(userID, approvers, on: app.db) }
            let policy = try await org.send(app, .POST, "approval-policies", as: org.admin, ApprovalPolicyDefinition(
                name: "Members", permission: Permission.groupMemberCreate.rawValue, fields: [], companyId: nil,
                stages: [.init(slots: [.init(groupId: approvers, required: 1)])]))
            #expect(policy.status == .ok)

            let held = try await org.hold(app, org.target, in: org.ordinaryGroup)
            try await GroupRole(organizationID: org.id, groupID: org.ordinaryGroup, roleID: org.companyRole).create(on: app.db)
            let failed = try await org.approve(app, held, as: org.second).content.decode(GetApprovalRequestDTO.self)
            #expect(failed.status == "failed")
            #expect(failed.failureReason?.contains("second person") == true)
            #expect(try await !org.isMember(org.target, of: org.ordinaryGroup, on: app.db))
        }
    }

    @Test("An invitation joins a controlled group only when a second person approved it")
    func controlledInvitations() async throws {
        try await withApp { app in
            let org = try await ControlledOrganization(app, code: "ACME")
            func invite(_ name: String, to groupID: UUID) async throws -> TestingHTTPResponse {
                try await org.send(app, .POST, "organization-invitations", as: org.admin, CreateInvitationDTO(
                    email: "\(name)@example.com", firstName: name, lastName: "Acme", groupId: groupID))
            }
            func accept(_ name: String, _ token: String) async throws -> TestingHTTPResponse {
                stubUserInfo(app, email: "\(name)@example.com", emailVerified: true)
                let subject = try await signAccessToken(on: app, subject: name)
                return try await app.sendRequest(.POST, "invitations/accept", beforeRequest: { req in
                    authorize(&req, token: subject)
                    try req.content.encode(AcceptInvitationDTO(token: token))
                })
            }

            let early = try await invite("early", to: org.ordinaryGroup)
            #expect(early.status == .ok)
            let earlyToken = try early.content.decode(CreateInvitationResponse.self).token
            try await GroupRole(organizationID: org.id, groupID: org.ordinaryGroup, roleID: org.companyRole).create(on: app.db)
            #expect(try await accept("early", earlyToken).status == .conflict)
            #expect(try await User.query(on: app.db).filter(\.$email == "early@example.com").first() == nil)

            let reviewed = try await invite("reviewed", to: org.controlledGroup)
            #expect(reviewed.status == .accepted)
            let held = try reviewed.content.decode(GetApprovalRequestDTO.self)
            let token = try #require(held.invitation?.token)
            #expect(try await accept("reviewed", token).status == .conflict)
            #expect(try await org.approve(app, #require(held.id), as: org.second).status == .ok)
            #expect(try await accept("reviewed", token).status == .ok)
            let user = try #require(try await User.query(on: app.db).filter(\.$email == "reviewed@example.com").first())
            #expect(try await org.isMember(user.requireID(), of: org.controlledGroup, on: app.db))
        }
    }

    @Test("A request that needs a second person cannot be overridden")
    func secondPersonOverride() async throws {
        try await withApp { app in
            let org = try await ControlledOrganization(app, code: "ACME")
            let held = try await org.hold(app, org.target, in: org.controlledGroup)
            let master = try await org.send(
                app, .POST, "approval-requests/\(held)/override", as: org.second, ApprovalOverrideDTO(reason: "Urgent"))
            #expect(master.status == .conflict)
            await #expect {
                try await ApprovalActions.override(
                    requestID: held, organizationID: org.id, reason: "Urgent", operatorName: "Pat Operator", actorID: nil,
                    context: AuditContext(actorType: .operator, actorName: "Pat Operator"), on: app.db)
            } throws: { ($0 as? any AbortError)?.status == .conflict }
            #expect(try await ApprovalRequest.find(held, on: app.db)?.status == "pending")
            #expect(try await ApprovalDecision.query(on: app.db).count() == 0)
            #expect(try await !org.isMember(org.target, of: org.controlledGroup, on: app.db))
        }
    }

    @Test("Adding a member while the group becomes controlled cannot skip the second person")
    func concurrentControlledChanges() async throws {
        try await withApp { app in
            let org = try await ControlledOrganization(app, code: "ACME")
            let attached = AsyncStream.makeStream(of: Void.self)
            async let attachment: Void = app.db.auditedTransaction(AuditContext(actorType: .user, actorID: org.admin.id)) { db in
                // The same steps as the final approval that attaches the role.
                do {
                    defer { attached.continuation.finish() }
                    let change = ProposedChange.groupRoleCreate(.init(groupId: org.ordinaryGroup, roleId: org.companyRole))
                    try await change.check(on: db, organizationID: org.id)
                    _ = try await change.apply(on: db, actorID: org.admin.id, organizationID: org.id)
                }
                // Hold the lock long enough for the addition to reach it.
                try await Task.sleep(for: .milliseconds(500))
            }
            for await _ in attached.stream {}
            let addition = try await org.addMember(app, org.target, to: org.ordinaryGroup, as: org.admin)
            try await attachment
            #expect(addition.status == .accepted)
            #expect(try await !org.isMember(org.target, of: org.ordinaryGroup, on: app.db))
        }
    }
}

/// An organization with two administrators, a group holding a company-level role, and a group holding nothing.
private struct ControlledOrganization: Sendable {
    struct Member: Sendable {
        var id: UUID
        var token: String
    }

    let id: UUID
    let admin: Member
    let second: Member
    let target: UUID
    let companyRole: UUID
    let controlledGroup: UUID
    let ordinaryGroup: UUID

    init(_ app: Application, code: String, secondAdmin: Bool = true) async throws {
        let id = try await createOrganization(on: app.db, code: code, name: code).requireID()
        let prefix = code.lowercased()
        self.id = id
        admin = try await Self.member(app, id, "\(prefix)-admin", Permission.allCases)
        second = try await Self.member(app, id, "\(prefix)-second", secondAdmin ? Permission.allCases : [])
        target = try await Self.member(app, id, "\(prefix)-target", []).id
        let role = Role(organizationID: id, name: "Reviewer", level: .company)
        try await role.create(on: app.db)
        companyRole = try role.requireID()
        controlledGroup = try await Self.makeGroup("Controlled", id, on: app.db)
        ordinaryGroup = try await Self.makeGroup("Ordinary", id, on: app.db)
        try await GroupRole(organizationID: id, groupID: controlledGroup, roleID: companyRole).create(on: app.db)
    }

    private static func member(_ app: Application, _ id: UUID, _ name: String, _ permissions: [Permission]) async throws -> Member {
        let user = try await createMember(
            on: app.db, organizationID: id, email: "\(name)@example.com", subject: name, permissions: permissions)
        return Member(id: try user.requireID(), token: try await signAccessToken(on: app, subject: name))
    }

    private static func makeGroup(_ name: String, _ id: UUID, on db: any Database) async throws -> UUID {
        let group = AccessGroup(organizationID: id, name: name)
        try await group.create(on: db)
        return try group.requireID()
    }

    func member(_ app: Application, _ name: String, permissions: [Permission]) async throws -> Member {
        try await Self.member(app, id, name, permissions)
    }

    func makeGroup(_ name: String, on db: any Database) async throws -> UUID {
        try await Self.makeGroup(name, id, on: db)
    }

    func join(_ userID: UUID, _ groupID: UUID, on db: any Database) async throws {
        let membership = try #require(try await OrganizationUser.query(on: db, organizationID: id)
            .filter(\.$user.$id == userID).first())
        try await GroupMember(organizationID: id, groupID: groupID, organizationUserID: membership.requireID()).create(on: db)
    }

    func isMember(_ userID: UUID, of groupID: UUID, on db: any Database) async throws -> Bool {
        try await activeGroupIDs(userID: userID, organizationID: id, on: db).contains(groupID)
    }

    func send(
        _ app: Application, _ method: HTTPMethod, _ path: String, as member: Member, _ body: (any Content)? = nil
    ) async throws -> TestingHTTPResponse {
        try await app.sendRequest(method, path, beforeRequest: { req in
            authorize(&req, token: member.token, organizationID: id)
            if let body { try req.content.encode(body) }
        })
    }

    func addMember(_ app: Application, _ userID: UUID, to groupID: UUID, as member: Member) async throws -> TestingHTTPResponse {
        try await send(app, .POST, "groups/\(groupID)/members", as: member, AddGroupMemberDTO(userId: userID))
    }

    /// The administrator's addition, which must be held.
    func hold(_ app: Application, _ userID: UUID, in groupID: UUID) async throws -> UUID {
        let response = try await addMember(app, userID, to: groupID, as: admin)
        #expect(response.status == .accepted)
        return try #require(try response.content.decode(GetApprovalRequestDTO.self).id)
    }

    func approve(_ app: Application, _ requestID: UUID, as member: Member) async throws -> TestingHTTPResponse {
        try await send(app, .POST, "approval-requests/\(requestID)/approve", as: member)
    }

    func awaiting(_ app: Application, _ member: Member) async throws -> [UUID] {
        let response = try await send(app, .GET, "approval-requests/awaiting-me", as: member)
        return try response.content.decode(Page<GetApprovalRequestDTO>.self).items.compactMap(\.id)
    }
}
