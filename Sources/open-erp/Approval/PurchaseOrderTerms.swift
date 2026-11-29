import Fluent
import Vapor

extension PurchaseOrderTerms {
    /// Validates the terms and builds their snapshot lines, adding a stable line for each new item.
    func makeLines(for draft: PurchaseOrderRevision, order: PurchaseOrder, on db: any Database) async throws -> [PurchaseOrderRevisionLine] {
        guard currency == order.currency else {
            throw Abort(.badRequest, reason: "currency must match the company base currency")
        }
        if let expectedByDate, expectedByDate < issueDate {
            throw Abort(.badRequest, reason: "expectedByDate cannot be before issueDate")
        }
        guard (1...200).contains(lines.count) else {
            throw Abort(.badRequest, reason: "lines must contain 1 to 200 items")
        }
        let accountIDs = Set(lines.map(\.glAccountId))
        let accounts = try await GLAccount.query(on: db, organizationID: order.organizationID)
            .filter(\.$id ~~ Array(accountIDs)).filter(\.$active == true).count()
        guard accounts == accountIDs.count else {
            throw Abort(.badRequest, reason: "All glAccountId values must identify active GL accounts in this organization")
        }
        let existing = lines.compactMap(\.id)
        let known = try await existing.isEmpty ? 0 : PurchaseOrderLine.query(on: db)
            .filter(\.$organizationID == order.organizationID).filter(\.$purchaseOrderID == order.requireID())
            .filter(\.$id ~~ existing).count()
        guard Set(existing).count == existing.count, known == existing.count else {
            throw Abort(.badRequest, reason: "Each line id must identify a different line of this order")
        }

        let minorUnits = LedgerCurrency.minorUnits(for: currency)
        let snapshots = try lines.enumerated().map { index, line in
            try line.snapshot(number: index + 1, minorUnits: minorUnits, draft: draft)
        }
        guard snapshots.reduce(Decimal(0), { $0 + $1.total }) < PurchaseOrderLineDraft.amountLimit else {
            throw Abort(.badRequest, reason: "The order total is too large")
        }
        for (line, snapshot) in zip(lines, snapshots) where line.id == nil {
            let added = try PurchaseOrderLine(order: order)
            try await added.create(on: db)
            snapshot.lineID = try added.requireID()
        }
        return snapshots
    }
}

extension PurchaseOrderLineDraft {
    /// The range a transition amount can express.
    static let amountLimit = Decimal(sign: .plus, exponent: 15, significand: 1)

    func snapshot(number: Int, minorUnits: Int, draft: PurchaseOrderRevision) throws -> PurchaseOrderRevisionLine {
        func invalid(_ field: String, _ problem: String) -> Abort {
            Abort(.badRequest, reason: "Line \(number) \(field) \(problem)")
        }
        func amount(_ text: String, _ field: String, places: Int) throws -> Decimal {
            guard let value = Decimal(amount: text), value.rounded(to: places) == value else {
                throw invalid(field, "must be a decimal string of at most 15 digits with at most \(places) decimal places")
            }
            return value
        }
        func positive(_ text: String?, _ field: String, places: Int) throws -> Decimal {
            guard let text else { throw invalid(field, "is required") }
            let value = try amount(text, field, places: places)
            guard value > 0 else { throw invalid(field, "must be positive") }
            return value
        }
        func requireAbsent(_ text: String?, _ field: String) throws {
            guard text == nil else { throw invalid(field, "does not apply to \(matchBasis.rawValue) matching") }
        }

        guard !description.isBlank else { throw invalid("description", "cannot be blank") }
        let line = PurchaseOrderRevisionLine()
        line.organizationID = draft.organizationID
        line.purchaseOrderID = draft.purchaseOrderID
        line.revisionID = try draft.requireID()
        if let id { line.lineID = id }
        line.lineNumber = number
        line.lineDescription = description
        line.itemType = itemType
        line.glAccountID = glAccountId
        line.matchBasis = matchBasis
        line.matchPolicy = matchPolicy ?? .threeWay
        line.manufacturer = manufacturer
        line.partNumber = partNumber
        line.vendorSKU = vendorSku
        line.tax = try amount(tax ?? "0", "tax", places: minorUnits)
        line.freight = try amount(freight ?? "0", "freight", places: minorUnits)

        let net: Decimal
        switch matchBasis {
        case .quantity:
            guard let unit, !unit.isBlank else { throw invalid("unit", "is required") }
            let quantity = try positive(quantity, "quantity", places: 4)
            let unitPrice = try positive(unitPrice, "unitPrice", places: 4)
            try requireAbsent(fee, "fee")
            line.unit = unit
            line.quantity = quantity
            line.unitPrice = unitPrice
            net = (quantity * unitPrice).rounded(to: minorUnits)
        case .amount:
            guard itemType == .services else { throw invalid("matchBasis", "must be quantity for goods") }
            try requireAbsent(unit, "unit")
            try requireAbsent(quantity, "quantity")
            try requireAbsent(unitPrice, "unitPrice")
            let fee = try positive(fee, "fee", places: minorUnits)
            line.fee = fee
            net = fee
        }
        line.total = net + line.tax + line.freight
        guard line.total < Self.amountLimit else { throw invalid("total", "is too large") }
        return line
    }
}

extension Decimal {
    /// Ties round up, which is away from zero for the nonnegative amounts used here.
    func rounded(to places: Int) -> Decimal {
        var value = self, result = Decimal()
        NSDecimalRound(&result, &value, places, .plain)
        return result
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
