import Fluent
import Vapor

final class Project: Model, @unchecked Sendable {
    static let schema = "projects"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization

    @Field(key: "code") var code: String
    @Field(key: "name") var name: String

    @OptionalField(key: "start_date") var startDate: Date?
    @OptionalField(key: "end_date") var endDate: Date?

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(organizationID: UUID, code: String, name: String, startDate: Date? = nil, endDate: Date? = nil, createdByID: UUID? = nil) {
        self.$organization.id = organizationID
        self.code = code
        self.name = name
        self.startDate = startDate
        self.endDate = endDate
        self.$createdBy.id = createdByID
    }
}
