import Foundation

struct TransactionEvidence: Equatable, Sendable {
    var merchant = ""
    var notes = ""
    var relatedChoiceID: String?
    var cents: Int?
    var date: Date?
    var category: String?

    var meaning: String { [notes, merchant].filter { !$0.isEmpty }.joined(separator: ". ") }

    var bounded: Self {
        Self(merchant: SuggestionText.excerpt(merchant, limit: 100),
             notes: SuggestionText.bookends(notes, limit: 420),
             relatedChoiceID: relatedChoiceID.map { SuggestionText.excerpt($0, limit: 80) },
             cents: cents, date: date, category: category.map { SuggestionText.excerpt($0, limit: 80) })
    }
}

struct PastAssignment: Equatable, Sendable {
    let transactionID: UUID
    let choiceID: String
    let evidence: TransactionEvidence
}

struct VoteCount: Equatable, Codable, Sendable {
    let matches: Int
    let total: Int

    var share: Double { total > 0 ? Double(matches) / Double(total) : 0 }
    var supportsHistoryAlone: Bool { matches >= 2 && share >= 0.75 }
}

/// Exact merchant counts cover the entire eligible ledger. The Notes cohort is the nearest
/// six positive cosine neighbors. The six excerpts sent to the generator are a separate sample.
struct RetrievedHistory: Sendable {
    struct Neighbor {
        let assignment: PastAssignment
        let sameMerchant: Bool
        let noteSimilarity: Double
        let sameContext: Bool
        let amountDistance: Double
        let dateDistance: TimeInterval

        func precedes(_ other: Self) -> Bool {
            if noteSimilarity != other.noteSimilarity { return noteSimilarity > other.noteSimilarity }
            if sameMerchant != other.sameMerchant { return sameMerchant }
            if sameContext != other.sameContext { return sameContext }
            if amountDistance != other.amountDistance { return amountDistance < other.amountDistance }
            if dateDistance != other.dateDistance { return dateDistance < other.dateDistance }
            return assignment.transactionID.uuidString < other.assignment.transactionID.uuidString
        }
    }

    let examples: [PastAssignment]
    private let merchantCounts: [String: Int]
    private let merchantTotal: Int
    private let noteCounts: [String: Int]
    private let noteIDs: Set<UUID>
    private let noteWeights: [String: Double]
    private let totalNoteWeight: Double

    init(neighbors: [Neighbor]) {
        let ordered = neighbors.sorted { $0.precedes($1) }
        let merchant = ordered.filter(\.sameMerchant)
        let notes = ordered.filter { $0.noteSimilarity > 0 }.prefix(6)
        merchantTotal = merchant.count
        merchantCounts = Dictionary(grouping: merchant, by: { $0.assignment.choiceID }).mapValues(\.count)
        noteIDs = Set(notes.map { $0.assignment.transactionID })
        noteCounts = Dictionary(grouping: notes, by: { $0.assignment.choiceID }).mapValues(\.count)
        noteWeights = Dictionary(notes.map { ($0.assignment.choiceID, $0.noteSimilarity) }, uniquingKeysWith: +)
        totalNoteWeight = notes.reduce(0) { $0 + $1.noteSimilarity }

        // Reserve an example from each available source and include competing assignments
        // before filling the remaining places with repeated examples of the same choice.
        let pool = (Array(notes.prefix(1)) + Array(merchant.prefix(1)) + Array(notes) + merchant).map(\.assignment)
        var selected: [PastAssignment] = []
        var seenLabels: Set<String> = []
        for row in pool.prefix(2) where !selected.contains(where: { $0.transactionID == row.transactionID }) {
            selected.append(row)
            seenLabels.insert(row.choiceID)
        }
        for row in pool where selected.count < 6 && seenLabels.insert(row.choiceID).inserted {
            selected.append(row)
        }
        for row in pool where selected.count < 6 && !selected.contains(where: { $0.transactionID == row.transactionID }) {
            selected.append(row)
        }
        examples = selected
    }

    func merchantVotes(_ id: String) -> VoteCount { VoteCount(matches: merchantCounts[id, default: 0], total: merchantTotal) }
    func noteVotes(_ id: String) -> VoteCount { VoteCount(matches: noteCounts[id, default: 0], total: noteIDs.count) }
    func isNoteNeighbor(_ id: UUID) -> Bool { noteIDs.contains(id) }

    func relevance(_ id: String) -> Double {
        let available = (merchantTotal > 0 ? 1 : 0) + (totalNoteWeight > 0 ? 1 : 0)
        guard available > 0 else { return 0 }
        let notes = totalNoteWeight > 0 ? noteWeights[id, default: 0] / totalNoteWeight : 0
        return (merchantVotes(id).share + notes) / Double(available)
    }
}
