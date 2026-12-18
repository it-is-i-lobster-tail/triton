import Foundation
import SwiftData

/// A realistic household for previews: Jordan and Sam, a couple in their twenties renting a
/// one-bedroom with one car, from August to November 2026. The amounts and sources are in
/// docs/sample-couple.md; `PreviewCoupleData.swift` is generated from docs/sample-couple.json.
/// Launch with `-TritonPreviewCouple` to open it.
@MainActor
enum PreviewCouple {
    struct Envelope {
        let id: String
        let title: String
        let group: BudgetGroup
        let symbol: String
        let planned: Int
        let target: Int?
        /// Saved before August.
        let startingBalance: Int
        /// The month a goal is due, as (year, month).
        let deadline: (year: Int, month: Int)?
    }

    struct Entry {
        let month: Int
        let day: Int
        let envelope: String
        let merchant: String
        let cents: Int
        let note: String?
    }

    static let year = 2026
    /// The preview opens partway through November, so later November entries haven't happened yet.
    static var today: Date { date(month: 11, day: 21) }

    static let checking = (id: BankAccount.manualID, name: "Joint Checking", institution: "Huntington Bank")
    static let savings = (id: BankAccount.rosieSavingID, name: "Online Savings", institution: "Ally Bank")
    static let card = (id: BankAccount.rosieCreditCardID, name: "Cash Rewards Card", institution: "Huntington Bank")

    static func date(month: Int, day: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    /// Fills an empty store with the couple's envelopes, accounts, months and transactions.
    static func seed(into context: ModelContext) throws {
        let definitions = envelopes.enumerated().map { index, item in
            Pocket.Definition(id: item.id, title: item.title, group: item.group, symbol: item.symbol,
                              goalTarget: item.target, sortIndex: index)
        }
        definitions.forEach { context.insert(EnvelopeDefinition($0)) }
        EnvelopeRegistry.shared.register(definitions)
        let pockets = definitions.map { Pocket.stored($0.id) }

        let accounts = [(checking, BankAccount.Kind.checking), (savings, .savings), (card, .creditCard)].map { item, kind in
            let account = BankAccount(id: item.id, name: item.name, institution: item.institution, kind: kind)
            context.insert(account)
            return account
        }
        let account = accounts[0]

        var saved = Dictionary(envelopes.map { ($0.id, $0.startingBalance) }) { first, _ in first }
        for number in 8...11 {
            let month = BudgetMonth(start: date(month: number, day: 1), available: 0)
            month.envelopeSet = BudgetMonth.envelopeSet(for: pockets)
            context.insert(month)
            let happened = entries.filter { $0.month == number && date(month: number, day: $0.day) <= today }
            for item in envelopes {
                let rows = happened.filter { $0.envelope == item.id }
                let isSaving = item.group == .savings
                let contributed = isSaving ? rows.reduce(0) { $0 + $1.cents } : 0
                let envelope = EnvelopePlan(pocket: .stored(item.id), planned: item.planned,
                                            openingBalance: isSaving ? saved[item.id, default: 0] : 0,
                                            contributed: contributed, month: month)
                context.insert(envelope)
                saved[item.id, default: 0] += contributed
                for row in rows {
                    let when = date(month: number, day: row.day)
                    if isSaving {
                        // Money set aside moves from checking to savings rather than being spent.
                        context.insert(BankTransfer(AccountTransfer(fromAccountID: checking.id, toAccountID: savings.id,
                                                                    cents: row.cents, date: when, pocket: .stored(item.id))))
                    } else {
                        context.insert(BankTransaction(id: UUID(), account: account, envelope: envelope, date: when,
                                                       cents: row.cents, merchant: row.merchant,
                                                       category: item.group == .income ? "" : item.title, notes: row.note))
                    }
                }
            }
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

extension Budget {
    /// An in-memory budget for the couple, so a preview never reads or changes the saved budget.
    static func previewCouple() throws -> Budget {
        let container = try TritonSchema.container(inMemory: true)
        try PreviewCouple.seed(into: container.mainContext)
        let budget = try Budget(container: container, legacyDefaults: nil, referenceDate: PreviewCouple.today)
        for item in PreviewCouple.envelopes {
            guard let deadline = item.deadline else { continue }
            let months = (deadline.year - PreviewCouple.year) * 12 + deadline.month - 11
            let period = BudgetPeriod.utc.date(byAdding: .month, value: months, to: budget.planningStart)
            budget.setGoalPlan(GoalPlan(rule: .fixed(item.planned), deadline: period), for: .stored(item.id))
        }
        // The couple reviewed each finished month, so what is left carries over from August on.
        for month in budget.months.sorted(by: { $0.periodKey < $1.periodKey }) where budget.isFinished(month) {
            _ = budget.closeMonth(month, reviewing: budget.reviewTotals(for: month))
        }
        return budget
    }
}
