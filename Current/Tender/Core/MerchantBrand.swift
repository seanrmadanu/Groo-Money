import Foundation

enum MerchantBrand {
    private static let logoPattern = #"\Ahttps://plaid-(merchant|counterparty)-logos\.plaid\.com/[a-z0-9][a-z0-9_.-]{0,179}\.png\z"#

    static func key(_ name: String) -> String {
        name.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func logoURL(_ string: String?) -> URL? {
        guard let string, string.utf8.count <= 230,
              string.range(of: logoPattern, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return URL(string: string)
    }

    static func index(_ transactions: some Sequence<BankTransaction>) -> [String: URL] {
        var logos: [String: URL] = [:]
        var ambiguous = Set<String>()
        for transaction in transactions {
            guard let logo = transaction.logoURL else { continue }
            let merchant = key(transaction.merchant)
            guard !merchant.isEmpty, !ambiguous.contains(merchant) else { continue }
            if let previous = logos[merchant], previous != logo {
                ambiguous.insert(merchant)
                logos[merchant] = nil
            } else {
                logos[merchant] = logo
            }
        }
        return logos
    }
}
