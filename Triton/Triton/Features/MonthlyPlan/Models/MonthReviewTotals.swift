import Foundation

struct MonthReviewTotals: Codable, Equatable {
    private let groups: [BudgetGroup: MonthlyPlanTotals.Amounts]
    let income: MonthlyPlanTotals.Amounts
    let rollover: Decimal?

    init(plan: MonthlyPlanTotals, income: MonthlyPlanTotals.Amounts, rollover: Decimal?) {
        groups = plan.groups
        self.income = income
        self.rollover = rollover
    }

    subscript(group: BudgetGroup) -> MonthlyPlanTotals.Amounts {
        groups[group, default: .init()]
    }

    var spending: MonthlyPlanTotals.Amounts {
        BudgetGroup.spendingGroups.reduce(into: .init()) { $0.add(self[$1]) }
    }

    var expenses: MonthlyPlanTotals.Amounts {
        var total = spending
        total.add(self[.savings])
        return total
    }

    var availableFunds: Decimal { Decimal(income.actual) + (rollover ?? 0) }
    var net: Decimal { availableFunds - Decimal(expenses.actual) }

    func planBalance(including rollover: MonthRollover) -> Decimal {
        guard case let .tentative(amount, _, _) = rollover else { return net }
        return net + amount
    }

    var netResult: String { Self.balanceResult(net) }

    static func balanceResult(_ balance: Decimal) -> String {
        if balance > 0 { return "\(money(balance)) left" }
        if balance < 0 { return "\(money(-balance)) short" }
        return "\(money(balance)) · Balanced"
    }

    var expenseVariance: Decimal { Decimal(expenses.planned) - Decimal(expenses.actual) }

    var expenseResult: String {
        let variance = expenseVariance
        if variance > 0 { return "\(money(variance)) under budget" }
        if variance < 0 { return "\(money(-variance)) over budget" }
        return "On budget"
    }
}
