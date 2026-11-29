import Fluent
import Vapor

final class Location: Model, @unchecked Sendable {
    static let schema = "locations"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization

    @Field(key: "code") var code: String
    @Field(key: "name") var name: String
    @OptionalParent(key: "parent_id") var parentLocation: Location?

    @Field(key: "line1") var line1: String
    @OptionalField(key: "line2") var line2: String?
    @Field(key: "city") var city: String
    @Field(key: "state") var state: String
    @Field(key: "zip") var zip: String
    @Field(key: "country") var country: String

    @OptionalParent(key: "created_by") var createdBy: User?
    @OptionalParent(key: "updated_by") var updatedBy: User?
    @OptionalParent(key: "deleted_by") var deletedBy: User?

    @Timestamp(key: "created_at", on: .create) var createdAt: Date?
    @Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
    @Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

    init() {}

    init(
        organizationID: UUID,
        code: String,
        name: String,
        parentLocationID: UUID? = nil,
        line1: String,
        line2: String? = nil,
        city: String,
        state: String,
        zip: String,
        country: String,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.code = code
        self.name = name
        self.$parentLocation.id = parentLocationID
        self.line1 = line1
        self.line2 = line2
        self.city = city
        self.state = state
        self.zip = zip
        self.country = country
        self.$createdBy.id = createdByID
    }
}
