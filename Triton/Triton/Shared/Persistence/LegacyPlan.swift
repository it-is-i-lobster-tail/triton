import Foundation

struct LegacyAccount: Decodable {
    let id: UUID
    let name: String
    let institution: String
    let kind: BankAccount.Kind
    static let manual = LegacyAccount(id: BankAccount.manualID, name: "Manual account", institution: "", kind: .other)
    static let rosieChecking = LegacyAccount(id: BankAccount.manualID, name: "Bank of Rosie Checking",
                                             institution: "Bank of Rosie", kind: .checking)
    static let rosieAdditionalAccounts = [
        LegacyAccount(id: BankAccount.rosieSavingID, name: "Bank of Rosie Saving",
                      institution: "Bank of Rosie", kind: .savings),
        LegacyAccount(id: BankAccount.rosieCreditCardID, name: "Bank of Rosie Credit Card",
                      institution: "Bank of Rosie", kind: .creditCard)
    ]
}

// The old defaults snapshot is read only when initializing an empty database.
extension Budget {
    struct Saving: Codable {
        let openingBalance: Int
        var contributed: Int
    }

    struct LegacyPlan: Decodable {
        enum CodingKeys: String, CodingKey { case accounts, purchases, receipts, monthlyPlans, savings, available }
        var accounts: [LegacyAccount]
        var purchases: [Purchase]
        var receipts: [IncomeReceipt]
        var monthlyPlans: [Pocket: Int]
        var savings: [Pocket: Saving]
        var available: Int
    }

    nonisolated static func november(_ day: Int) -> Date {
        let calendar = Calendar(identifier: .gregorian)
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: 12))!
    }

    nonisolated fileprivate static var initialReceipts: [IncomeReceipt] {
        [
            IncomeReceipt(pocket: .paychecks, cents: 160_000, date: november(2), accountID: BankAccount.manualID),
            IncomeReceipt(pocket: .paychecks, cents: 160_000, date: november(16), accountID: BankAccount.manualID),
            IncomeReceipt(pocket: .otherIncome, cents: 24_000, date: november(9), accountID: BankAccount.manualID)
        ]
    }

    nonisolated fileprivate static let initialExpectations: [Pocket: Int] = [.paychecks: 320_000, .otherIncome: 40_000]

    static var samplePlan: LegacyPlan {
        LegacyPlan(
            accounts: [.manual],
            purchases: [
                Purchase(merchant: "Starbucks", cents: 650, category: "Coffee", pocket: .dates, date: november(20), accountID: BankAccount.manualID),
                Purchase(merchant: "Dunkin’", cents: 550, category: "Coffee", pocket: .dates, date: november(14), accountID: BankAccount.manualID),
                Purchase(merchant: "Steakhouse dinner", cents: 7_200, category: "Restaurant", pocket: .dates, date: november(7), accountID: BankAccount.manualID),
                Purchase(merchant: "Starbucks", cents: 500, category: "Coffee", pocket: .treats, date: november(18), accountID: BankAccount.manualID),
                Purchase(merchant: "Corner Market", cents: 5_986, category: "Groceries", pocket: .groceries, date: november(19), accountID: BankAccount.manualID),
                Purchase(merchant: "Trader Joe’s", cents: 9_040, category: "Groceries", pocket: .groceries, date: november(12), accountID: BankAccount.manualID),
                Purchase(merchant: "Corner Market", cents: 7_816, category: "Groceries", pocket: .groceries, date: november(5), accountID: BankAccount.manualID),
                Purchase(merchant: "November rent", cents: 160_000, category: "Rent", pocket: .housing, date: november(1), accountID: BankAccount.manualID)
            ],
            receipts: initialReceipts,
            monthlyPlans: [
                .dates: 20_000, .treats: 9_000,
                .housing: 160_000, .groceries: 60_000,
                .japan: 28_000, .emergency: 7_000
            ].merging(initialExpectations) { original, _ in original },
            savings: [
                .japan: Saving(openingBalance: 117_000, contributed: 15_000),
                .emergency: Saving(openingBalance: 275_000, contributed: 5_000)
            ],
            available: 60_000
        )
    }
}

extension Budget.LegacyPlan {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        purchases = try values.decode([Purchase].self, forKey: .purchases)
        accounts = try values.decodeIfPresent([LegacyAccount].self, forKey: .accounts) ?? [.manual]
        let accountIDs = Set(accounts.map(\.id))

        if !accountIDs.contains(BankAccount.manualID) {
            accounts.insert(.manual, at: 0)
        }
        monthlyPlans = try values.decode([Pocket: Int].self, forKey: .monthlyPlans)
        savings = try values.decode([Pocket: Budget.Saving].self, forKey: .savings)
        available = try values.decode(Int.self, forKey: .available)
        if let saved = try values.decodeIfPresent([IncomeReceipt].self, forKey: .receipts) {
            receipts = saved
        } else {
            // These payments already funded the original household sample.
            receipts = Budget.initialReceipts
            monthlyPlans.merge(Budget.initialExpectations) { saved, _ in saved }
        }
    }
}
