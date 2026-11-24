import Accelerate
import Foundation

struct RetrievedSuggestions: Sendable {
    let field: String
    let query: String
    let draft: TransactionEvidence
    let choices: [SuggestionChoice]
    let history: RetrievedHistory
    let exampleLabels: [String]
}

enum SuggestionRetrieval {
    private struct ScoredChoice {
        let choice: SuggestionChoice
        let exact: Bool
        let literal: Bool
        let query: Double
        let combined: Double
    }

    /// Inputs are unit vectors, so their dot product is cosine similarity. Negative values
    /// contribute no evidence. Neither the dot product nor the blend is a confidence estimate.
    private static func similarity(_ lhs: [Float]?, _ rhs: [Float]?) -> Double {
        guard let lhs, let rhs, !lhs.isEmpty, lhs.count == rhs.count else { return 0 }
        return min(1, max(0, Double(vDSP.dot(lhs, rhs))))
    }

    static func retrieve(_ request: SuggestionRequest, vector: (String) -> [Float]?) throws -> RetrievedSuggestions? {
        guard request.hasRetrievalEvidence else { return nil }
        let draft = request.search.draft.bounded
        let searchText = SuggestionText.bookends(request.query, limit: 180)
        let notesVector = draft.notes.isEmpty ? nil : vector(draft.notes)
        if request.search.field == SuggestionSearch.merchantField {
            let queryVector = request.merchantQuery.flatMap(vector)
            let history = try comparableHistory(request.search.history, draft: draft) { prior in
                let notes = prior.notes.isEmpty ? nil : vector(prior.notes)
                let category = prior.category.flatMap(vector)
                return max(similarity(notesVector, notes), similarity(queryVector, notes),
                           similarity(notesVector, category), similarity(queryVector, category))
            }
            // Only merchants with a comparable purchase in the prompt can be suggested.
            var seen: Set<String> = []
            let ids = history.examples.map(\.choiceID).filter { seen.insert($0).inserted }
            let choicesByID = Dictionary(uniqueKeysWithValues: request.search.choices.map { ($0.id, $0) })
            let shortlist = ids.compactMap { choicesByID[$0] }
            return retrieved(request, query: searchText, draft: draft, choices: shortlist, history: history)
        }

        let query = SuggestionText.folded(searchText)
        let queryVector = query.isEmpty ? nil : vector(searchText)
        let meaningVector = draft.meaning == draft.notes ? notesVector : vector(draft.meaning)
        let history = try comparableHistory(request.search.history, draft: draft) { prior in
            notesVector != nil && !prior.notes.isEmpty ? similarity(notesVector, vector(prior.notes)) : 0
        }

        var scored: [ScoredChoice] = []
        for choice in request.search.choices {
            try Task.checkCancellation()
            let document = vector(SuggestionText.excerpt(choice.document, limit: 600))
            let name = SuggestionText.folded(choice.name)
            let exact = !query.isEmpty && name == query
            let literal = !query.isEmpty && name.contains(query)
            let typed = !query.isEmpty && name.hasPrefix(query) ? 1 : similarity(queryVector, document)
            let meaning = max(similarity(meaningVector, document), similarity(notesVector, document))
            let past = history.relevance(choice.id)
            let combined = query.isEmpty ? 0.60 * past + 0.40 * meaning : 0.50 * typed + 0.30 * past + 0.20 * meaning
            if exact || literal || combined > 0 {
                scored.append(ScoredChoice(choice: choice, exact: exact, literal: literal, query: typed, combined: combined))
            }
        }
        // Keep the typed intent in play even for frequent but unrelated past assignments.
        // This is a recall pool; the generator must still judge relevance and may abstain.
        if !query.isEmpty {
            let semantic = scored.filter { $0.query > 0 }.sorted {
                $0.query == $1.query ? $0.choice.id < $1.choice.id : $0.query > $1.query
            }
            let queryPool = Set(semantic.prefix(48).map { $0.choice.id })
            scored.removeAll { !$0.literal && !queryPool.contains($0.choice.id) }
        }
        scored.sort {
            if $0.exact != $1.exact { return $0.exact }
            if $0.combined != $1.combined { return $0.combined > $1.combined }
            return $0.choice.id < $1.choice.id
        }
        let shortlist = scored.prefix(12).map(\.choice)
        return retrieved(request, query: searchText, draft: draft, choices: shortlist, history: history)
    }

    private static func retrieved(_ request: SuggestionRequest, query: String, draft: TransactionEvidence,
                                  choices: [SuggestionChoice], history: RetrievedHistory) -> RetrievedSuggestions? {
        guard !choices.isEmpty else { return nil }
        let labels = Dictionary(uniqueKeysWithValues: request.search.choices.map { ($0.id, $0.name) })
        return RetrievedSuggestions(field: request.search.field, query: query, draft: draft, choices: choices,
                                    history: history, exampleLabels: history.examples.map { labels[$0.choiceID] ?? $0.choiceID })
    }

    private static func comparableHistory(_ assignments: [PastAssignment], draft: TransactionEvidence,
                                          noteSimilarity: (TransactionEvidence) -> Double) throws -> RetrievedHistory {
        let merchant = SuggestionText.merchantKey(draft.merchant)
        var neighbors: [RetrievedHistory.Neighbor] = []
        for assignment in assignments {
            try Task.checkCancellation()
            let prior = assignment.evidence.bounded
            let sameMerchant = !merchant.isEmpty && SuggestionText.merchantKey(prior.merchant) == merchant
            let notes = noteSimilarity(prior)
            guard sameMerchant || notes > 0 else { continue }
            let amountDistance: Double
            if let a = draft.cents, let b = prior.cents, min(a, b) > 0 {
                amountDistance = abs(log(Double(a) / Double(b)))
            } else {
                amountDistance = .infinity
            }
            let dateDistance = draft.date.flatMap { current in prior.date.map { abs(current.timeIntervalSince($0)) } }
            let sameFunding = draft.relatedChoiceID != nil && draft.relatedChoiceID == prior.relatedChoiceID
            let sameCategory = draft.category != nil && draft.category == prior.category
            neighbors.append(.init(assignment: assignment, sameMerchant: sameMerchant, noteSimilarity: notes,
                                   sameContext: sameFunding || sameCategory,
                                   amountDistance: amountDistance, dateDistance: dateDistance ?? .infinity))
        }
        return RetrievedHistory(neighbors: neighbors)
    }
}
