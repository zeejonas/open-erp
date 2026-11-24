@testable import open_erp
import Fluent
import FluentPostgresDriver
import SQLKit
import Testing
import Vapor

extension OpenERPTests {
    @Test
    func tenantKeysAndLineChecks() async throws {
        try await withApp(serving: false) { app in
            let db = app.db, sql = try app.db.requireSQL()
            let ledger = try await DatabaseLedger(db)
            let other = try await DatabaseLedger(db, name: "OTHER")
            let company = try await createCompany(db, ledger.organizationID, "SECOND")
            let entry = try await ledger.entry(on: db, debit: nil)
            let entryID = try entry.requireID()
            let foreignEntry = try await other.entry(on: db, debit: nil).requireID()
            for (debit, credit) in [("0", "0"), ("1", "1"), ("-1", "0"), ("0", "-1"), ("NaN", "0")] {
                try await expectDatabaseRefusal(db, "check constraint", lineInsert(
                    ledger.organizationID, entryID, ledger.accountID, 1, debit, credit
                ))
            }
            try await expectDatabaseRefusal(db, "foreign key", lineInsert(
                ledger.organizationID, entryID, other.accountID, 1, "1", "0"
            ))
            try await expectDatabaseRefusal(db, "foreign key", lineInsert(
                ledger.organizationID, foreignEntry, ledger.accountID, 1, "1", "0"
            ))
            try await expectDatabaseRefusal(db, "foreign key", """
                UPDATE gl_entries SET company_id = \(bind: other.companyID) WHERE id = \(bind: entryID)
                """)
            let periodID = ledger.periodID
            try await expectDatabaseRefusal(db, "append-only", """
                UPDATE fiscal_periods SET company_id = \(bind: company) WHERE id = \(bind: periodID)
                """)
            for field in ["start_date", "end_date"] {
                try await expectDatabaseRefusal(db, "append-only", """
                    UPDATE fiscal_periods SET \(ident: field) = DATE '2026-01-10' WHERE id = \(bind: periodID)
                    """)
            }
            try await expectDatabaseRefusal(db, "cannot be deleted", "DELETE FROM fiscal_periods WHERE id = \(bind: periodID)")
            let original = try await ledger.entry(on: db).requireID()
            try await sql.raw(postStatement(original)).run()
            let reversal = try await ledger.entry(on: db, debit: nil, reversesID: original)
            try await expectDatabaseRefusal(db, "duplicate key", """
                UPDATE gl_entries SET reverses_id = \(bind: original) WHERE id = \(bind: entryID)
                """)
            try await reversal.delete(on: db)
            try await sql.raw("UPDATE gl_entries SET reverses_id = \(bind: original) WHERE id = \(bind: entryID)").run()
        }
    }

    @Test
    func databaseRefusesInvalidPostingAndAllPostedMutations() async throws {
        try await withApp(serving: false) { app in
            let db = app.db, runtime = try runtimeDatabase(app)
            let ledger = try await DatabaseLedger(db)
            let sql = try db.requireSQL()
            let empty = try await ledger.entry(on: db, debit: nil).requireID()
            let wrongDate = try await ledger.entry(on: db, date: "2026-02-01").requireID()
            let wrongCurrency = try await ledger.entry(on: db, currency: "EUR").requireID()
            let imbalance = try await ledger.entry(on: db, debit: Decimal(string: "1.0001"), credit: 1).requireID()
            let deleted = try await ledger.entry(on: db)
            let deletedID = try deleted.requireID()
            try await deleted.delete(on: db)
            let ineligible = try await ledger.entry(on: db).requireID()
            for (id, reason) in [
                (empty, "no lines"), (wrongDate, "No fiscal period"), (wrongCurrency, "base currency"),
                (imbalance, "do not balance"), (deletedID, "deleted entry"),
            ] {
                for writer in [db, runtime] {
                    try await expectDatabaseRefusal(writer, reason, postStatement(id))
                }
            }
            let periodID = ledger.periodID, accountID = ledger.accountID, companyID = ledger.companyID
            try await sql.raw("UPDATE fiscal_periods SET status = 'closed' WHERE id = \(bind: periodID)").run()
            try await expectDatabaseRefusal(runtime, "closed fiscal period", postStatement(ineligible))
            try await sql.raw("UPDATE fiscal_periods SET status = 'open' WHERE id = \(bind: periodID)").run()
            try await sql.raw("UPDATE gl_accounts SET active = false WHERE id = \(bind: accountID)").run()
            try await expectDatabaseRefusal(runtime, "inactive account", postStatement(ineligible))
            try await sql.raw("UPDATE gl_accounts SET active = true WHERE id = \(bind: accountID)").run()
            let control = try await ledger.account(on: db, code: "AP", isControl: true)
            try await sql.raw("UPDATE gl_entry_lines SET gl_account_id = \(bind: control) WHERE entry_id = \(bind: ineligible)").run()
            try await expectDatabaseRefusal(runtime, "control account", postStatement(ineligible))
            try await sql.raw("UPDATE gl_entry_lines SET gl_account_id = \(bind: accountID) WHERE entry_id = \(bind: ineligible)").run()
            try await sql.raw("UPDATE companies SET deleted_at = now() WHERE id = \(bind: companyID)").run()
            try await expectDatabaseRefusal(runtime, "deleted or missing company", postStatement(ineligible))
            try await sql.raw("UPDATE companies SET deleted_at = NULL WHERE id = \(bind: companyID)").run()

            let org = ledger.organizationID
            try await expectDatabaseRefusal(runtime, "inserted as drafts", """
                INSERT INTO gl_entries (organization_id, company_id, source, posting_date, currency, status, revision, created_at, updated_at)
                VALUES (\(bind: org), \(bind: companyID), 'manual', DATE '2026-01-10', 'USD', 'posted', 1, now(), now())
                """)
            try await runtime.auditedTransaction(AuditContext(actorType: .system)) { db in
                try await db.requireSQL().raw(postStatement(ineligible)).run()
            }
            let posted = try #require(try await GLEntry.find(ineligible, on: db))
            #expect(posted.status == .posted)
            #expect(posted.number == 1)
            #expect(posted.postedAt != nil)
            for writer in [db, runtime] {
                for statement: SQLQueryString in [
                    "UPDATE gl_entries SET description = 'edited' WHERE id = \(bind: ineligible)",
                    "UPDATE gl_entries SET deleted_at = now() WHERE id = \(bind: ineligible)",
                    "UPDATE gl_entries SET status = 'draft' WHERE id = \(bind: ineligible)",
                    "DELETE FROM gl_entries WHERE id = \(bind: ineligible)",
                ] {
                    try await expectDatabaseRefusal(writer, "Posted entries are immutable", statement)
                }
                for statement: SQLQueryString in [
                    lineInsert(org, ineligible, accountID, 3, "1", "0"),
                    "UPDATE gl_entry_lines SET debit = 2 WHERE entry_id = \(bind: ineligible) AND debit > 0",
                    "DELETE FROM gl_entry_lines WHERE entry_id = \(bind: ineligible)",
                ] {
                    try await expectDatabaseRefusal(writer, "active drafts", statement)
                }
                for statement: SQLQueryString in [
                    "UPDATE gl_entry_lines SET entry_id = \(bind: empty) WHERE entry_id = \(bind: ineligible)",
                    "UPDATE gl_entry_lines SET entry_id = \(bind: ineligible) WHERE entry_id = \(bind: imbalance)",
                ] {
                    try await expectDatabaseRefusal(writer, "cannot move", statement)
                }
            }
            for statement: SQLQueryString in ["TRUNCATE gl_entries, gl_entry_lines", "TRUNCATE gl_entry_lines"] {
                try await expectDatabaseRefusal(db, "cannot be truncated", statement)
                try await expectDatabaseRefusal(runtime, "permission denied", statement)
            }
        }
    }

    @Test
    func reversalMustMirrorPostedOriginalIncludingDescriptions() async throws {
        try await withApp(serving: false) { app in
            let db = app.db, sql = try app.db.requireSQL()
            let ledger = try await DatabaseLedger(db)
            let original = try await ledger.entry(on: db).requireID()
            try await sql.raw(postStatement(original)).run()
            let other = try await createCompany(db, ledger.organizationID, "OTHER")
            let otherEntry = GLEntry(
                organizationID: ledger.organizationID, companyID: other,
                postingDate: try #require(CalendarDate("2026-01-12")), currency: "USD", reversesID: original
            )
            await #expect(throws: PSQLError.self) { try await otherEntry.create(on: db) }

            let nonMirror = try await ledger.entry(on: db, reversesID: original)
            try await expectDatabaseRefusal(db, "must mirror", postStatement(nonMirror.requireID()))
            try await nonMirror.delete(on: db)
            let early = try await ledger.entry(on: db, date: "2026-01-09", reversesID: original, mirrored: true)
            try await expectDatabaseRefusal(db, "cannot precede", postStatement(early.requireID()))
            try await early.delete(on: db)
            let reversal = try await ledger.entry(on: db, reversesID: original, mirrored: true).requireID()
            let account = ledger.accountID
            try await sql.raw("UPDATE gl_accounts SET active = false WHERE id = \(bind: account)").run()
            try await sql.raw(postStatement(reversal)).run()
            let nested = try await ledger.entry(on: db, reversesID: reversal).requireID()
            try await expectDatabaseRefusal(db, "posted original", postStatement(nested))
            #expect(try await GLEntry.find(reversal, on: db)?.number == 2)
        }
    }

    @Test
    func postingSerializesWithLineChangesAndPeriodClose() async throws {
        try await withApp(serving: false) { app in
            let db = app.db
            let ledger = try await DatabaseLedger(db)
            let postFirst = try await ledger.entry(on: db).requireID()
            let lineFirst = try await ledger.entry(on: db).requireID()
            let oldSnapshot = try await ledger.entry(on: db).requireID()
            let closeFirst = try await ledger.entry(on: db).requireID()
            func extraLine(_ id: UUID) -> SQLQueryString {
                lineInsert(ledger.organizationID, id, ledger.accountID, 3, "1", "0")
            }
            let losingLine = try await race(db, first: postStatement(postFirst), second: extraLine(postFirst))
            #expect(losingLine?.serverInfo?[.message]?.contains("active drafts") == true)
            let losingPost = try await race(db, first: extraLine(lineFirst), second: postStatement(lineFirst))
            #expect(losingPost?.serverInfo?[.message]?.contains("do not balance") == true)
            let snapshot = try await race(db, first: extraLine(oldSnapshot), second: postStatement(oldSnapshot), repeatableRead: true)
            #expect(snapshot?.serverInfo?[.sqlState] == "40001")
            let period = ledger.periodID
            let closedPeriod: SQLQueryString = "UPDATE fiscal_periods SET status = 'closed' WHERE id = \(bind: period)"
            let losingCutoff = try await race(db, first: closedPeriod, second: postStatement(closeFirst))
            #expect(losingCutoff?.serverInfo?[.message]?.contains("closed fiscal period") == true)
            #expect(try await GLEntry.find(postFirst, on: db)?.status == .posted)
            for id in [lineFirst, oldSnapshot, closeFirst] {
                #expect(try await GLEntry.find(id, on: db)?.status == .draft)
            }
        }
    }

    @Test
    func postingNumbersAreGaplessAcrossConcurrentRollbacks() async throws {
        try await withApp(serving: false) { app in
            let db = app.db
            let ledger = try await DatabaseLedger(db)
            let other = try await DatabaseLedger(db, name: "OTHER")
            var drafts: [UUID] = []
            for _ in 0..<24 { drafts.append(try await ledger.entry(on: db).requireID()) }
            let otherID = try await other.entry(on: db).requireID()
            try await withThrowingTaskGroup(of: Void.self) { group in
                for (index, id) in drafts.enumerated() {
                    group.addTask {
                        do {
                            try await db.transaction { db in
                                try await db.requireSQL().raw(postStatement(id)).run()
                                if index.isMultiple(of: 3) { throw TestRollback.intentional }
                            }
                        } catch TestRollback.intentional {}
                    }
                }
                group.addTask { try await db.requireSQL().raw(postStatement(otherID)).run() }
                try await group.waitForAll()
            }
            let posted = try await GLEntry.query(on: db, organizationID: ledger.organizationID, companyID: ledger.companyID)
                .filter(\.$status == .posted).sort(\.$number).all()
            #expect(posted.compactMap(\.number) == Array(1...16).map(Int64.init))
            #expect(try await GLEntry.find(otherID, on: db)?.number == 1)
        }
    }

}

private struct DatabaseLedger: Sendable {
    let organizationID: UUID
    let companyID: UUID
    let accountID: UUID
    let periodID: UUID

    init(_ db: any Database, name: String = "LEDGER") async throws {
        let org = try await createOrganization(on: db, code: name, name: name).requireID()
        let company = try await createCompany(db, org, "MAIN")
        let account = GLAccount(organizationID: org, draft: .init(code: "1000", name: "Cash", type: .asset, isControl: false))
        try await account.create(on: db)
        let period = FiscalPeriod(organizationID: org, companyID: company, draft: try periodDraft("January", "2026-01-01", "2026-01-31"))
        try await period.create(on: db)
        organizationID = org
        companyID = company
        accountID = try account.requireID()
        periodID = try period.requireID()
    }

    func account(on db: any Database, code: String, isControl: Bool = false) async throws -> UUID {
        let account = GLAccount(organizationID: organizationID, draft: .init(code: code, name: code, type: .asset, isControl: isControl))
        try await account.create(on: db)
        return try account.requireID()
    }

    func entry(
        on db: any Database, date: String = "2026-01-10", currency: String = "USD", debit: Decimal? = 1, credit: Decimal = 1,
        reversesID: UUID? = nil, mirrored: Bool = false
    ) async throws -> GLEntry {
        let entry = GLEntry(organizationID: organizationID, companyID: companyID,
                           postingDate: try #require(CalendarDate(date)), currency: currency, reversesID: reversesID)
        try await entry.create(on: db)
        if let debit {
            let id = try entry.requireID()
            try await GLEntryLine(organizationID: organizationID, entryID: id, lineNumber: 1, glAccountID: accountID,
                description: "First", debit: mirrored ? 0 : debit, credit: mirrored ? credit : 0).create(on: db)
            try await GLEntryLine(organizationID: organizationID, entryID: id, lineNumber: 2, glAccountID: accountID,
                description: "Second", debit: mirrored ? debit : 0, credit: mirrored ? 0 : credit).create(on: db)
        }
        return entry
    }
}

private func lineInsert(_ organizationID: UUID, _ entryID: UUID, _ accountID: UUID, _ number: Int, _ debit: String, _ credit: String) -> SQLQueryString {
    """
    INSERT INTO gl_entry_lines (organization_id, entry_id, gl_account_id, line_number, debit, credit, created_at, updated_at)
    VALUES (\(bind: organizationID), \(bind: entryID), \(bind: accountID), \(bind: number),
        \(bind: debit)::numeric, \(bind: credit)::numeric, now(), now())
    """
}

private func postStatement(_ id: UUID) -> SQLQueryString {
    "UPDATE gl_entries SET status = 'posted' WHERE id = \(bind: id)"
}

private func expectDatabaseRefusal(
    _ db: any Database, _ reason: String, _ statement: SQLQueryString, sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    let error = await #expect(throws: PSQLError.self, sourceLocation: sourceLocation) {
        try await db.auditedTransaction(AuditContext(actorType: .system)) { db in
            try await db.requireSQL().raw(statement).run()
        }
    }
    let message = error?.serverInfo?[.message] ?? ""
    #expect(message.contains(reason), "PostgreSQL replied: \(message)", sourceLocation: sourceLocation)
}


private enum TestRollback: Error { case intentional }

/// Wait until the second connection is blocked on the first before committing the first.
private func race(
    _ db: any Database, first: SQLQueryString, second: SQLQueryString, repeatableRead: Bool = false
) async throws -> PSQLError? {
    let contender = try await db.transaction { transaction in
        let sql = try transaction.requireSQL()
        try await sql.raw(first).run()
        let (pids, sendPID) = AsyncStream<Int>.makeStream()
        let task = Task {
            defer { sendPID.finish() }
            do {
                try await db.transaction { db in
                    let other = try db.requireSQL()
                    if repeatableRead { try await other.raw("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ").run() }
                    try await other.raw("SET LOCAL statement_timeout = '10s'").run()
                    let pid = try #require(try await other.raw("SELECT pg_backend_pid() AS pid").first(decodingColumn: "pid", as: Int.self))
                    sendPID.yield(pid)
                    try await other.raw(second).run()
                }
                return nil as PSQLError?
            } catch let error as PSQLError {
                return error
            }
        }
        var pidsIterator = pids.makeAsyncIterator()
        let pid = try #require(await pidsIterator.next())
        for _ in 0..<200 {
            let blocked = try await sql.raw("""
                SELECT pg_backend_pid() = ANY(pg_blocking_pids(\(bind: pid)::int)) AS blocked
                """).first(decodingColumn: "blocked", as: Bool.self)
            if blocked == true { return task }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("The second database session did not wait for the first")
        return task
    }
    return try await contender.value
}
