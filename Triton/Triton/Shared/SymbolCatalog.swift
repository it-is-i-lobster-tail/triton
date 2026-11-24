import CryptoKit
import Foundation

struct CatalogSymbol: Decodable {
    let name: String
    let symbol: String
    let description: String
    let topic: String
    let aliases: [String]?
}

enum SymbolCatalog {
    private struct Catalog {
        let choices: [SuggestionChoice]
        let byID: [String: SuggestionChoice]
        let symbols: [String: String]
        let topics: [String: String]
        let digest: String
    }

    private static let catalog: Catalog = {
        guard let url = Bundle.main.url(forResource: "SymbolCatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([CatalogSymbol].self, from: data) else {
            assertionFailure("Missing or unreadable symbol catalog")
            return Catalog(choices: [], byID: [:], symbols: [:], topics: [:], digest: "")
        }
        let symbols = Dictionary(uniqueKeysWithValues: entries.map { (SuggestionText.folded($0.name), $0.symbol) })
        let choices = entries.map {
            SuggestionChoice(id: SuggestionText.folded($0.name), name: $0.name, description: $0.description, aliases: $0.aliases ?? [])
        }
        return Catalog(choices: choices, byID: Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0) }),
                       symbols: symbols, topics: Dictionary(uniqueKeysWithValues: zip(choices.map(\.id), entries.map(\.topic))),
                       digest: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }()

    // Only these bundled documents may be written to the vector cache.
    static var publicChoices: [SuggestionChoice] { catalog.choices }
    static var topicsByID: [String: String] { catalog.topics }
    static var catalogDigest: String { catalog.digest }

    static func symbol(forCategory category: String) -> String {
        if let symbol = catalog.symbols[SuggestionText.folded(category)] { return symbol }
        return switch category.lowercased() {
        case "bakery": "birthday.cake"
        case "books": "book"
        case "coffee": "cup.and.saucer"
        case "entertainment": "ticket"
        case "groceries": "basket"
        case "rent": "house"
        case "restaurant": "fork.knife"
        case "shopping": "bag"
        case "utilities": "bolt"
        default: "tag"
        }
    }

    static func categorySearch(for draft: TransactionEvidence, purchases: [Purchase],
                               current: String?, excluding transactionID: UUID?) -> SuggestionSearch {
        let defaults = ["Coffee", "Restaurant", "Groceries", "Rent", "Shopping", "Other"]
        let names = Set(purchases.map(\.category) + defaults + [current].compactMap { $0 }).sorted()
        var seen: Set<String> = []
        var choices: [SuggestionChoice] = []
        for name in names {
            let id = SuggestionText.folded(name)
            if seen.insert(id).inserted {
                choices.append(SuggestionChoice(id: id, name: name, description: catalog.byID[id]?.description ?? "",
                                                aliases: catalog.byID[id]?.aliases ?? []))
            }
        }
        choices.append(contentsOf: catalog.choices.filter { !seen.contains($0.id) })
        let history = purchases.map { purchase in
            PastAssignment(transactionID: purchase.id, choiceID: SuggestionText.folded(purchase.category),
                           evidence: TransactionEvidence(merchant: purchase.merchant, notes: purchase.notesText,
                                                         relatedChoiceID: purchase.pocket.rawValue,
                                                         cents: purchase.cents, date: purchase.date))
        }
        return SuggestionSearch(field: "purchase category", choices: choices, draft: draft,
                                history: history, excluding: transactionID)
    }
}
