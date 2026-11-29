import Fluent
import Vapor

/// A fixed asset owned by one company.
final class Asset: Model, @unchecked Sendable {
    static let schema = "assets"

    @ID(custom: .id, generatedBy: .database)
    var id: UUID?

    @Parent(key: "organization_id") var organization: Organization
    @Parent(key: "company_id") var company: Company

    @Field(key: "code") var code: String
    @Field(key: "name") var name: String

    @Field(key: "acquisition_date") var acquisitionDate: Date
    @Field(key: "acquisition_cost") var acquisitionCost: Decimal

    @OptionalParent(key: "department_id") var department: Department?
    @OptionalParent(key: "location_id") var location: Location?
    @OptionalParent(key: "project_id") var project: Project?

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
        code: String,
        name: String,
        acquisitionDate: Date,
        acquisitionCost: Decimal,
        departmentID: UUID? = nil,
        locationID: UUID? = nil,
        projectID: UUID? = nil,
        createdByID: UUID? = nil
    ) {
        self.$organization.id = organizationID
        self.$company.id = companyID
        self.code = code
        self.name = name
        self.acquisitionDate = acquisitionDate
        self.acquisitionCost = acquisitionCost
        self.$department.id = departmentID
        self.$location.id = locationID
        self.$project.id = projectID
        self.$createdBy.id = createdByID
    }
}
