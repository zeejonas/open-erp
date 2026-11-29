import Fluent
import Foundation
import VaporToOpenAPI

// Reflect examples because CalendarDate's decoder rejects the generator's empty string.
enum LedgerExamples {
    static let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let date = CalendarDate("2026-01-01")!
    static let page = PageMetadata(page: 1, per: 25, total: 1)
}

extension FiscalPeriodDraft: WithExample {
    static var example: Self {
        .init(name: "January 2026", startDate: LedgerExamples.date, endDate: CalendarDate("2026-01-31")!)
    }
}

extension FiscalPeriodDTO: WithExample {
    static var example: Self {
        let period = FiscalPeriod(organizationID: LedgerExamples.id, companyID: LedgerExamples.id, draft: .example)
        period.id = LedgerExamples.id
        return try! Self(period)
    }
}

extension GLEntryDraft: WithExample {
    static var example: Self {
        .init(postingDate: LedgerExamples.date, currency: "USD", description: "Opening bank transfer", lines: [
            .init(accountId: LedgerExamples.id, debit: "25"),
            .init(accountId: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, credit: "25"),
        ])
    }
}

extension GLEntryDTO: WithExample {
    static var example: Self {
        let draft = GLEntryDraft.example
        let entry = GLEntry(organizationID: LedgerExamples.id, companyID: LedgerExamples.id, postingDate: draft.postingDate,
            currency: draft.currency, description: draft.description, createdByID: LedgerExamples.id)
        entry.id = LedgerExamples.id
        let lines = draft.lines.enumerated().map { index, line in
            GLEntryLineDTO(GLEntryLine(
                organizationID: LedgerExamples.id, entryID: LedgerExamples.id, lineNumber: index + 1, glAccountID: line.accountId,
                debit: line.debit == nil ? 0 : 25, credit: line.credit == nil ? 0 : 25
            ))
        }
        return try! Self(entry, lines: lines)
    }

    static var listExample: Page<Self> {
        var item = example
        item.lines = nil
        return Page(items: [item], metadata: LedgerExamples.page)
    }
}

extension GLEntryReversalDraft: WithExample {
    static var example: Self { .init(postingDate: LedgerExamples.date) }
}
