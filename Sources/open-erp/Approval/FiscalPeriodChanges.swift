import Fluent
import SQLKit
import Vapor

struct FiscalPeriodCreation: Codable, Equatable, Sendable {
    var companyId: UUID
    var period: FiscalPeriodDraft
}

enum FiscalPeriodChanges {
    static func require(_ id: UUID, companyID: UUID, organizationID: UUID, on db: any Database) async throws -> FiscalPeriod {
        guard let period = try await FiscalPeriod.query(on: db, organizationID: organizationID, companyID: companyID)
            .filter(\.$id == id).first()
        else { throw Abort(.notFound) }
        return period
    }

    static func checkCreate(_ creation: FiscalPeriodCreation, organizationID: UUID, on db: any Database) async throws {
        let draft = creation.period
        guard draft.name.utf8.count <= 255, !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Abort(.badRequest, reason: "name must have 1 to 255 UTF-8 bytes and cannot be blank")
        }
        guard draft.startDate <= draft.endDate else {
            throw Abort(.badRequest, reason: "endDate must be on or after startDate")
        }
        _ = try await Company.requireLedgerCompany(creation.companyId, organizationID: organizationID, lock: true, on: db)
        let periods = FiscalPeriod.query(on: db, organizationID: organizationID, companyID: creation.companyId)
        if let latest = try await periods.sort(\.$endDate, .descending).first(), latest.endDate.next != draft.startDate {
            throw Abort(.conflict, reason: "startDate must be the day after the latest fiscal period ends")
        }
    }

    static func create(
        _ creation: FiscalPeriodCreation, organizationID: UUID, actorID: UUID, on db: any Database
    ) async throws -> FiscalPeriodDTO {
        let period = FiscalPeriod(organizationID: organizationID, companyID: creation.companyId, draft: creation.period, createdByID: actorID)
        try await conflictOnDuplicate("A fiscal period with this name already exists") { try await period.create(on: db) }
        return try FiscalPeriodDTO(period)
    }

    static func checkStatus(
        _ id: UUID, companyID: UUID, organizationID: UUID, target: FiscalPeriodStatus, on db: any Database
    ) async throws {
        try await db.requireSQL().raw("""
            SELECT id FROM fiscal_periods
            WHERE id = \(bind: id) AND company_id = \(bind: companyID) AND organization_id = \(bind: organizationID)
            FOR NO KEY UPDATE
            """).run()
        let period = try await require(id, companyID: companyID, organizationID: organizationID, on: db)
        guard period.status != target else {
            throw Abort(.conflict, reason: "Fiscal period is already \(target.rawValue)")
        }
    }

    static func setStatus(
        _ id: UUID, companyID: UUID, organizationID: UUID, target: FiscalPeriodStatus, actorID: UUID, on db: any Database
    ) async throws -> FiscalPeriodDTO {
        let period = try await require(id, companyID: companyID, organizationID: organizationID, on: db)
        period.status = target
        period.$updatedBy.id = actorID
        try await period.update(on: db)
        return try FiscalPeriodDTO(period)
    }
}

extension Company {
    static func requireLedgerCompany(
        _ id: UUID, organizationID: UUID, lock: Bool = false, on db: any Database
    ) async throws -> Company {
        if lock {
            try await db.requireSQL().raw("""
                SELECT id FROM companies
                WHERE id = \(bind: id) AND organization_id = \(bind: organizationID) AND deleted_at IS NULL
                FOR NO KEY UPDATE
                """).run()
        }
        guard let company = try await query(on: db, organizationID: organizationID).filter(\.$id == id).first() else {
            throw Abort(.notFound, reason: "Active company not found")
        }
        return company
    }
}
