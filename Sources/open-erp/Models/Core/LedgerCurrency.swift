import Foundation

enum LedgerCurrency {
    private static let knownCodes = Set(Locale.Currency.isoCurrencies.map(\.identifier))

    static func isKnown(_ code: String) -> Bool {
        code.utf8.count == 3 && knownCodes.contains(code)
    }

    /// ISO 4217 List One minor units. Codes without an exception use two places.
    static func minorUnits(for code: String) -> Int {
        switch code {
        case "BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF",
             "UGX", "UYI", "VND", "VUV", "XAF", "XOF", "XPF": 0
        case "BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND": 3
        case "CLF", "UYW": 4
        default: 2
        }
    }
}
