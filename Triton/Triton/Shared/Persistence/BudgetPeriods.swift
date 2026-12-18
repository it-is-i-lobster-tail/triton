import Foundation
import SwiftData

/// Use one Date per Gregorian year/month in the existing unique date column. Mid-month
/// UTC also formats as the same month in every time zone. Transaction dates stay intact.
enum BudgetPeriod {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    static func key(for date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date {
        var parts = calendar.dateComponents([.year, .month], from: date)
        parts.day = 15
        parts.hour = 12
        return utc.date(from: parts)!
    }

    // Legacy keys were local midnight on the first. Two days later in UTC is inside
    // the intended month even across the international date line.
    static func key(forStoredDate date: Date) -> Date {
        key(for: date.addingTimeInterval(2 * 86_400), calendar: utc)
    }
}

extension BudgetMonth {
    // A changed set of raw IDs automatically schedules a backfill for existing periods.
    static func envelopeSet(for pockets: [Pocket]) -> String {
        pockets.map(\.rawValue).sorted().joined(separator: ",")
    }

    func backfillEnvelopes(_ pockets: [Pocket], in context: ModelContext) {
        let saved = Set(envelopes.map(\.pocket))
        for pocket in pockets where !saved.contains(pocket) {
            context.insert(EnvelopePlan(pocket: pocket, planned: 0, openingBalance: 0, contributed: 0, month: self))
        }
        envelopeSet = Self.envelopeSet(for: pockets)
    }
}

@MainActor
enum BudgetPeriods {
    static func prepare(_ existing: [BudgetMonth], current: Date, envelopes pockets: [Pocket],
                        in context: ModelContext) throws -> [BudgetMonth] {
        let currentSet = BudgetMonth.envelopeSet(for: pockets)
        let horizon = (0...3).map { BudgetPeriod.utc.date(byAdding: .month, value: $0, to: current)! }
        var byPeriod: [Date: BudgetMonth] = [:]
        do {
            let groups = Dictionary(grouping: existing) { month in
                month.envelopeSet == nil ? BudgetPeriod.key(forStoredDate: month.periodKey) : month.periodKey
            }
            for (key, months) in groups {
                // Prefer an already canonical row, otherwise the earliest legacy instant.
                let keeper: BudgetMonth
                if months.count == 1 {
                    keeper = months[0]
                } else {
                    let ordered = months.sorted { $0.periodKey < $1.periodKey }
                    keeper = ordered.first { $0.periodKey == key } ?? ordered[0]
                    for other in ordered where other !== keeper {
                        try merge(other, into: keeper, in: context)
                    }
                    try validateMergedTotals(keeper)
                }
                if keeper.periodKey != key { keeper.periodKey = key }
                if keeper.envelopeSet != currentSet {
                    keeper.backfillEnvelopes(pockets, in: context)
                }
                byPeriod[key] = keeper
            }
            for key in horizon where byPeriod[key] == nil {
                let month = BudgetMonth(start: key, available: 0)
                context.insert(month)
                month.backfillEnvelopes(pockets, in: context)
                byPeriod[key] = month
            }
            if context.hasChanges { try context.save() }
        } catch {
            context.rollback()
            throw error
        }
        return byPeriod.values.filter { $0.periodKey <= horizon[3] }.sorted { $0.periodKey < $1.periodKey }
    }

    // Duplicate ledgers can be independently funded. Add unassigned funds, spending/
    // savings allocations and committed contributions, even when the amounts match.
    // Opening balances and income expectations are snapshots of the same period:
    // retain the larger figure for the same pocket. Move the original transaction
    // objects so their UUIDs, account links, notes and dates survive cascade deletion.
    private static func merge(_ source: BudgetMonth, into target: BudgetMonth, in context: ModelContext) throws {
        target.available = try add(target.available, source.available)
        for envelope in source.envelopes {
            guard let destination = target.envelope(envelope.pocket) else {
                envelope.month = target
                continue
            }
            destination.planned = envelope.pocket.group == .income
                ? max(destination.planned, envelope.planned)
                : try add(destination.planned, envelope.planned)
            destination.openingBalance = max(destination.openingBalance, envelope.openingBalance)
            destination.contributed = try add(destination.contributed, envelope.contributed)
            for transaction in envelope.transactions { transaction.envelope = destination }
        }
        context.delete(source)
    }

    private static func add(_ lhs: Int, _ rhs: Int) throws -> Int {
        let (result, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else { throw CocoaError(.coderInvalidValue) }
        return result
    }

    // Independently valid ledgers may exceed the integer capacity of a monthly total
    // when combined. Fail the whole migration before saving a month the UI cannot sum.
    private static func validateMergedTotals(_ month: BudgetMonth) throws {
        var planned = 0, expected = 0, received = 0
        var spent = 0, progress = 0, savingsBalance = 0, purchases = 0, refunds = 0
        for row in month.envelopes {
            let transactions = try row.transactions.reduce(0) { try add($0, $1.spendingCents) }
            if row.pocket.group == .income {
                expected = try add(expected, row.planned)
                received = try add(received, transactions)
            } else {
                for transaction in row.transactions {
                    if transaction.originalPurchaseID == nil {
                        purchases = try add(purchases, transaction.cents)
                    } else {
                        refunds = try add(refunds, transaction.cents)
                    }
                }
                planned = try add(planned, row.planned)
                spent = try add(spent, transactions)
                progress = try add(progress, row.pocket.group == .savings ? row.contributed : transactions)
                savingsBalance = try add(savingsBalance, try add(row.openingBalance, row.contributed))
            }
        }
        _ = try add(month.available, planned)
    }
}
