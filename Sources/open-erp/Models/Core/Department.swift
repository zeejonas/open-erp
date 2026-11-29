import Fluent
import Vapor

final class Department: Model, @unchecked Sendable {
    static let schema = "departments"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization

    @Field(key: "code") var code: String
    @Field(key: "name") var name: String
    @OptionalParent(key: "parent_id") var parentDepartment: Department?

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(organizationID: UUID, code: String, name: String, parentDepartmentID: UUID? = nil, createdByID: UUID? = nil) {
        self.$organization.id = organizationID
        self.code = code
        self.name = name
        self.$parentDepartment.id = parentDepartmentID
        self.$createdBy.id = createdByID
    }
}
