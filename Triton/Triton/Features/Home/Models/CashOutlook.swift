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
        let everyday: Everyday

        var id: Date { period }
        var owed: Int { obligations.reduce(0) { $0 + $1.remaining } }
        /// What is left once bills, goals and the month's usual everyday spending are paid.
        var leftover: Decimal { cash + Decimal(expectedIncome) - Decimal(owed) - Decimal(everyday.remaining) }
        /// The same, counting only money already received. Only this month has any.
        var spareOnHand: Decimal { cash - Decimal(owed) - Decimal(everyday.remaining) }
    }

    /// Spending a month has to cover besides its bills: everyday budgets such as dining out,
    /// and whatever the household usually spends beyond its plan.
    struct Everyday: Equatable {
        struct Line: Identifiable, Equatable {
            let pocket: Pocket
            /// The plan, or the usual spending when that is more, less any part already listed as a bill.
            let amount: Int
            /// Spent so far this month toward `amount`.
            let spent: Int
            /// The household usually spends more here than it plans, so the amount comes from past months.
            let isUsual: Bool

            var id: Pocket { pocket }
            var remaining: Int { max(0, amount - spent) }
        }

        /// Largest first.
        let lines: [Line]
        /// How many past months the usual amounts average. Zero when there is no history yet.
        let historyMonths: Int

        static let none = Everyday(lines: [], historyMonths: 0)

        var total: Int { lines.reduce(0) { $0 + $1.amount } }
        var remaining: Int { lines.reduce(0) { $0 + $1.remaining } }
        var usesHistory: Bool { lines.contains(where: \.isUsual) }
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

    /// Usual spending averages at most this many recent months.
    static let historyLength = 3

    /// - Parameter scheduled: Envelopes with a bill schedule. They come every few months, so an
    ///   average of past months says nothing about the next one.
    init(months: [BudgetMonth], current: BudgetMonth, today: Date, rollover: MonthRollover,
         scheduled: Set<Pocket> = [], calendar: Calendar = Calendar(identifier: .gregorian)) {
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

        let usualDays = Self.usualDays(newestPast: Array(past.reversed()), current: current, calendar: calendar)
        let owed = Self.obligations(in: current, amounts: nil, usualDays: usualDays, calendar: calendar)
        billsDue = owed.filter { $0.kind == .bill }.reduce(0) { $0 + $1.remaining }
        goalsDue = owed.filter { $0.kind == .goal }.reduce(0) { $0 + $1.remaining }
        let stillExpected = current.envelopes.filter { $0.pocket.group == .income }
            .reduce(0) { $0 + max(0, $1.planned - $1.progress) }
        expectedIncome = stillExpected
        let history = past.filter(Self.recordsSpending).suffix(Self.historyLength)
        let usual = Self.usualSpending(in: Array(history), skipping: scheduled)
        func everyday(_ month: BudgetMonth, amounts: [Pocket: Int]?, obligations: [Obligation]) -> Everyday {
            Self.everyday(in: month, amounts: amounts, obligations: obligations, usual: usual,
                          historyMonths: history.count)
        }

        // A month without a plan repeats the latest plan before it.
        let planned = ([current] + past.reversed())
        var outgoing = planned.first(where: Self.plansOutgoing).map(Self.plannedAmounts) ?? [:]
        var incoming = planned.first(where: Self.plansIncome).map(Self.plannedAmounts) ?? [:]
        var outlook = [Month(period: current.periodKey, start: current.start, isCurrent: true, isEstimate: false,
                             cash: cashLeft, expectedIncome: stillExpected, obligations: owed,
                             everyday: everyday(current, amounts: nil, obligations: owed))]
        for month in upcoming {
            let ownOutgoing = Self.plansOutgoing(month), ownIncome = Self.plansIncome(month)
            if ownOutgoing { outgoing = Self.plannedAmounts(month) }
            if ownIncome { incoming = Self.plannedAmounts(month) }
            let expected = month.envelopes.filter { $0.pocket.group == .income }
                .reduce(0) { $0 + (incoming[$1.pocket] ?? 0) }
            let amounts = ownOutgoing ? nil : outgoing
            let obligations = Self.obligations(in: month, amounts: amounts, usualDays: usualDays, calendar: calendar)
            outlook.append(Month(
                period: month.periodKey, start: month.start, isCurrent: false,
                isEstimate: (!ownOutgoing && !outgoing.isEmpty) || (!ownIncome && !incoming.isEmpty),
                cash: 0, expectedIncome: expected, obligations: obligations,
                everyday: everyday(month, amounts: amounts, obligations: obligations)))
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

    private static func recordsSpending(_ month: BudgetMonth) -> Bool {
        month.envelopes.contains { $0.pocket.group.isSpending && !$0.transactions.isEmpty }
    }

    /// What each envelope usually takes in a month, rounded to whole dollars. A month with
    /// nothing in an envelope counts as zero, so an occasional purchase doesn't become a habit.
    private static func usualSpending(in history: [BudgetMonth], skipping scheduled: Set<Pocket>) -> [Pocket: Int] {
        guard !history.isEmpty else { return [:] }
        var totals: [Pocket: Int] = [:]
        for month in history {
            for envelope in month.envelopes where envelope.pocket.group.isSpending {
                totals[envelope.pocket, default: 0] += envelope.netSpending
            }
        }
        return totals.compactMapValues { total in
            let dollars = (total / history.count + 50) / 100 * 100
            return dollars > 0 ? dollars : nil
        }.filter { !scheduled.contains($0.key) && !$0.key.isArchived }
    }

    /// Everyday budgets, plus what the household usually spends beyond its plan. Bills already
    /// listed as obligations count only for the part above their plan.
    private static func everyday(in month: BudgetMonth, amounts: [Pocket: Int]?, obligations: [Obligation],
                                 usual: [Pocket: Int], historyMonths: Int) -> Everyday {
        let listed = Dictionary(obligations.map { ($0.pocket, $0.amount) }) { first, _ in first }
        var pockets = Set(usual.keys)
        for envelope in month.envelopes where envelope.pocket.group.isSpending { pockets.insert(envelope.pocket) }
        if let amounts { pockets.formUnion(amounts.keys.filter(\.group.isSpending)) }
        let lines = pockets.compactMap { pocket -> Everyday.Line? in
            let planned = amounts.map { $0[pocket] ?? 0 } ?? month.planned(pocket)
            let typical = usual[pocket] ?? 0
            let billed = listed[pocket] ?? 0
            let amount = max(planned, typical) - billed
            guard amount > 0 else { return nil }
            let spentBeyondBill = max(0, month.spent(pocket) - billed)
            return Everyday.Line(pocket: pocket, amount: amount, spent: min(amount, spentBeyondBill),
                                 isUsual: typical > planned)
        }.sorted { ($0.amount, $1.pocket.title) > ($1.amount, $0.pocket.title) }
        return Everyday(lines: lines, historyMonths: historyMonths)
    }

    /// A bill has a usual day when one payment made up most of its envelope in each of the last three
    /// months, always within a few days of the same day. Without a finished month, this month decides.
    /// Envelopes such as groceries are spread over the month, and occasional purchases such as household
    /// supplies or a car repair move around, so both stay due by the month's end.
    private static func usualDays(newestPast: [BudgetMonth], current: BudgetMonth, calendar: Calendar) -> [Pocket: Int] {
        let window = newestPast.isEmpty ? [current] : Array(newestPast.prefix(3))
        var votes: [Pocket: [Int]] = [:]
        for (index, month) in window.enumerated() {
            for envelope in month.envelopes where envelope.pocket.group == .essentials {
                let purchases = envelope.transactions.filter(\.isPurchase)
                guard let largest = purchases.max(by: { $0.cents < $1.cents }) else { continue }
                let total = purchases.reduce(0) { $0 + $1.cents }
                var list = votes[envelope.pocket] ?? Array(repeating: 0, count: window.count)
                // A spread-out month, or one without a payment, counts against a usual day.
                list[index] = largest.cents * 2 >= total ? calendar.component(.day, from: largest.date) : 0
                votes[envelope.pocket] = list
            }
        }
        return votes.compactMapValues { days in
            guard let latest = days.first, latest > 0,
                  days.allSatisfy({ $0 > 0 && abs($0 - latest) <= 3 }) else { return nil }
            return latest
        }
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
            // A bill paid in one payment is settled once that payment lands, even if it came in under the plan.
            let paid = max(0, envelope.progress)
            let covered = due != nil && paid * 2 >= amount ? max(paid, amount) : paid
            return Obligation(pocket: pocket, period: month.periodKey, kind: pocket.group == .savings ? .goal : .bill,
                              amount: amount, covered: covered, due: due ?? lastDay,
                              followsUsualDay: due != nil, isEstimate: amounts != nil)
        }.sorted { ($0.due, $0.pocket.title) < ($1.due, $1.pocket.title) }
    }
}
