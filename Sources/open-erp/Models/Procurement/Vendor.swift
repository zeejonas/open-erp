import Fluent
import Vapor

final class Vendor: Model, @unchecked Sendable {
    static let schema = "vendors"

    @ID(key: .id) var id: UUID?
    @Field(key: "organization_id") var organizationID: UUID
    @Field(key: "code") var code: String
    @Field(key: "legal_name") var legalName: String
    @OptionalField(key: "dba_name") var dbaName: String?
    @OptionalField(key: "tax_id") var taxId: String?
    @Field(key: "active") var active: Bool
    @Field(key: "allow_new_purchasing_txns") var allowNewPurchasingTxns: Bool
    @Field(key: "allow_new_bills") var allowNewBills: Bool
    @Field(key: "allow_new_payments") var allowNewPayments: Bool
    @Field(key: "revision") var revision: Int
    @Field(key: "created_by") var createdBy: UUID
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?

    init() {}

    init(organizationID: UUID, fields: VendorFields, actorID: UUID) {
        self.organizationID = organizationID
        self.createdBy = actorID
        self.revision = 1
        self.fields = fields
    }

    var fields: VendorFields {
        get {
            VendorFields(
                code: code,
                legalName: legalName,
                dbaName: dbaName,
                taxId: taxId,
                active: active,
                allowNewPurchasingTxns: allowNewPurchasingTxns,
                allowNewBills: allowNewBills,
                allowNewPayments: allowNewPayments
            )
        }
        set {
            code = newValue.code
            legalName = newValue.legalName
            dbaName = newValue.dbaName
            taxId = newValue.taxId
            active = newValue.active
            allowNewPurchasingTxns = newValue.allowNewPurchasingTxns
            allowNewBills = newValue.allowNewBills
            allowNewPayments = newValue.allowNewPayments
        }
    }

    static func scoped(_ organizationID: UUID, on db: any Database) -> QueryBuilder<Vendor> {
        query(on: db).filter(\.$organizationID == organizationID)
    }
}

final class VendorVersion: Model, @unchecked Sendable {
    static let schema = "vendor_versions"

    @ID(key: .id) var id: UUID?
    @Field(key: "organization_id") var organizationID: UUID
    @Field(key: "vendor_id") var vendorID: UUID
    @Field(key: "revision") var revision: Int
    @Field(key: "fields") var fields: VendorFields
    @Field(key: "field_writers") var fieldWriters: [String: UUID]
    @Field(key: "created_by") var createdBy: UUID
    @OptionalField(key: "approval_request_id") var approvalRequestID: UUID?
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?

    init() {}
}

/// The stable identity of a bank destination. Its details live in the immutable version it points to.
final class VendorBankAccount: Model, @unchecked Sendable {
    static let schema = "vendor_bank_accounts"

    @ID(key: .id) var id: UUID?
    @Field(key: "organization_id") var organizationID: UUID
    @Field(key: "vendor_id") var vendorID: UUID
    @Field(key: "version_id") var versionID: UUID
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?

    init() {}

    init(id: UUID, organizationID: UUID, vendorID: UUID, versionID: UUID) {
        self.id = id
        self.organizationID = organizationID
        self.vendorID = vendorID
        self.versionID = versionID
    }
}

final class VendorBankVersion: Model, @unchecked Sendable {
    static let schema = "vendor_bank_versions"

    @ID(key: .id) var id: UUID?
    @Field(key: "organization_id") var organizationID: UUID
    @Field(key: "vendor_id") var vendorID: UUID
    @Field(key: "account_id") var accountID: UUID
    @Field(key: "label") var label: String
    @Field(key: "method") var method: BankMethod
    @Field(key: "account_number") var accountNumber: String
    @Field(key: "routing_code") var routingCode: String
    @Field(key: "active") var active: Bool
    @Field(key: "created_by") var createdBy: UUID
    @OptionalField(key: "approval_request_id") var approvalRequestID: UUID?
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?

    init() {}

    init(accountID: UUID, vendor: Vendor, fields: VendorBankFields, actorID: UUID) throws {
        organizationID = vendor.organizationID
        vendorID = try vendor.requireID()
        self.accountID = accountID
        label = fields.label
        method = fields.method
        accountNumber = fields.accountNumber
        routingCode = fields.routingCode
        active = fields.active
        createdBy = actorID
    }

    var fields: VendorBankFields {
        .init(label: label, method: method, accountNumber: accountNumber, routingCode: routingCode, active: active)
    }

    /// The current version of each of the vendor's bank destinations.
    static func current(vendorID: UUID, organizationID: UUID, on db: any Database) -> QueryBuilder<VendorBankVersion> {
        query(on: db)
            .join(VendorBankAccount.self, on: \VendorBankVersion.$id == \VendorBankAccount.$versionID)
            .filter(\.$organizationID == organizationID)
            .filter(\.$vendorID == vendorID)
    }
}
