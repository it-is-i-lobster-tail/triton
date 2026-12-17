import Foundation

/// A transaction field that a layer of the intelligence ladder can fill in.
enum SuggestionField: String, CaseIterable, Codable, Sendable {
    case envelope, category, merchant, account
}

/// The rungs of the intelligence ladder, cheapest and most explainable first.
enum SuggestionLayer: String, CaseIterable, Codable, Comparable, Sendable {
    case manual, rule, pattern, embedding, onDeviceModel

    private var rank: Int { Self.allCases.firstIndex(of: self)! }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }

    /// Only deterministic layers may write a field without a tap. The model and
    /// embeddings always wait for the person to accept.
    var mayAutofill: Bool { self == .rule || self == .pattern }
}

/// Raw scores (cosine similarity, vote shares) are not calibrated probabilities,
/// so each layer maps its own evidence to one of three buckets.
enum SuggestionConfidence: Int, Codable, Comparable, Sendable {
    case possible, likely, certain

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One layer's answer to "what should this field be?".
struct Suggestion: Equatable, Sendable {
    let field: SuggestionField
    /// An envelope ID, a category name, a merchant name or an account UUID string.
    let value: String
    let confidence: SuggestionConfidence
    let source: SuggestionLayer
    /// Shown to the person, such as "Rule: Shell → Gas".
    let reason: String
    var evidence: [UUID] = []
}

/// A layer that can answer for some fields. Returning nil means the layer abstains,
/// which is always preferable to a guess.
protocol SuggestionProvider {
    var layer: SuggestionLayer { get }
    func suggest(_ field: SuggestionField, for draft: TransactionEvidence) -> Suggestion?
}

/// Asks the layers cheapest first and stops at the first confident answer.
struct SuggestionCascade {
    let providers: [any SuggestionProvider]
    /// Patterns fill fields only when the household turns this on.
    var patternsAutofill = false

    init(_ providers: [any SuggestionProvider], patternsAutofill: Bool = false) {
        self.providers = providers.sorted { $0.layer < $1.layer }
        self.patternsAutofill = patternsAutofill
    }

    /// The best answer for a field, or nil when the field was set by hand or every layer abstains.
    func resolve(_ field: SuggestionField, for draft: TransactionEvidence,
                 locked: Set<SuggestionField> = []) -> Suggestion? {
        guard !locked.contains(field) else { return nil }
        var fallback: Suggestion?
        for provider in providers {
            guard let answer = provider.suggest(field, for: draft), answer.field == field else { continue }
            if answer.confidence >= .likely { return answer }
            if fallback == nil { fallback = answer }
        }
        return fallback
    }

    /// Whether a suggestion may be written into the field without the person tapping it.
    func autofills(_ suggestion: Suggestion) -> Bool {
        guard suggestion.confidence >= .likely, suggestion.source.mayAutofill else { return false }
        return suggestion.source == .rule || patternsAutofill
    }
}
