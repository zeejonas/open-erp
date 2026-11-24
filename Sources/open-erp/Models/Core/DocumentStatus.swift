/// Lifecycle shared by documents that post to the ledger. A posted document is corrected by voiding or reversing it, never by editing it.
enum DocumentStatus: String, Codable, CaseIterable, Sendable {
    case draft
    case posted
    case voided
}
