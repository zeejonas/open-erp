@testable import open_erp
import Fluent
import SQLKit
import Testing
import Vapor

extension OpenERPTests {
    @Test
    func accountTypeControlAndTenantAreProtected() async throws {
        try await withApp(serving: false) { app in
            let first = try await createOrganization(on: app.db, code: "FIRST", name: "First").requireID()
            let second = try await createOrganization(on: app.db, code: "SECOND", name: "Second").requireID()
            let account = GLAccount(organizationID: first, draft: .init(code: "1000", name: "Cash", type: .asset, isControl: false))
            try await account.create(on: app.db)
            let id = try account.requireID()
            let sql = try app.db.requireSQL()
            await #expect(throws: (any Error).self) {
                try await sql.raw("UPDATE gl_accounts SET type = 'equity' WHERE id = \(bind: id)").run()
            }
            await #expect(throws: (any Error).self) {
                try await sql.raw("UPDATE gl_accounts SET is_control = true WHERE id = \(bind: id)").run()
            }
            await #expect(throws: (any Error).self) {
                try await sql.raw("DELETE FROM gl_accounts WHERE id = \(bind: id)").run()
            }
            let foreignChild = GLAccount(organizationID: second, draft: .init(
                code: "1000", name: "Child", type: .asset, parentId: id, isControl: false
            ))
            await #expect(throws: (any Error).self) {
                try await foreignChild.create(on: app.db)
            }
        }
    }
}
