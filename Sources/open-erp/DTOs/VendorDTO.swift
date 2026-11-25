import Fluent
import Vapor

struct VendorFields: Content, Equatable {
    var code: String
    var legalName: String
    var dbaName: String?
    var taxId: String?
    var active: Bool
    var allowNewPurchasingTxns: Bool
    var allowNewBills: Bool
    var allowNewPayments: Bool

    func changes(from other: Self) -> Set<String> {
        differing([
            "code": code != other.code,
            "legalName": legalName != other.legalName,
            "dbaName": dbaName != other.dbaName,
            "taxId": taxId != other.taxId,
            "active": active != other.active,
            "allowNewPurchasingTxns": allowNewPurchasingTxns != other.allowNewPurchasingTxns,
            "allowNewBills": allowNewBills != other.allowNewBills,
            "allowNewPayments": allowNewPayments != other.allowNewPayments,
        ])
    }

    func merging(_ after: Self, changed: Set<String>) -> Self {
        var result = self
        if changed.contains("code") { result.code = after.code }
        if changed.contains("legalName") { result.legalName = after.legalName }
        if changed.contains("dbaName") { result.dbaName = after.dbaName }
        if changed.contains("taxId") { result.taxId = after.taxId }
        if changed.contains("active") { result.active = after.active }
        if changed.contains("allowNewPurchasingTxns") { result.allowNewPurchasingTxns = after.allowNewPurchasingTxns }
        if changed.contains("allowNewBills") { result.allowNewBills = after.allowNewBills }
        if changed.contains("allowNewPayments") { result.allowNewPayments = after.allowNewPayments }
        return result
    }
}

struct VendorCreateDTO: Content {
    var code: String
    var legalName: String
    var dbaName: String?
    var taxId: String?
    var active: Bool?
    var allowNewPurchasingTxns: Bool?
    var allowNewBills: Bool?
    var allowNewPayments: Bool?

    var fields: VendorFields {
        .init(
            code: code,
            legalName: legalName,
            dbaName: dbaName,
            taxId: taxId,
            active: active ?? true,
            allowNewPurchasingTxns: allowNewPurchasingTxns ?? true,
            allowNewBills: allowNewBills ?? true,
            allowNewPayments: allowNewPayments ?? true
        )
    }
}

struct VendorPatchDTO: Content {
    private(set) var clearsDBAName = false
    private(set) var clearsTaxId = false
    enum CodingKeys: String, CodingKey {
        case code, legalName, dbaName, taxId, active, allowNewPurchasingTxns, allowNewBills, allowNewPayments
    }
    var code: String?
    var legalName: String?
    var dbaName: String?
    var taxId: String?
    var active: Bool?
    var allowNewPurchasingTxns: Bool?
    var allowNewBills: Bool?
    var allowNewPayments: Bool?
}

extension VendorPatchDTO {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        code = try values.decodeIfPresent(String.self, forKey: .code)
        legalName = try values.decodeIfPresent(String.self, forKey: .legalName)
        dbaName = try values.decodeIfPresent(String.self, forKey: .dbaName)
        taxId = try values.decodeIfPresent(String.self, forKey: .taxId)
        active = try values.decodeIfPresent(Bool.self, forKey: .active)
        allowNewPurchasingTxns = try values.decodeIfPresent(Bool.self, forKey: .allowNewPurchasingTxns)
        allowNewBills = try values.decodeIfPresent(Bool.self, forKey: .allowNewBills)
        allowNewPayments = try values.decodeIfPresent(Bool.self, forKey: .allowNewPayments)
        clearsDBAName = values.contains(.dbaName) && dbaName == nil
        clearsTaxId = values.contains(.taxId) && taxId == nil
    }

    // A missing nullable field preserves its value. JSON null explicitly removes it.
    func applying(to fields: VendorFields) -> VendorFields {
        VendorFields(
            code: code ?? fields.code,
            legalName: legalName ?? fields.legalName,
            dbaName: clearsDBAName ? nil : dbaName ?? fields.dbaName,
            taxId: clearsTaxId ? nil : taxId ?? fields.taxId,
            active: active ?? fields.active,
            allowNewPurchasingTxns: allowNewPurchasingTxns ?? fields.allowNewPurchasingTxns,
            allowNewBills: allowNewBills ?? fields.allowNewBills,
            allowNewPayments: allowNewPayments ?? fields.allowNewPayments
        )
    }
}

struct VendorDTO: Content {
    var id: UUID
    var organizationId: UUID
    var revision: Int
    var code: String
    var legalName: String
    var dbaName: String?
    var taxId: String?
    var active: Bool
    var allowNewPurchasingTxns: Bool
    var allowNewBills: Bool
    var allowNewPayments: Bool
    var createdAt: Date?
    var updatedAt: Date?

    init(_ vendor: Vendor) throws {
        id = try vendor.requireID()
        organizationId = vendor.organizationID
        revision = vendor.revision
        code = vendor.code
        legalName = vendor.legalName
        dbaName = vendor.dbaName
        taxId = vendor.taxId
        active = vendor.active
        allowNewPurchasingTxns = vendor.allowNewPurchasingTxns
        allowNewBills = vendor.allowNewBills
        allowNewPayments = vendor.allowNewPayments
        createdAt = vendor.createdAt
        updatedAt = vendor.updatedAt
    }
}

enum BankMethod: String, Content, CaseIterable { case ach, wire }

struct VendorBankFields: Content, Equatable {
    var label: String
    var method: BankMethod
    var accountNumber: String
    var routingCode: String
    var active: Bool

    func changes(from other: Self) -> Set<String> {
        differing([
            "label": label != other.label,
            "method": method != other.method,
            "accountNumber": accountNumber != other.accountNumber,
            "routingCode": routingCode != other.routingCode,
            "active": active != other.active,
        ])
    }
}

struct VendorBankCreateDTO: Content {
    var label: String
    var method: BankMethod
    var accountNumber: String
    var routingCode: String

    var fields: VendorBankFields {
        .init(label: label, method: method, accountNumber: accountNumber, routingCode: routingCode, active: true)
    }
}

struct VendorBankPatchDTO: Content {
    var expectedVersionId: UUID
    var label: String?
    var method: BankMethod?
    var accountNumber: String?
    var routingCode: String?
    /// Send false to retire the account. A retired account cannot change again.
    var active: Bool?

    func applying(to fields: VendorBankFields) -> VendorBankFields {
        VendorBankFields(
            label: label ?? fields.label,
            method: method ?? fields.method,
            accountNumber: accountNumber ?? fields.accountNumber,
            routingCode: routingCode ?? fields.routingCode,
            active: active ?? fields.active
        )
    }
}

struct VendorBankDTO: Content, Equatable {
    var id: UUID
    var versionId: UUID
    var label: String
    var method: BankMethod
    var accountNumber: String
    var routingCode: String
    var active: Bool

    init(_ version: VendorBankVersion) throws {
        id = version.accountID
        versionId = try version.requireID()
        label = version.label
        method = version.method
        accountNumber = version.accountNumber
        routingCode = version.routingCode
        active = version.active
    }
}
