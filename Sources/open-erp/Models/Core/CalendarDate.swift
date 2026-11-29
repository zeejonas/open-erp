import FluentPostgresDriver
import Foundation
import NIOCore
import VaporToOpenAPI

/// A day with no time or zone: `YYYY-MM-DD` in JSON and `date` in PostgreSQL.
/// PostgresNIO binds a plain `Date` as `timestamptz`, which PostgreSQL casts to a day in the session's time zone.
struct CalendarDate: Codable, Comparable, Sendable, PostgresNonThrowingEncodable, PostgresDecodable, OpenAPIType {
    /// Midnight UTC, as PostgresNIO decodes a `date`.
    private let date: Date

    private static let secondsPerDay: TimeInterval = 86_400
    private static let postgresEpoch = Date(timeIntervalSince1970: 946_684_800) // 2000-01-01
    private static let style = Date.ISO8601FormatStyle().year().month().day()

    /// Foundation rolls impossible days over, so the result must format back to the input.
    /// It also reads early dates as Julian, unlike PostgreSQL, so years before 1900 are refused.
    init?(_ value: String) {
        guard let date = try? Self.style.parse(value), Self.style.format(date) == value, value >= "1900" else { return nil }
        self.date = date
    }

    private init(date: Date) {
        self.date = date
    }

    var next: Self { Self(date: date + Self.secondsPerDay) }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.date < rhs.date }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let date = Self(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a valid calendar date (YYYY-MM-DD)")
        }
        self = date
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Self.style.format(date))
    }

    static var openAPISchema: SchemaObject { .string(format: "date") }
    static let psqlType: PostgresDataType = .date
    static let psqlFormat: PostgresFormat = .binary

    func encode(into buffer: inout ByteBuffer, context: PostgresEncodingContext<some PostgresJSONEncoder>) {
        buffer.writeInteger(Int32(date.timeIntervalSince(Self.postgresEpoch) / Self.secondsPerDay))
    }

    init(
        from buffer: inout ByteBuffer,
        type: PostgresDataType,
        format: PostgresFormat,
        context: PostgresDecodingContext<some PostgresJSONDecoder>
    ) throws {
        guard type == .date else { throw PostgresDecodingError.Code.typeMismatch }
        date = try Date(from: &buffer, type: type, format: format, context: context)
    }
}
