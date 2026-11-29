import Fluent
import Vapor

enum GLEntryStatus: String, Codable, CaseIterable, Sendable {
    case draft
    case posted
}

enum GLEntrySource: String, Codable, CaseIterable, Sendable {
    case manual
}

/// A journal entry for one company. Its lines must balance before it is posted.
final class GLEntry: Model, @unchecked Sendable {
    static let schema = "gl_entries"

    @ID(custom: .id, generatedBy: .database) var id: UUID?
    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "company_id") var company: Company

    @OptionalField(key: "number") var number: Int64?
    @Field(key: "source") var source: GLEntrySource
    @Field(key: "posting_date") var postingDate: CalendarDate
    @Field(key: "currency") var currency: String
    @OptionalField(key: "description") var description: String?
    @Field(key: "status") var status: GLEntryStatus
    @Field(key: "revision") var revision: Int
    @OptionalField(key: "posted_at") var postedAt: Date?

    @OptionalParent(key: "reverses_id") var reverses: GLEntry?
    @Children(for: \.$entry) var lines: [GLEntryLine]

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(
        organizationID: UUID,
        companyID: UUID,
        source: GLEntrySource = .manual,
        postingDate: CalendarDate,
        currency: String,
        description: String? = nil,
        reversesID: UUID? = nil,
        createdByID: UUID? = nil
    ) {
        $organization.id = organizationID
        $company.id = companyID
        self.source = source
        self.postingDate = postingDate
        self.currency = currency
        self.description = description
        status = .draft
        revision = 1
        $reverses.id = reversesID
        $createdBy.id = createdByID
    }

    static func query(on db: any Database, organizationID: UUID, companyID: UUID) -> QueryBuilder<GLEntry> {
        query(on: db).filter(\.$organization.$id == organizationID).filter(\.$company.$id == companyID)
    }
}
