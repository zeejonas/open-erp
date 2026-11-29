import Fluent
import Vapor

enum VendorChanges {
    static func require(_ id: UUID, organizationID: UUID, on db: any Database) async throws -> Vendor {
        guard let vendor = try await Vendor.scoped(organizationID, on: db).filter(\.$id == id).first() else {
            throw Abort(.notFound)
        }
        return vendor
    }

    static func currentVersion(of vendor: Vendor, on db: any Database) async throws -> VendorVersion {
        guard let version = try await VendorVersion.query(on: db)
            .filter(\.$organizationID == vendor.organizationID)
            .filter(\.$vendorID == vendor.requireID())
            .filter(\.$revision == vendor.revision)
            .first()
        else { throw Abort(.internalServerError, reason: "Vendor version unavailable") }
        return version
    }

    static func check(_ fields: VendorFields, vendorID: UUID?, organizationID: UUID, on db: any Database) async throws {
        guard !isBlank(fields.code), fields.code.utf8.count <= 255, !isBlank(fields.legalName) else {
            throw Abort(.badRequest, reason: "A code and legalName are required")
        }
        if let taxId = fields.taxId, isBlank(taxId) {
            throw Abort(.badRequest, reason: "taxId cannot be blank")
        }
        if let duplicate = try await Vendor.scoped(organizationID, on: db).filter(\.$code == fields.code).first(),
           duplicate.id != vendorID {
            throw Abort(.conflict, reason: "Vendor code already exists")
        }
    }

    static func checkUpdate(_ id: UUID, before: VendorFields, after: VendorFields, organizationID: UUID, on db: any Database) async throws {
        let vendor = try await require(id, organizationID: organizationID, on: db)
        let changed = after.changes(from: before)
        try throwIfStale(!vendor.fields.changes(from: before).isDisjoint(with: changed))
        try await check(vendor.fields.merging(after, changed: changed), vendorID: id, organizationID: organizationID, on: db)
    }

    static func create(_ fields: VendorFields, organizationID: UUID, actorID: UUID, on db: any Database) async throws -> VendorDTO {
        let vendor = Vendor(organizationID: organizationID, fields: fields, actorID: actorID)
        try await vendor.create(on: db)
        let writers = ["creator"] + ApprovalCatalog.fields(for: .vendorUpdate)
        try await recordVersion(of: vendor, writers: Dictionary(uniqueKeysWithValues: writers.map { ($0, actorID) }), actorID: actorID, on: db)
        return try VendorDTO(vendor)
    }

    static func update(_ id: UUID, before: VendorFields, after: VendorFields, organizationID: UUID, actorID: UUID, on db: any Database) async throws -> VendorDTO {
        let vendor = try await require(id, organizationID: organizationID, on: db)
        let changed = after.changes(from: before)
        if !changed.isEmpty {
            try await revise(vendor, changed: changed, actorID: actorID, on: db) {
                $0.fields = $0.fields.merging(after, changed: changed)
            }
        }
        return try VendorDTO(vendor)
    }

    /// Advances the vendor revision and records who last wrote each changed field.
    private static func revise(
        _ vendor: Vendor, changed: Set<String>, actorID: UUID, on db: any Database, edit: (Vendor) -> Void = { _ in }
    ) async throws {
        var writers = try await currentVersion(of: vendor, on: db).fieldWriters
        for field in changed { writers[field] = actorID }
        edit(vendor)
        vendor.revision += 1
        try await vendor.update(on: db)
        try await recordVersion(of: vendor, writers: writers, actorID: actorID, on: db)
    }

    private static func recordVersion(of vendor: Vendor, writers: [String: UUID], actorID: UUID, on db: any Database) async throws {
        let version = VendorVersion()
        version.organizationID = vendor.organizationID
        version.vendorID = try vendor.requireID()
        version.revision = vendor.revision
        version.fields = vendor.fields
        version.fieldWriters = writers
        version.createdBy = actorID
        try await version.create(on: db)
    }
}

extension VendorChanges {
    static func requireBank(_ id: UUID, vendorID: UUID, organizationID: UUID, on db: any Database) async throws -> VendorBankVersion {
        guard let version = try await VendorBankVersion.current(vendorID: vendorID, organizationID: organizationID, on: db)
            .filter(\.$accountID == id)
            .first()
        else { throw Abort(.notFound) }
        return version
    }

    static func checkBankCreate(_ fields: VendorBankFields, vendorID: UUID, organizationID: UUID, on db: any Database) async throws {
        _ = try await require(vendorID, organizationID: organizationID, on: db)
        try validate(fields)
    }

    static func checkBankUpdate(
        _ id: UUID, vendorID: UUID, before: VendorBankFields, after: VendorBankFields, organizationID: UUID, on db: any Database
    ) async throws {
        let current = try await requireBank(id, vendorID: vendorID, organizationID: organizationID, on: db)
        try throwIfStale(current.fields != before || !current.active)
        guard before != after else { throw Abort(.badRequest, reason: "The change must modify the bank account") }
        try validate(after)
    }

    static func createBank(
        _ fields: VendorBankFields, vendorID: UUID, organizationID: UUID, actorID: UUID, on db: any Database
    ) async throws -> VendorBankDTO {
        let vendor = try await require(vendorID, organizationID: organizationID, on: db)
        let version = try VendorBankVersion(accountID: UUID(), vendor: vendor, fields: fields, actorID: actorID)
        try await version.create(on: db)
        let account = VendorBankAccount(
            id: version.accountID, organizationID: organizationID, vendorID: vendorID, versionID: try version.requireID()
        )
        try await account.create(on: db)
        try await revise(vendor, bankID: version.accountID, changed: Set(ApprovalCatalog.fields(for: .vendorBankUpdate)), actorID: actorID, on: db)
        return try VendorBankDTO(version)
    }

    static func updateBank(
        _ id: UUID, vendorID: UUID, before: VendorBankFields, after: VendorBankFields, organizationID: UUID, actorID: UUID, on db: any Database
    ) async throws -> VendorBankDTO {
        let vendor = try await require(vendorID, organizationID: organizationID, on: db)
        guard let account = try await VendorBankAccount.query(on: db)
            .filter(\.$organizationID == organizationID).filter(\.$vendorID == vendorID).filter(\.$id == id)
            .first()
        else { throw Abort(.notFound) }
        let version = try VendorBankVersion(accountID: id, vendor: vendor, fields: after, actorID: actorID)
        try await version.create(on: db)
        account.versionID = try version.requireID()
        try await account.update(on: db)
        try await revise(vendor, bankID: id, changed: after.changes(from: before), actorID: actorID, on: db)
        return try VendorBankDTO(version)
    }

    private static func revise(_ vendor: Vendor, bankID: UUID, changed: Set<String>, actorID: UUID, on db: any Database) async throws {
        try await revise(vendor, changed: Set(changed.map { "bank.\(bankID).\($0)" }), actorID: actorID, on: db)
    }

    private static func validate(_ fields: VendorBankFields) throws {
        guard !isBlank(fields.label), fields.label.count <= 100, !isBlank(fields.routingCode),
              !fields.accountNumber.isEmpty, fields.accountNumber.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isLetter) })
        else {
            throw Abort(.badRequest, reason: "A label of up to 100 characters, a routingCode, and an alphanumeric accountNumber are required")
        }
    }

    private static func isBlank(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
