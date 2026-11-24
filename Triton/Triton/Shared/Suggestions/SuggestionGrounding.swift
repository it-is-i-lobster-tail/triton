import Foundation

/// Local IDs are valid for one prompt only. The language model never receives ledger UUIDs,
/// the current selection, an action that changes the ledger, or an unbounded transcript.
struct CitedChoice: Sendable {
    let choice: String
    let evidence: [String]
    let quote: String
}

struct SuggestionGrounding: Sendable {
    struct PurchaseText: Encodable, Sendable {
        let merchant: String
        let notes: String
        let category: String?
        let relatedChoice: String?
        let cents: Int?
        let day: String?

        init(_ evidence: TransactionEvidence, limit: Int) {
            merchant = SuggestionText.excerpt(evidence.merchant, limit: min(100, limit))
            notes = SuggestionText.bookends(evidence.notes, limit: limit)
            category = evidence.category.map { SuggestionText.excerpt($0, limit: 80) }
            relatedChoice = evidence.relatedChoiceID.map { SuggestionText.excerpt($0, limit: 48) }
            cents = evidence.cents
            day = evidence.date.map { String($0.ISO8601Format().prefix(10)) }
        }
    }

    struct Candidate: Encodable, Sendable {
        let id: String
        let name: String
        let meaning: String
        let sameMerchant: VoteCount
        let nearestNotes: VoteCount
        let supportedPrefix: String?
    }

    struct Example: Encodable, Sendable {
        let id: String
        let assignedLabel: String
        let assignedCandidate: String?
        let inNearestNotes: Bool
        let purchase: PurchaseText
    }

    struct Input: Encodable, Sendable {
        let field: String
        let search: String
        let purchase: PurchaseText
        let candidates: [Candidate]
        let examples: [Example]
    }

    let input: Input
    let references: [String]
    private let retrieval: RetrievedSuggestions

    init(_ retrieval: RetrievedSuggestions, compact: Bool = false) {
        self.retrieval = retrieval
        let draft = PurchaseText(retrieval.draft, limit: compact ? 160 : 420)
        let query = SuggestionText.folded(retrieval.query)
        let merchantKey = SuggestionText.merchantKey(retrieval.draft.merchant)
        let examplesInPrompt = retrieval.history.examples.prefix(compact ? 3 : 6)
        let candidates = retrieval.choices.enumerated().map { index, choice in
            let hasMatchingExample = examplesInPrompt.contains {
                $0.choiceID == choice.id && !merchantKey.isEmpty &&
                    SuggestionText.merchantKey($0.evidence.merchant) == merchantKey
            }
            let supported = !query.isEmpty && SuggestionText.folded(choice.name).hasPrefix(query) && hasMatchingExample
            return Candidate(id: "C\(index + 1)", name: SuggestionText.excerpt(choice.name, limit: 90),
                      meaning: SuggestionText.excerpt(choice.description, limit: compact ? 65 : 160),
                      sameMerchant: retrieval.history.merchantVotes(choice.id),
                      nearestNotes: retrieval.history.noteVotes(choice.id), supportedPrefix: supported ? "P\(index + 1)" : nil)
        }
        let examples = retrieval.history.examples.prefix(compact ? 3 : 6).enumerated().map { index, row in
            Example(id: "H\(index + 1)", assignedLabel: SuggestionText.excerpt(retrieval.exampleLabels[index], limit: 90),
                    assignedCandidate: retrieval.choices.firstIndex { $0.id == row.choiceID }.map { candidates[$0].id },
                    inNearestNotes: retrieval.history.isNoteNeighbor(row.transactionID),
                    purchase: PurchaseText(row.evidence, limit: compact ? 45 : 110))
        }
        input = Input(field: retrieval.field, search: retrieval.query, purchase: draft,
                      candidates: candidates, examples: examples)
        if retrieval.field == SuggestionSearch.merchantField {
            references = examples.map(\.id)
            return
        }
        var refs = examples.map(\.id) + candidates.compactMap(\.supportedPrefix)
        if !draft.notes.isEmpty { refs.append("N") }
        if !draft.merchant.isEmpty { refs.append("M") }
        if !retrieval.query.isEmpty { refs.append("Q") }
        if candidates.contains(where: { $0.sameMerchant.supportsHistoryAlone }) { refs.append("HM") }
        if candidates.contains(where: { $0.nearestNotes.supportsHistoryAlone }) { refs.append("HN") }
        references = refs
    }

    func accepted(_ output: [CitedChoice]) -> [GroundedSuggestion] {
        var seen: Set<String> = []
        var suggestions: [GroundedSuggestion] = []
        for pick in output {
            guard let index = input.candidates.firstIndex(where: { $0.id == pick.choice }),
                  let reason = reason(for: pick, at: index),
                  seen.insert(pick.choice).inserted else { continue }
            suggestions.append(GroundedSuggestion(choice: retrieval.choices[index], reason: reason))
            if suggestions.count == 8 { break }
        }
        return suggestions
    }

    private func reason(for pick: CitedChoice, at index: Int) -> String? {
        let refs = Set(pick.evidence)
        let candidate = input.candidates[index]
        let predictingMerchant = input.field == SuggestionSearch.merchantField
        if !predictingMerchant, let prefix = candidate.supportedPrefix, !refs.isEmpty, pick.quote.isEmpty {
            let merchantKey = SuggestionText.merchantKey(retrieval.draft.merchant)
            let matchingExamples = input.examples.indices.filter {
                input.examples[$0].assignedCandidate == candidate.id &&
                    SuggestionText.merchantKey(retrieval.history.examples[$0].evidence.merchant) == merchantKey
            }
            let verified = Set(matchingExamples.map { input.examples[$0].id } + [prefix, "Q"])
            if refs.isSubset(of: verified) {
                return "“\(input.search)” matches \(candidate.name), which you previously chose at “\(input.purchase.merchant)”."
            }
        }
        guard !refs.isEmpty, refs.isSubset(of: references), !refs.contains(where: { $0.hasPrefix("P") }),
              predictingMerchant || input.search.isEmpty || refs.contains("Q") else { return nil }
        let choice = retrieval.choices[index]
        let citedExamples = input.examples.indices.filter { refs.contains(input.examples[$0].id) }
        guard citedExamples.allSatisfy({ retrieval.history.examples[$0].choiceID == choice.id }) else { return nil }

        if predictingMerchant {
            guard pick.quote.isEmpty, citedExamples.contains(where: { input.examples[$0].inNearestNotes }) else { return nil }
            return "Similar past purchase at \(choice.name)."
        }

        let merchantHistory = candidate.sameMerchant.supportsHistoryAlone
        // Positive cosine neighbors always exist for many notes. For a Notes-only historical
        // claim, the model must also identify two actual, agreeing examples of the same purpose.
        let agreeingNotes = citedExamples.filter { retrieval.history.isNoteNeighbor(retrieval.history.examples[$0].transactionID) }
        let notesHistory = candidate.nearestNotes.supportsHistoryAlone && agreeingNotes.count >= 2
        if refs.contains("HM") && !merchantHistory { return nil }
        if refs.contains("HN") && !notesHistory { return nil }

        let notes = refs.contains("N")
        let merchant = refs.contains("M")
        guard !(notes && merchant) else { return nil }
        if notes || merchant {
            let source = notes ? input.purchase.notes : input.purchase.merchant
            let quote = pick.quote.trimmingCharacters(in: .whitespacesAndNewlines)
            guard quote.utf8.count <= 180, !quote.contains(SuggestionText.omission),
                  quote.contains(where: { $0.isLetter || $0.isNumber }),
                  let range = source.range(of: quote, options: .literal) else { return nil }
            let excerpt = String(source[range])
            if input.field == SuggestionSearch.paymentAccountField {
                let name = SuggestionText.folded(choice.name)
                guard notes, !name.isEmpty, SuggestionText.folded(excerpt).contains(name),
                      input.candidates.filter({ SuggestionText.folded($0.name) == name }).count == 1 else { return nil }
            }
            let detail = notes ? "Your note mentions “\(excerpt)”." : "The merchant name includes “\(excerpt)”."
            return candidate.meaning.isEmpty ? detail : detail + " " + choice.description
        }
        guard pick.quote.isEmpty else { return nil }

        // An example can only claim its own cohort's count. Counts cover all members,
        // including opposing labels and rows that did not fit in the prompt.
        let examples = citedExamples.map { retrieval.history.examples[$0] }
        let sameMerchant = examples.contains {
            SuggestionText.merchantKey($0.evidence.merchant) == SuggestionText.merchantKey(retrieval.draft.merchant)
        }
        if refs.contains("HM") || (sameMerchant && merchantHistory) {
            let votes = candidate.sameMerchant
            return "You chose \(choice.name) for \(votes.matches) of \(votes.total) purchases at “\(input.purchase.merchant)”."
        }
        if refs.contains("HN") || (notesHistory && examples.contains { retrieval.history.isNoteNeighbor($0.transactionID) }) {
            let votes = candidate.nearestNotes
            return "You chose \(choice.name) for \(votes.matches) of the \(votes.total) past purchases retrieved by similar Notes."
        }
        if refs.contains("Q"), let i = citedExamples.first {
            return "You previously chose \(choice.name) for “\(input.examples[i].purchase.merchant)”. Your search is “\(input.search)”."
        }
        return nil
    }
}
