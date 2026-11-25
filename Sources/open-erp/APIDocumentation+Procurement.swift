import Fluent
import Foundation
import VaporToOpenAPI

private extension PurchaseOrderLineDraft {
    static let example = Self(
        description: "Office chairs", itemType: .goods, glAccountId: LedgerExamples.id, matchBasis: .quantity,
        matchPolicy: .threeWay, unit: "each", quantity: "3", unitPrice: "0.335", tax: "0.1", freight: "0"
    )
}

extension PurchaseOrderCreateDTO: WithExample {
    static var example: Self {
        .init(vendorId: LedgerExamples.id, currency: "USD", issueDate: LedgerExamples.date, lines: [.example])
    }
}

extension PurchaseOrderDraftDTO: WithExample {
    static var example: Self {
        .init(draftId: LedgerExamples.id, edit: 1, currency: "USD", issueDate: LedgerExamples.date, lines: [.example])
    }
}

extension PurchaseOrder {
    static var example: PurchaseOrder {
        let order = PurchaseOrder()
        order.id = LedgerExamples.id
        order.organizationID = LedgerExamples.id
        order.companyID = LedgerExamples.id
        order.vendorID = LedgerExamples.id
        order.number = 1
        order.status = .open
        order.currency = "USD"
        order.revision = 1
        order.createdBy = LedgerExamples.id
        order.updatedBy = LedgerExamples.id
        return order
    }
}

extension PurchaseOrderRevisionDTO: WithExample {
    static var example: Self {
        let revision = try! PurchaseOrderRevision(
            order: .example, issueDate: LedgerExamples.date, expectedByDate: nil, actorID: LedgerExamples.id
        )
        revision.id = LedgerExamples.id
        let line = try! PurchaseOrderLineDraft.example.snapshot(number: 1, minorUnits: 2, draft: revision)
        line.lineID = LedgerExamples.id
        revision.status = .issued
        revision.baseRevision = nil
        revision.revision = 1
        revision.total = line.total
        revision.vendorVersionID = LedgerExamples.id
        revision.approvalRequestID = LedgerExamples.id
        revision.dutyEvidence = DutyEvidence(
            ruleVersion: 1, vendorWriters: [LedgerExamples.id], orderWriters: [LedgerExamples.id], approvers: [], skipped: [.poApprove], unknown: []
        )
        var dto = try! Self(revision)
        dto.lines = [PurchaseOrderLineDTO(line)]
        return dto
    }

    static var listExample: Page<Self> {
        var item = example
        item.lines = nil
        return Page(items: [item], metadata: LedgerExamples.page)
    }
}

extension PurchaseOrderDTO: WithExample {
    static var example: Self {
        var dto = try! Self(.example, revisions: [])
        dto.currentIssue = Issue(id: LedgerExamples.id, revision: 1, issueDate: LedgerExamples.date, total: "1.11")
        dto.draft = Draft(id: LedgerExamples.id, edit: 1, total: "1.11")
        return dto
    }

    static var listExample: Page<Self> { Page(items: [example], metadata: LedgerExamples.page) }
}
