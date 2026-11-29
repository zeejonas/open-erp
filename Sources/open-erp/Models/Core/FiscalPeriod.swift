import Fluent
import Vapor

enum FiscalPeriodStatus: String, Codable, CaseIterable, Sendable {
    case open
    case closed
}

final class FiscalPeriod: Model, @unchecked Sendable {
    static let schema = "fiscal_periods"

    @ID(custom: .id, generatedBy: .database) var id: UUID?
    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "company_id") var company: Company
    @Field(key: "name") var name: String
    @Field(key: "start_date") var startDate: CalendarDate
    @Field(key: "end_date") var endDate: CalendarDate
    @Field(key: "status") var status: FiscalPeriodStatus

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?

    init() {}

    init(organizationID: UUID, companyID: UUID, draft: FiscalPeriodDraft, createdByID: UUID? = nil) {
        $organization.id = organizationID
        $company.id = companyID
        name = draft.name
        startDate = draft.startDate
        endDate = draft.endDate
        status = .open
        $createdBy.id = createdByID
    }

    static func query(on db: any Database, organizationID: UUID, companyID: UUID) -> QueryBuilder<FiscalPeriod> {
        query(on: db).filter(\.$organization.$id == organizationID).filter(\.$company.$id == companyID)
    }
}

struct FiscalPeriodDraft: Content, Equatable {
    var name: String
    var startDate: CalendarDate
    var endDate: CalendarDate
}
