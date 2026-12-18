import Foundation

/// Answers the home screen's questions from the plan: what is left, what is already
/// spoken for, what is free, and where the money went.
struct CashOutlook {
    struct Month: Identifiable {
        let period: Date
        let start: Date
        let isCurrent: Bool
        let isEstimate: Bool
        /// Money left from this month's income and rollover. Later months start from zero.
        let cash: Decimal
        let expectedIncome: Int
        let obligations: [Obligation]

        var id: Date { period }
        var owed: Int { obligations.reduce(0) { $0 + $1.remaining } }
        var leftover: Decimal { cash + Decimal(expectedIncome) - Decimal(owed) }
    }

    struct SpendingLine: Identifiable, Equatable {
        let pocket: Pocket
        let spent: Int
        let planned: Int

        var id: Pocket { pocket }
    }

    struct GoalPace: Identifiable, Equatable {
        let pocket: Pocket
        let saved: Int
        let target: Int?
        let monthlyPace: Int
        /// The month the target is reached at this pace. Nil without a target or a pace.
        let reached: Date?

        var id: Pocket { pocket }
        var isReached: Bool { target.map { saved >= $0 } ?? false }
    }

    let today: Date
    let monthEnd: Date
    let daysLeft: Int
    let cash: Decimal
    let rollover: MonthRollover
    let billsDue: Int
    let goalsDue: Int
    let expectedIncome: Int
    let months: [Month]
    let spending: [SpendingLine]
    let goals: [GoalPace]

    var freeToSpend: Decimal { cash - Decimal(billsDue) - Decimal(goalsDue) }
    var spentThisMonth: Int { spending.reduce(0) { $0 + $1.spent } }

    var dailyAllowance: Decimal? {
        guard freeToSpend > 0 else { return nil }
        return freeToSpend / Decimal(daysLeft)
    }

    init(months: [BudgetMonth], current: BudgetMonth, today: Date, rollover: MonthRollover,
         calendar: Calendar = Calendar(identifier: .gregorian)) {
        let ordered = months.sorted { $0.periodKey < $1.periodKey }
        let past = ordered.filter { $0.periodKey < current.periodKey }
        let upcoming = ordered.filter { $0.periodKey > current.periodKey }
        let interval = calendar.dateInterval(of: .month, for: current.start)!
        self.today = today
        self.rollover = rollover
        monthEnd = calendar.date(byAdding: .day, value: -1, to: interval.end)!
        daysLeft = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: interval.end).day ?? 1)

        let plan = MonthlyPlanTotals(month: current, groups: BudgetGroup.planGroups)
        let income = MonthlyPlanTotals(month: current, groups: [.income]).total
        let cashLeft = MonthReviewTotals(plan: plan, income: income, rollover: rollover.confirmedAmount)
            .planBalance(including: rollover)
        cash = cashLeft

        let usualDays = Self.usualDays(in: past.reversed() + [current], calendar: calendar)
        let owed = Self.obligations(in: current, amounts: nil, usualDays: usualDays, calendar: calendar)
        billsDue = owed.filter { $0.kind == .bill }.reduce(0) { $0 + $1.remaining }
        goalsDue = owed.filter { $0.kind == .goal }.reduce(0) { $0 + $1.remaining }
        let stillExpected = current.envelopes.filter { $0.pocket.group == .income }
            .reduce(0) { $0 + max(0, $1.planned - $1.progress) }
        expectedIncome = stillExpected

        // A month without a plan repeats the latest plan before it.
        let planned = ([current] + past.reversed())
        var outgoing = planned.first(where: Self.plansOutgoing).map(Self.plannedAmounts) ?? [:]
        var incoming = planned.first(where: Self.plansIncome).map(Self.plannedAmounts) ?? [:]
        var outlook = [Month(period: current.periodKey, start: current.start, isCurrent: true, isEstimate: false,
                             cash: cashLeft, expectedIncome: stillExpected, obligations: owed)]
        for month in upcoming {
            let ownOutgoing = Self.plansOutgoing(month), ownIncome = Self.plansIncome(month)
            if ownOutgoing { outgoing = Self.plannedAmounts(month) }
            if ownIncome { incoming = Self.plannedAmounts(month) }
            let expected = month.envelopes.filter { $0.pocket.group == .income }
                .reduce(0) { $0 + (incoming[$1.pocket] ?? 0) }
            outlook.append(Month(
                period: month.periodKey, start: month.start, isCurrent: false,
                isEstimate: (!ownOutgoing && !outgoing.isEmpty) || (!ownIncome && !incoming.isEmpty),
                cash: 0, expectedIncome: expected,
                obligations: Self.obligations(in: month, amounts: ownOutgoing ? nil : outgoing,
                                              usualDays: usualDays, calendar: calendar)))
        }
        self.months = outlook

        spending = current.envelopes
            .filter { $0.pocket.group.isSpending && ($0.netSpending != 0 || $0.planned > 0) }
            .map { SpendingLine(pocket: $0.pocket, spent: $0.netSpending, planned: $0.planned) }
            .sorted { ($0.spent, $1.pocket.title) > ($1.spent, $0.pocket.title) }

        goals = current.envelopes.filter { $0.pocket.group == .savings }.compactMap { envelope in
            let pocket = envelope.pocket
            let saved = envelope.openingBalance + envelope.contributed - envelope.netSpending
            guard envelope.planned > 0 || saved != 0 || pocket.goalTarget != nil else { return nil }
            let recent = past.suffix(3).map { $0.envelope(pocket)?.contributed ?? 0 }
            let average = recent.isEmpty ? 0 : recent.reduce(0, +) / recent.count
            let pace = envelope.planned > 0 ? envelope.planned : average
            var reached: Date?
            if let target = pocket.goalTarget, saved < target, pace > 0 {
                let afterThisMonth = target - saved - max(0, envelope.planned - envelope.contributed)
                let monthsToGo = afterThisMonth <= 0 ? 0 : (afterThisMonth + pace - 1) / pace
                reached = calendar.date(byAdding: .month, value: monthsToGo, to: current.start)
            }
            return GoalPace(pocket: pocket, saved: saved, target: pocket.goalTarget, monthlyPace: pace, reached: reached)
        }.sorted { $0.pocket.title < $1.pocket.title }
    }

    private static func plansOutgoing(_ month: BudgetMonth) -> Bool {
        month.envelopes.contains { $0.pocket.group != .income && $0.planned > 0 }
    }

    private static func plansIncome(_ month: BudgetMonth) -> Bool {
        month.envelopes.contains { $0.pocket.group == .income && $0.planned > 0 }
    }

    private static func plannedAmounts(_ month: BudgetMonth) -> [Pocket: Int] {
        Dictionary(month.envelopes.map { ($0.pocket, $0.planned) }) { first, _ in first }
    }

    /// A bill has a usual day when one payment made up most of its envelope the last time it was paid.
    /// Envelopes such as groceries are spread over the month and stay due by its end.
    private static func usualDays(in newestFirst: [BudgetMonth], calendar: Calendar) -> [Pocket: Int] {
        var days: [Pocket: Int] = [:]
        for month in newestFirst {
            for envelope in month.envelopes where envelope.pocket.group == .essentials && days[envelope.pocket] == nil {
                let purchases = envelope.transactions.filter(\.isPurchase)
                guard let largest = purchases.max(by: { $0.cents < $1.cents }) else { continue }
                let total = purchases.reduce(0) { $0 + $1.cents }
                // A spread-out envelope decides this as firmly as a single bill does.
                days[envelope.pocket] = largest.cents * 2 >= total ? calendar.component(.day, from: largest.date) : 0
            }
        }
        return days.filter { $0.value > 0 }
    }

    private static func obligations(in month: BudgetMonth, amounts: [Pocket: Int]?, usualDays: [Pocket: Int],
                                    calendar: Calendar) -> [Obligation] {
        let interval = calendar.dateInterval(of: .month, for: month.start)!
        let lastDay = calendar.date(byAdding: .day, value: -1, to: interval.end)!
        let dayCount = calendar.range(of: .day, in: .month, for: interval.start)!.count
        return month.envelopes.compactMap { envelope -> Obligation? in
            let pocket = envelope.pocket
            guard pocket.group == .essentials || pocket.group == .savings else { return nil }
            let amount = amounts.map { $0[pocket] ?? 0 } ?? envelope.planned
            guard amount > 0 else { return nil }
            let usualDay = pocket.group == .essentials ? usualDays[pocket] : nil
            let due = usualDay.flatMap { calendar.date(byAdding: .day, value: min($0, dayCount) - 1, to: interval.start) }
            return Obligation(pocket: pocket, period: month.periodKey, kind: pocket.group == .savings ? .goal : .bill,
                              amount: amount, covered: max(0, envelope.progress), due: due ?? lastDay,
                              followsUsualDay: due != nil, isEstimate: amounts != nil)
        }.sorted { ($0.due, $0.pocket.title) < ($1.due, $1.pocket.title) }
    }
}
