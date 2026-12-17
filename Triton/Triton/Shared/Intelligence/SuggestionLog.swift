import Foundation
import SwiftData

/// What happened to one field when the person filed a transaction. This is the
/// signal every layer learns from, and it measures how often each layer is right.
struct SuggestionOutcome: Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// The person picked the top suggestion.
        case accepted
        /// A suggestion was shown and the person picked something else.
        case corrected
        /// No suggestion was shown; the person chose on their own.
        case manual
    }

    let field: SuggestionField
    let chosen: String
    let suggested: String?
    let suggestedBy: SuggestionLayer?

    init(field: SuggestionField, chosen: String, suggested: String? = nil, suggestedBy: SuggestionLayer? = nil) {
        self.field = field
        self.chosen = chosen
        self.suggested = suggested
        self.suggestedBy = suggested == nil ? nil : suggestedBy
    }

    /// The outcome of choosing from a list whose top entry was a layer's suggestion.
    init(field: SuggestionField, chosen: String, top: GroundedSuggestion?) {
        self.init(field: field, chosen: chosen, suggested: top?.choice.id, suggestedBy: top?.layer)
    }

    var kind: Kind {
        guard let suggested else { return .manual }
        return suggested == chosen ? .accepted : .corrected
    }
}

@Model
final class SuggestionEvent {
    @Attribute(.unique) private(set) var id: UUID
    var transactionID: UUID
    var fieldName: String
    var chosen: String
    var suggested: String?
    var layerName: String?
    var kindName: String
    var date: Date

    init(_ outcome: SuggestionOutcome, transactionID: UUID, date: Date) {
        id = UUID()
        self.transactionID = transactionID
        fieldName = outcome.field.rawValue
        chosen = outcome.chosen
        suggested = outcome.suggested
        layerName = outcome.suggestedBy?.rawValue
        kindName = outcome.kind.rawValue
        self.date = date
    }

    var field: SuggestionField? { SuggestionField(rawValue: fieldName) }
    var layer: SuggestionLayer? { layerName.flatMap(SuggestionLayer.init(rawValue:)) }
    var kind: SuggestionOutcome.Kind? { SuggestionOutcome.Kind(rawValue: kindName) }
}

/// How often each layer's top suggestion was kept.
struct SuggestionAccuracy: Equatable {
    struct Tally: Equatable {
        var accepted = 0
        var corrected = 0
        var shown: Int { accepted + corrected }
        var rate: Double? { shown > 0 ? Double(accepted) / Double(shown) : nil }
    }

    private(set) var byLayer: [SuggestionLayer: Tally] = [:]

    init(_ events: [SuggestionEvent]) {
        for event in events {
            guard let layer = event.layer else { continue }
            switch event.kind {
            case .accepted: byLayer[layer, default: Tally()].accepted += 1
            case .corrected: byLayer[layer, default: Tally()].corrected += 1
            case .manual, nil: break
            }
        }
    }

    subscript(layer: SuggestionLayer) -> Tally { byLayer[layer] ?? Tally() }
}
