import Foundation
import Observation
import os

/// A budget envelope or income source, identified by a stable ID. Each household keeps its
/// own envelope definitions in the store; `Pocket` values look up their current name, group,
/// symbol and goal from `EnvelopeRegistry`, so a rename shows everywhere at once.
struct Pocket: RawRepresentable, Hashable, Identifiable, Codable, Sendable {
    let rawValue: String

    /// Resolves an ID that this app knows about: a built-in envelope or one loaded from a store.
    init?(rawValue: String) {
        guard EnvelopeRegistry.shared.definition(for: rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }

    fileprivate init(id: String) {
        rawValue = id
    }

    init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var id: String { rawValue }

    private var definition: Definition? { EnvelopeRegistry.shared.definition(for: rawValue) }

    var title: String { definition?.title ?? rawValue }
    var group: BudgetGroup { definition?.group ?? .flexible }
    var symbol: String { definition?.symbol ?? "tray" }
    var goalTarget: Int? { definition?.goalTarget }
    var isArchived: Bool { definition?.isArchived ?? false }
    var isBuiltIn: Bool { StoredKey(rawValue: rawValue).map { $0 != .custom } ?? false }

    /// Values for one envelope, as stored in `EnvelopeDefinition`.
    struct Definition: Equatable, Sendable {
        var id: String
        var title: String
        var group: BudgetGroup
        var symbol: String
        var goalTarget: Int?
        var isArchived = false
        var sortIndex: Int
    }

    /// The original fixed envelopes. The persisted `EnvelopePlan` column keeps this exact shape
    /// so existing stores open without a migration; `custom` marks rows that carry an ID instead.
    enum StoredKey: String, Codable, CaseIterable {
        case housing, phoneBill, utilities, carInsurance, gas, groceries, transportation
        case dates, treats, videoGames, barsAndRestaurants
        case japan, emergency, paychecks, otherIncome
        case custom
    }

    static let housing = Pocket(id: "housing")
    static let phoneBill = Pocket(id: "phoneBill")
    static let utilities = Pocket(id: "utilities")
    static let carInsurance = Pocket(id: "carInsurance")
    static let gas = Pocket(id: "gas")
    static let groceries = Pocket(id: "groceries")
    static let transportation = Pocket(id: "transportation")
    static let dates = Pocket(id: "dates")
    static let treats = Pocket(id: "treats")
    static let videoGames = Pocket(id: "videoGames")
    static let barsAndRestaurants = Pocket(id: "barsAndRestaurants")
    static let japan = Pocket(id: "japan")
    static let emergency = Pocket(id: "emergency")
    static let paychecks = Pocket(id: "paychecks")
    static let otherIncome = Pocket(id: "otherIncome")

    /// Envelopes every store starts with. Households can rename or archive them.
    static let builtIns: [Pocket] = builtInDefinitions.map { Pocket(id: $0.id) }

    static let builtInDefinitions: [Definition] = {
        let rows: [(Pocket, String, BudgetGroup, String, Int?)] = [
            (.housing, "Housing", .essentials, "house", nil),
            (.phoneBill, "Phone bill", .essentials, "iphone", nil),
            (.utilities, "Utilities", .essentials, "bolt", nil),
            (.carInsurance, "Car insurance", .essentials, "shield", nil),
            (.gas, "Gas", .essentials, "fuelpump", nil),
            (.groceries, "Groceries", .essentials, "basket", nil),
            (.transportation, "Transportation", .essentials, "car", nil),
            (.dates, "Dates", .flexible, "heart", nil),
            (.treats, "Everyday treats", .flexible, "cup.and.saucer", nil),
            (.videoGames, "Video games", .flexible, "gamecontroller", nil),
            (.barsAndRestaurants, "Bars and restaurants", .flexible, "fork.knife", nil),
            (.japan, "Japan trip", .savings, "airplane", 300_000),
            (.emergency, "Emergency fund", .savings, "umbrella", 600_000),
            (.paychecks, "Paychecks", .income, "briefcase", nil),
            (.otherIncome, "Other income", .income, "banknote", nil)
        ]
        return rows.enumerated().map { index, row in
            Definition(id: row.0.rawValue, title: row.1, group: row.2, symbol: row.3, goalTarget: row.4, sortIndex: index)
        }
    }()

    /// A new ID for an envelope a household creates.
    static func newCustomID() -> String { "custom-" + UUID().uuidString.lowercased() }

    /// Wraps an ID from the store without checking the registry.
    static func stored(_ id: String) -> Pocket { Pocket(id: id) }

    /// Symbols offered when a household creates or edits an envelope.
    static let suggestedSymbols = [
        "house", "bolt", "drop", "flame", "wifi", "iphone", "basket", "cart", "fork.knife", "cup.and.saucer",
        "car", "fuelpump", "bus", "tram", "airplane", "shield", "cross.case", "pills", "heart", "figure.and.child.holdinghands",
        "graduationcap", "book", "backpack", "pawprint", "tshirt", "scissors", "gift", "party.popper", "gamecontroller",
        "tv", "music.note", "dumbbell", "leaf", "umbrella", "banknote", "briefcase", "creditcard", "building.columns",
        "wrench.and.screwdriver", "hammer", "sparkles", "tray"
    ]
}

/// Current envelope definitions, shared by every `Pocket` value. `Budget` registers the rows of
/// its store when it opens and after each change, so this is the one source for names and groups.
final class EnvelopeRegistry: Observable, @unchecked Sendable {
    static let shared = EnvelopeRegistry()

    private let registrar = ObservationRegistrar()
    private let lock = OSAllocatedUnfairLock<[String: Pocket.Definition]>(
        initialState: Dictionary(uniqueKeysWithValues: Pocket.builtInDefinitions.map { ($0.id, $0) })
    )

    func definition(for id: String) -> Pocket.Definition? {
        registrar.access(self, keyPath: \.revision)
        return lock.withLock { $0[id] }
    }

    func register(_ definitions: [Pocket.Definition]) {
        registrar.withMutation(of: self, keyPath: \.revision) {
            lock.withLock { state in
                for definition in definitions { state[definition.id] = definition }
            }
        }
    }

    /// Observation key path; reading any definition depends on it.
    private var revision: Int { 0 }
}
