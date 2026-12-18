import Foundation
import SwiftData

enum TritonSchema {
    static let schema = Schema([BankAccount.self, BankTransaction.self, BankTransfer.self,
                                BudgetMonth.self, EnvelopePlan.self, EnvelopeDefinition.self, SuggestionEvent.self,
                                EnvelopeRule.self, HouseholdPlanRule.self])

    static func container(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration("Triton", schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

@Model
final class BudgetMonth {
    @Attribute(.unique, originalName: "start") var periodKey: Date
    var envelopeSet: String?
    var reviewedTotalsData: Data?
    var start: Date { Calendar(identifier: .gregorian).dateInterval(of: .month, for: periodKey)!.start }
    var available: Int
    @Relationship(deleteRule: .cascade, inverse: \EnvelopePlan.month)
    var envelopes: [EnvelopePlan] = []

    init(start: Date, available: Int) {
        self.periodKey = BudgetPeriod.key(for: start)
        self.available = available
    }

    var title: String { periodKey.formatted(.dateTime.month(.wide).year()) }

    var reviewedTotals: MonthReviewTotals? {
        reviewedTotalsData.flatMap { try? JSONDecoder().decode(MonthReviewTotals.self, from: $0) }
    }

    func envelope(_ pocket: Pocket) -> EnvelopePlan? {
        envelopes.first { $0.pocket == pocket }
    }

    func planned(_ pocket: Pocket) -> Int { envelope(pocket)?.planned ?? 0 }

    func progress(_ pocket: Pocket) -> Int {
        envelope(pocket)?.progress ?? 0
    }

    func spent(_ pocket: Pocket) -> Int {
        envelope(pocket)?.netSpending ?? 0
    }

    /// Whether this month holds money or transactions for the envelope, so it stays visible here.
    func hasActivity(_ pocket: Pocket) -> Bool {
        guard let row = envelope(pocket) else { return false }
        return row.planned != 0 || row.contributed != 0 || row.openingBalance != 0 || !row.transactions.isEmpty
    }

    /// Envelopes to show for this month: active ones, plus archived ones that still hold activity.
    func visibleEnvelopes(_ pockets: [Pocket]) -> [Pocket] {
        pockets.filter { !$0.isArchived || hasActivity($0) }
    }
}

/// A household's envelope or income source. Rows are archived rather than deleted so that
/// past months keep their names.
@Model
final class EnvelopeDefinition {
    @Attribute(.unique) var id: String
    var title: String
    var group: BudgetGroup
    var symbol: String
    var goalTarget: Int?
    var isArchived: Bool
    var sortIndex: Int

    init(_ definition: Pocket.Definition) {
        id = definition.id
        title = definition.title
        group = definition.group
        symbol = definition.symbol
        goalTarget = definition.goalTarget
        isArchived = definition.isArchived
        sortIndex = definition.sortIndex
    }

    var definition: Pocket.Definition {
        Pocket.Definition(id: id, title: title, group: group, symbol: symbol, goalTarget: goalTarget,
                          isArchived: isArchived, sortIndex: sortIndex)
    }

    var pocket: Pocket { .stored(id) }
}

@Model
final class EnvelopePlan {
    // The original column holds a fixed envelope key. Custom envelopes store `.custom`
    // there and keep their ID in `envelopeID`.
    @Attribute(originalName: "pocket") var storedKey: Pocket.StoredKey
    var envelopeID: String?
    var pocket: Pocket {
        if let envelopeID { return .stored(envelopeID) }
        return .stored(storedKey.rawValue)
    }
    var planned: Int
    var openingBalance: Int
    var contributed: Int
    var month: BudgetMonth
    @Relationship(deleteRule: .cascade, inverse: \BankTransaction.envelope)
    var transactions: [BankTransaction] = []

    var netSpending: Int { transactions.reduce(0) { $0 + $1.spendingCents } }
    var progress: Int { pocket.group == .savings ? contributed : netSpending }

    init(pocket: Pocket, planned: Int, openingBalance: Int, contributed: Int, month: BudgetMonth) {
        if let key = Pocket.StoredKey(rawValue: pocket.rawValue), key != .custom {
            storedKey = key
            envelopeID = nil
        } else {
            storedKey = .custom
            envelopeID = pocket.rawValue
        }
        self.planned = planned
        self.openingBalance = openingBalance
        self.contributed = contributed
        self.month = month
    }
}

@Model
final class BankTransaction {
    @Attribute(.unique) var id: UUID
    var account: BankAccount
    var envelope: EnvelopePlan
    var date: Date
    var cents: Int
    var merchant: String
    var category: String
    var notes: String?
    var originalPurchaseID: UUID?
    /// Fields the person set by hand. No layer may overwrite them.
    var lockedFieldNames: [String] = []

    init(id: UUID, account: BankAccount, envelope: EnvelopePlan, date: Date, cents: Int,
         merchant: String = "", category: String = "", notes: String? = nil, originalPurchaseID: UUID? = nil) {
        self.id = id
        self.account = account
        self.envelope = envelope
        self.date = date
        self.cents = cents
        self.merchant = merchant
        self.category = category
        self.notes = notes
        self.originalPurchaseID = originalPurchaseID
    }

    var lockedFields: Set<SuggestionField> {
        get { Set(lockedFieldNames.compactMap(SuggestionField.init(rawValue:))) }
        set { lockedFieldNames = SuggestionField.allCases.filter(newValue.contains).map(\.rawValue) }
    }

    var isPurchase: Bool { originalPurchaseID == nil && envelope.pocket.group != .income }
    var spendingCents: Int { originalPurchaseID == nil ? cents : -cents }

    var refund: PurchaseRefund? {
        guard let originalPurchaseID else { return nil }
        return PurchaseRefund(id: id, purchaseID: originalPurchaseID, cents: cents, date: date, accountID: account.id)
    }

    var purchase: Purchase {
        Purchase(id: id, merchant: merchant, cents: cents, category: category, pocket: envelope.pocket,
                 date: date, notes: notes, accountID: account.id)
    }

    var receipt: IncomeReceipt {
        IncomeReceipt(id: id, pocket: envelope.pocket, cents: cents, date: date, accountID: account.id)
    }
}
