@testable import open_erp
import Fluent
import Foundation
import SQLKit
import Testing

extension OpenERPTests {
    @Test(arguments: ["2026-02-30", "2026-1-31", "2026-01-31T00:00:00Z", "1500-02-29", "0000-01-01"])
    func rejectsMalformedDates(value: String) throws {
        let json = try JSONEncoder().encode(value)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(CalendarDate.self, from: json) }
    }

    @Test
    func currencyCodesAndMinorUnits() {
        #expect(LedgerCurrency.isKnown("EUR"))
        #expect(!LedgerCurrency.isKnown("usd"))
        #expect(!LedgerCurrency.isKnown("ZZZ"))
        #expect(LedgerCurrency.minorUnits(for: "EUR") == 2)
        #expect(LedgerCurrency.minorUnits(for: "JPY") == 0)
        #expect(LedgerCurrency.minorUnits(for: "KWD") == 3)
        #expect(LedgerCurrency.minorUnits(for: "CLF") == 4)
    }

    @Test
    func calendarDateRoundTripsAndFiltersInEverySessionTimeZone() async throws {
        try await withApp(serving: false) { app in
            let date = try #require(CalendarDate("2026-01-31"))
            for zone in ["UTC", "America/Los_Angeles", "Pacific/Auckland"] {
                try await app.db.transaction { db in
                    let sql = try db.requireSQL()
                    try await sql.raw("SELECT set_config('TimeZone', \(bind: zone), true)").run()
                    try await sql.raw("""
                        CREATE TEMP TABLE ledger_date_probe (day date NOT NULL) ON COMMIT DROP
                        """).run()
                    try await sql.insert(into: "ledger_date_probe").columns("day").values(date).run()
                    let row = try #require(try await sql.raw("""
                        SELECT day, day::text AS date_text FROM ledger_date_probe WHERE day = \(bind: date)
                        """).first())
                    #expect(try row.decode(column: "day", as: CalendarDate.self) == date)
                    #expect(try row.decode(column: "date_text", as: String.self) == "2026-01-31")
                    #expect(try JSONEncoder().encode(date) == Data(#""2026-01-31""#.utf8))
                }
            }
        }
    }
}
