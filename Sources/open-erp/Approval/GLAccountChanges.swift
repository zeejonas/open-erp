import Fluent
import Foundation
import SQLKit
import Vapor

struct GLAccountSnapshot: Codable, Equatable, Sendable {
    var code: String
    var name: String
    var active: Bool

    init(_ account: GLAccount) {
        code = account.code
        name = account.name
        active = account.active
    }
}

enum GLAccountChanges {
    private static let duplicateCode = "A GL account with this code already exists"

    static func require(_ id: UUID, organizationID: UUID, on db: any Database) async throws -> GLAccount {
        guard let account = try await GLAccount.query(on: db, organizationID: organizationID).filter(\.$id == id).first() else {
            throw Abort(.notFound)
        }
        return account
    }

    static func checkCreate(_ draft: GLAccountDraft, organizationID: UUID, on db: any Database) async throws {
        try validate(code: draft.code, name: draft.name)
        if let parentID = draft.parentId,
           try await GLAccount.query(on: db, organizationID: organizationID).filter(\.$id == parentID).first() == nil {
            throw Abort(.badRequest, reason: "parentId must identify a GL account in this organization")
        }
    }

    static func checkUpdate(
        _ id: UUID, before: GLAccountSnapshot, after: GLAccountSnapshot, organizationID: UUID, on db: any Database
    ) async throws {
        try await db.requireSQL().raw("""
            SELECT id FROM gl_accounts WHERE id = \(bind: id) AND organization_id = \(bind: organizationID)
            FOR NO KEY UPDATE
            """).run()
        let account = try await require(id, organizationID: organizationID, on: db)
        try throwIfStale(before.code != after.code && account.code != before.code)
        try throwIfStale(before.name != after.name && account.name != before.name)
        try throwIfStale(before.active != after.active && account.active != before.active)
        try validate(code: after.code, name: after.name)
    }

    static func create(
        _ draft: GLAccountDraft, organizationID: UUID, actorID: UUID, on db: any Database
    ) async throws -> GLAccountDTO {
        let account = GLAccount(organizationID: organizationID, draft: draft, createdByID: actorID)
        try await conflictOnDuplicate(duplicateCode) { try await account.create(on: db) }
        return try GLAccountDTO(account)
    }

    static func update(
        _ id: UUID, before: GLAccountSnapshot, after: GLAccountSnapshot, organizationID: UUID, actorID: UUID, on db: any Database
    ) async throws -> GLAccountDTO {
        let account = try await require(id, organizationID: organizationID, on: db)
        if before.code != after.code { account.code = after.code }
        if before.name != after.name { account.name = after.name }
        if before.active != after.active { account.active = after.active }
        account.$updatedBy.id = actorID
        try await conflictOnDuplicate(duplicateCode) { try await account.update(on: db) }
        return try GLAccountDTO(account)
    }

    private static func validate(code: String, name: String) throws {
        guard code.utf8.count <= 255, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Abort(.badRequest, reason: "code must have 1 to 255 UTF-8 bytes and cannot be blank")
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Abort(.badRequest, reason: "name cannot be blank")
        }
    }
}
