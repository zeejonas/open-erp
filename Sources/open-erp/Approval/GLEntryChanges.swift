import Fluent
import SQLKit
import Vapor

enum GLEntryChanges {
    static func require(
        _ id: UUID, companyID: UUID, organizationID: UUID, lock: Bool = false, on db: any Database
    ) async throws -> GLEntry {
        if lock {
            try await db.requireSQL().raw("""
                SELECT id FROM gl_entries
                WHERE id = \(bind: id) AND company_id = \(bind: companyID) AND organization_id = \(bind: organizationID)
                FOR NO KEY UPDATE
                """).run()
        }
        guard let entry = try await GLEntry.query(on: db, organizationID: organizationID, companyID: companyID)
            .filter(\.$id == id).first()
        else { throw Abort(.notFound, reason: "Entry not found") }
        return entry
    }

    static func checkDraft(_ entry: GLEntry) throws {
        guard entry.status == .draft else { throw Abort(.conflict, reason: "Entry is already posted") }
    }

    static func checkCreator(_ entry: GLEntry, actorID: UUID) throws {
        guard entry.$createdBy.id == actorID else {
            throw Abort(.forbidden, reason: "Only the draft creator can replace or submit it")
        }
    }

    static func checkPost(
        _ id: UUID, companyID: UUID, organizationID: UUID, revision: Int, on db: any Database
    ) async throws {
        let entry = try await require(id, companyID: companyID, organizationID: organizationID, lock: true, on: db)
        try checkDraft(entry)
        guard entry.revision == revision else {
            throw Abort(.conflict, reason: "Entry revision changed after submission")
        }
        let problem = try await db.requireSQL().raw("""
            SELECT public.gl_posting_problem(entry) AS problem
            FROM public.gl_entries AS entry WHERE entry.id = \(bind: id)
            """).first(decodingColumn: "problem", as: String?.self)
        if let problem = problem ?? nil { throw Abort(.conflict, reason: problem) }
    }

    static func checkReverse(
        _ id: UUID, companyID: UUID, organizationID: UUID, date: CalendarDate, on db: any Database
    ) async throws {
        let original = try await require(id, companyID: companyID, organizationID: organizationID, lock: true, on: db)
        guard original.status == .posted, original.source == .manual else {
            throw Abort(.conflict, reason: "Only a posted manual entry can be reversed")
        }
        guard original.$reverses.id == nil else { throw Abort(.conflict, reason: "A reversal cannot be reversed") }
        guard date >= original.postingDate else {
            throw Abort(.conflict, reason: "Reversal date cannot precede the original posting date")
        }
        _ = try await Company.requireLedgerCompany(companyID, organizationID: organizationID, lock: true, on: db)
        if try await GLEntry.query(on: db, organizationID: organizationID, companyID: companyID)
            .filter(\.$reverses.$id == id).first() != nil {
            throw Abort(.conflict, reason: "Entry already has a reversal")
        }
        let problem = try await db.requireSQL().raw("""
            SELECT public.gl_period_problem(\(bind: companyID), \(bind: date)) AS problem
            """).first(decodingColumn: "problem", as: String?.self)
        if let problem = problem ?? nil { throw Abort(.conflict, reason: problem) }
    }

    static func totalDebits(_ entryID: UUID, on db: any Database) async throws -> Decimal {
        try await db.requireSQL().raw("""
            SELECT coalesce(sum(debit), 0) AS amount FROM public.gl_entry_lines WHERE entry_id = \(bind: entryID)
            """).first(decodingColumn: "amount", as: Decimal.self) ?? 0
    }

    static func post(
        _ id: UUID, companyID: UUID, organizationID: UUID, actorID: UUID, on db: any Database
    ) async throws {
        let entry = try await require(id, companyID: companyID, organizationID: organizationID, on: db)
        try checkCreator(entry, actorID: actorID)
        try await post(entry, actorID: actorID, on: db)
    }

    static func reverse(
        _ id: UUID, companyID: UUID, organizationID: UUID, date: CalendarDate, actorID: UUID, on db: any Database
    ) async throws {
        let original = try await require(id, companyID: companyID, organizationID: organizationID, on: db)
        let reversal = GLEntry(
            organizationID: organizationID, companyID: companyID, source: original.source,
            postingDate: date, currency: original.currency, description: original.description,
            reversesID: id, createdByID: actorID
        )
        try await conflictOnDuplicate("Entry already has a reversal") { try await reversal.create(on: db) }
        let reversalID = try reversal.requireID()
        let lines = try await GLEntryLine.query(on: db).filter(\.$entry.$id == id).sort(\.$lineNumber).all()
        try await lines.map { line in
            GLEntryLine(organizationID: organizationID, entryID: reversalID, lineNumber: line.lineNumber,
                glAccountID: line.$glAccount.id, description: line.description, debit: line.credit, credit: line.debit,
                createdByID: actorID)
        }.create(on: db)
        try await post(reversal, actorID: actorID, on: db)
    }

    private static func post(_ entry: GLEntry, actorID: UUID, on db: any Database) async throws {
        entry.status = .posted
        entry.$updatedBy.id = actorID
        try await entry.update(on: db)
    }
}
