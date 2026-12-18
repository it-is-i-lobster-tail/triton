import Foundation
import SwiftData

/// A bill that doesn't come every month, and how the household wants to save for it.
struct BillSchedule: Equatable {
    var amount: Int
    /// The month of the next payment, as a budget period.
    var nextDue: Date
    var repeatMonths: Int?
    var strategy: FundingStrategy
    /// Set aside toward the next payment as of `anchor`.
    var reserved = 0
    /// The month these values were entered. Later months replay the schedule from here.
    var anchor: Date

    /// The schedule as the plan sees it from `current`, or nil once a one-time bill has passed.
    func funding(from current: Date) -> BillFunding? {
        let calendar = BudgetPeriod.utc
        let elapsed = max(0, calendar.dateComponents([.month], from: anchor, to: current).month ?? 0)
        var due = calendar.dateComponents([.month], from: anchor, to: nextDue).month ?? 0
        if due < 0 {
            // A due date already in the past when it was entered moves to its next cycle.
            guard let every = repeatMonths, every > 0 else { return nil }
            due += ((-due + every - 1) / every) * every
        }
        let anchored = BillFunding(amount: amount, firstDue: due, repeatMonths: repeatMonths,
                                   strategy: strategy, reserved: reserved)
        guard elapsed > 0 else { return anchored }
        guard let next = anchored.dueIndex(for: elapsed) else { return nil }
        return BillFunding(amount: amount, firstDue: next - elapsed, repeatMonths: repeatMonths,
                           strategy: strategy, reserved: anchored.reserved(before: elapsed))
    }
}

/// A goal's place in the waterfall. Goals without one keep a fixed rule at their planned amount.
struct GoalPlan: Equatable {
    var rule: GoalRule
    /// The last month that counts toward the target, as a budget period.
    var deadline: Date?
}

/// Everything the household has decided about how months are planned.
struct PlanningRules: Equatable {
    var floor = 0
    var bills: [Pocket: BillSchedule] = [:]
    var goals: [Pocket: GoalPlan] = [:]
    /// Goals in priority order. Goals not listed follow in their usual order.
    var goalOrder: [Pocket] = []

    func orderedGoals(among pockets: [Pocket]) -> [Pocket] {
        var seen = Set<Pocket>()
        return (goalOrder.filter(pockets.contains) + pockets).filter { seen.insert($0).inserted }
    }
}

/// One envelope's planning rule. Every column is optional so the store migrates without a mapping.
@Model
final class EnvelopeRule {
    @Attribute(.unique) var pocketID: String
    var billAmount: Int?
    var billNextDue: Date?
    var billRepeatMonths: Int?
    var fundingKind: String?
    var fundingValue: Int?
    var billReserved: Int?
    var billAnchor: Date?
    var goalKind: String?
    var goalValue: Int?
    var goalPriority: Int?
    var goalDeadline: Date?

    init(pocketID: String) {
        self.pocketID = pocketID
    }

    var schedule: BillSchedule? {
        get {
            guard let billAmount, let billNextDue, let billAnchor, let fundingKind else { return nil }
            let strategy: FundingStrategy
            switch fundingKind {
            case "window": strategy = .window(months: max(1, fundingValue ?? 3))
            case "lastMinute": strategy = .lastMinute(percentBefore: fundingValue ?? 50)
            case "payWhenDue": strategy = .payWhenDue
            default: strategy = .even
            }
            return BillSchedule(amount: billAmount, nextDue: billNextDue, repeatMonths: billRepeatMonths,
                                strategy: strategy, reserved: billReserved ?? 0, anchor: billAnchor)
        }
        set {
            billAmount = newValue?.amount
            billNextDue = newValue?.nextDue
            billRepeatMonths = newValue?.repeatMonths
            billReserved = newValue?.reserved
            billAnchor = newValue?.anchor
            switch newValue?.strategy {
            case nil: (fundingKind, fundingValue) = (nil, nil)
            case .even?: (fundingKind, fundingValue) = ("even", nil)
            case let .window(months)?: (fundingKind, fundingValue) = ("window", months)
            case let .lastMinute(percent)?: (fundingKind, fundingValue) = ("lastMinute", percent)
            case .payWhenDue?: (fundingKind, fundingValue) = ("payWhenDue", nil)
            }
        }
    }

    var goal: GoalPlan? {
        get {
            let rule: GoalRule
            switch goalKind {
            case "fixed": rule = .fixed(goalValue ?? 0)
            case "percent": rule = .percent(goalValue ?? 0)
            case "remainder": rule = .remainder
            default: return nil
            }
            return GoalPlan(rule: rule, deadline: goalDeadline)
        }
        set {
            goalDeadline = newValue?.deadline
            switch newValue?.rule {
            case nil: (goalKind, goalValue) = (nil, nil)
            case let .fixed(cents)?: (goalKind, goalValue) = ("fixed", cents)
            case let .percent(percent)?: (goalKind, goalValue) = ("percent", percent)
            case .remainder?: (goalKind, goalValue) = ("remainder", nil)
            }
        }
    }
}

/// Rules that belong to the household, not to one envelope. The store keeps a single row.
@Model
final class HouseholdPlanRule {
    var freeMoneyFloor: Int = 0

    init(freeMoneyFloor: Int = 0) {
        self.freeMoneyFloor = freeMoneyFloor
    }
}
