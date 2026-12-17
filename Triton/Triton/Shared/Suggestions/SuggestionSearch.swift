import Foundation

struct SuggestionChoice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    var description = ""
    var symbol: String? = nil
    var aliases: [String] = []

    var document: String { description.isEmpty ? name : "\(name). \(description)" }
}

struct GroundedSuggestion: Identifiable, Equatable, Sendable {
    let choice: SuggestionChoice
    let reason: String
    var supportsAlternatives = true
    /// The ladder layer that produced this suggestion.
    var layer: SuggestionLayer = .onDeviceModel
    var id: String { choice.id }
}

struct SuggestionResults {
    let suggested: [GroundedSuggestion]
    let names: [SuggestionChoice]
}

/// One independent prediction task. A different picker supplies its own eligible choices,
/// historical assignment IDs, and draft fields, excluding the field being predicted.
struct SuggestionSearch: Equatable, Sendable {
    static let paymentAccountField = "payment account"
    static let merchantField = "merchant"
    static let transferEnvelopeField = "transfer envelope"

    let field: String
    let choices: [SuggestionChoice]
    var draft: TransactionEvidence
    let history: [PastAssignment]

    init(field: String, choices: [SuggestionChoice], draft: TransactionEvidence,
         history: [PastAssignment], excluding transactionID: UUID? = nil) {
        self.field = field
        self.choices = choices
        self.draft = draft
        let eligible = Set(choices.map(\.id))
        var seen: Set<UUID> = []
        self.history = history.filter {
            $0.transactionID != transactionID && eligible.contains($0.choiceID) && seen.insert($0.transactionID).inserted
        }
    }

    func results(matching text: String, currentID: String, generated: [GroundedSuggestion],
                 relatedMatches: [SuggestionChoice] = []) -> SuggestionResults {
        let limit = generated.first?.id == currentID ? 4 : 8
        let suggested = Array(generated.prefix(limit))
        let shown = Set(suggested.map(\.id))
        let names = nameMatches(text, excluding: shown)
        guard !relatedMatches.isEmpty else { return SuggestionResults(suggested: suggested, names: names) }
        var used = shown.union(names.map(\.id))
        return SuggestionResults(suggested: suggested, names: names + relatedMatches.filter { used.insert($0.id).inserted })
    }

    func merchantCompletions(matching text: String, generated: [GroundedSuggestion]) -> [SuggestionChoice] {
        let literal = SuggestionText.folded(text).isEmpty ? [] : nameMatches(text)
        guard !generated.isEmpty, literal.count < 8 else { return Array(literal.prefix(8)) }
        let namesByID = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0) })
        var seen = Set(literal.map(\.id))
        let contextual = generated.compactMap { suggestion -> SuggestionChoice? in
            guard seen.insert(suggestion.id).inserted else { return nil }
            return namesByID[suggestion.id]
        }
        return Array((literal + contextual).prefix(8))
    }

    func rankedMatches(_ text: String, semantic: [SuggestionChoice]) -> [SuggestionChoice] {
        let literal = nameMatches(text)
        let shown = Set(literal.map(\.id))
        return literal + semantic.filter { !shown.contains($0.id) }
    }

    private func nameMatches(_ text: String, excluding shown: Set<String> = []) -> [SuggestionChoice] {
        let query = SuggestionText.folded(text)
        var tiers = [[SuggestionChoice](), [], []]
        for choice in choices where !shown.contains(choice.id) {
            if query.isEmpty {
                tiers[0].append(choice)
                continue
            }
            let name = SuggestionText.folded(choice.name)
            if name == query { tiers[0].append(choice) }
            else if name.hasPrefix(query) { tiers[1].append(choice) }
            else if name.contains(query) { tiers[2].append(choice) }
        }
        return Array(tiers.joined())
    }
}

struct SuggestionRequest: Equatable, Sendable {
    let search: SuggestionSearch
    let query: String

    var merchantQuery: String? {
        let text = SuggestionText.bookends(query, limit: 180)
        return text.filter { $0.isLetter || $0.isNumber }.count >= 3 ? text : nil
    }

    var hasRetrievalEvidence: Bool {
        let draft = search.draft.bounded
        if search.field == SuggestionSearch.merchantField {
            return !draft.notes.isEmpty || merchantQuery != nil
        }
        return !draft.meaning.isEmpty ||
            (search.field == SuggestionSearch.transferEnvelopeField && !SuggestionText.folded(query).isEmpty)
    }
}
