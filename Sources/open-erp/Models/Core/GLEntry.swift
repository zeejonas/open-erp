import Fluent
import Vapor

/// A journal entry for one company. Its lines must balance before it is posted.
final class GLEntry: Model, @unchecked Sendable {
    static let schema = "gl_entries"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "company_id") var company: Company
    @Parent(key: "journal_id") var journal: GLJournal

    @Field(key: "number") var number: String
    @Field(key: "posting_date") var postingDate: Date
    @OptionalField(key: "description") var description: String?
    @Field(key: "status") var status: DocumentStatus

    /// The entry this one reverses, if any.
    @OptionalParent(key: "reverses_id") var reverses: GLEntry?

    @Children(for: \.$entry)
    var lines: [GLEntryLine]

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
        journalID: UUID,
        number: String,
        postingDate: Date,
        description: String? = nil,
        status: DocumentStatus = .draft,
        reversesID: UUID? = nil,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$company.id = companyID
        self.$journal.id = journalID
        self.number = number
        self.postingDate = postingDate
        self.description = description
        self.status = status
        self.$reverses.id = reversesID
        self.$createdBy.id = createdByID
    }
}
