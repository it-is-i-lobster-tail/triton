import Foundation
import SwiftData
@testable import Triton

// Frozen copy of the four original persistence models. Writing an actual SQLite
// store through this schema exercises lightweight migration as well as row merging.
@MainActor
enum LegacyStoreFixture {
    @Model
    final class BudgetMonth {
        @Attribute(.unique) var start: Date
        var available: Int
        @Relationship(deleteRule: .cascade, inverse: \EnvelopePlan.month)
        var envelopes: [EnvelopePlan] = []

        init(start: Date, available: Int) {
            self.start = start
            self.available = available
        }
    }

    @Model
    final class EnvelopePlan {
        var pocket: Pocket.StoredKey
        var planned: Int
        var openingBalance: Int
        var contributed: Int
        var month: BudgetMonth
        @Relationship(deleteRule: .cascade, inverse: \BankTransaction.envelope)
        var transactions: [BankTransaction] = []

        init(pocket: Pocket.StoredKey, planned: Int, openingBalance: Int, contributed: Int, month: BudgetMonth) {
            self.pocket = pocket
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

        init(id: UUID, account: BankAccount, envelope: EnvelopePlan, date: Date, cents: Int,
             merchant: String = "", category: String = "", notes: String? = nil) {
            self.id = id
            self.account = account
            self.envelope = envelope
            self.date = date
            self.cents = cents
            self.merchant = merchant
            self.category = category
            self.notes = notes
        }
    }

    @Model
    final class BankAccount {
        @Relationship(deleteRule: .deny, inverse: \BankTransaction.account)
        var transactions: [BankTransaction] = []

        private(set) var id: UUID
        var name: String
        var institution: String
        var kind: Triton.BankAccount.Kind

        init(id: UUID = UUID(), name: String, institution: String, kind: Triton.BankAccount.Kind) {
            self.id = id
            self.name = name
            self.institution = institution
            self.kind = kind
        }
    }

    static func write(url: URL, starts: [Date], ids: [UUID]) throws {
        let schema = Schema([BankAccount.self, BankTransaction.self, BudgetMonth.self, EnvelopePlan.self])
        let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext
        for (i, start) in starts.enumerated() {
            let month = BudgetMonth(start: start, available: (i + 1) * 100)
            let account = BankAccount(id: ids[i], name: "Account \(i)", institution: "", kind: .checking)
            context.insert(month)
            context.insert(account)
            let saving = EnvelopePlan(pocket: .japan, planned: (i + 1) * 1000,
                                      openingBalance: (i + 6) * 100, contributed: (i + 1) * 200, month: month)
            let income = EnvelopePlan(pocket: .paychecks, planned: (i + 1) * 1000,
                                      openingBalance: 0, contributed: 0, month: month)
            context.insert(saving)
            context.insert(income)
            let spending: EnvelopePlan
            if i == 1 {
                spending = EnvelopePlan(pocket: .gas, planned: 333, openingBalance: 0, contributed: 0, month: month)
                context.insert(spending)
            } else {
                spending = saving
            }
            context.insert(BankTransaction(id: ids[i], account: account, envelope: spending, date: start,
                                           cents: 10 + i, merchant: "Shop", category: "Travel", notes: "note \(i)"))
            context.insert(BankTransaction(id: ids[2 + i], account: account, envelope: income, date: start,
                                           cents: (i + 1) * 1000))
        }
        try context.save()
    }
}
