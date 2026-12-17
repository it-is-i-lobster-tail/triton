import Foundation
import SwiftData

extension Budget {
    /// The plan looks at least this many months ahead, and further when a bill or goal date is later.
    static let planningHorizon = 12
    private static let longestHorizon = 36

    var planningRules: PlanningRules {
        _ = planningRevision
        let context = container.mainContext
        var rules = PlanningRules()
        rules.floor = (try? context.fetch(FetchDescriptor<HouseholdPlanRule>()))?.first?.freeMoneyFloor ?? 0
        var priorities: [(priority: Int, pocket: Pocket)] = []
        for row in (try? context.fetch(FetchDescriptor<EnvelopeRule>())) ?? [] {
            guard let pocket = Pocket(rawValue: row.pocketID) else { continue }
            if pocket.group.isSpending, let schedule = row.schedule { rules.bills[pocket] = schedule }
            guard pocket.group == .savings else { continue }
            if let goal = row.goal { rules.goals[pocket] = goal }
            if let priority = row.goalPriority { priorities.append((priority, pocket)) }
        }
        rules.goalOrder = priorities.sorted { $0.priority < $1.priority }.map(\.pocket)
        return rules
    }

    var cashFlowPlan: CashFlowPlan { CashFlowPlan(planningInput(rules: planningRules)) }

    /// The current budget period, which is where every plan starts.
    var planningStart: Date { currentMonth.periodKey }

    @discardableResult
    func setBillSchedule(_ schedule: BillSchedule?, for pocket: Pocket) -> Bool {
        guard pocket.group.isSpending else { return false }
        if let schedule, schedule.amount <= 0 || schedule.reserved < 0 || (schedule.repeatMonths ?? 1) <= 0 { return false }
        return updateRules { rule in rule(pocket).schedule = schedule }
    }

    @discardableResult
    func setGoalPlan(_ plan: GoalPlan?, for pocket: Pocket) -> Bool {
        guard pocket.group == .savings else { return false }
        switch plan?.rule {
        case let .fixed(cents)? where cents < 0: return false
        case let .percent(percent)? where !(1...100).contains(percent): return false
        default: break
        }
        return updateRules { rule in rule(pocket).goal = plan }
    }

    @discardableResult
    func setGoalOrder(_ pockets: [Pocket]) -> Bool {
        updateRules { rule in
            for (priority, pocket) in pockets.enumerated() where pocket.group == .savings {
                rule(pocket).goalPriority = priority
            }
        }
    }

    @discardableResult
    func setFreeMoneyFloor(_ cents: Int) -> Bool {
        guard cents >= 0 else { return false }
        let context = container.mainContext
        do {
            if let row = try context.fetch(FetchDescriptor<HouseholdPlanRule>()).first {
                row.freeMoneyFloor = cents
            } else {
                context.insert(HouseholdPlanRule(freeMoneyFloor: cents))
            }
            try context.save()
            planningRevision += 1
            return true
        } catch {
            context.rollback()
            return false
        }
    }

    private func updateRules(_ change: ((Pocket) -> EnvelopeRule) -> Void) -> Bool {
        let context = container.mainContext
        do {
            var rows = Dictionary(try context.fetch(FetchDescriptor<EnvelopeRule>()).map { ($0.pocketID, $0) }) { first, _ in first }
            change { pocket in
                if let row = rows[pocket.rawValue] { return row }
                let row = EnvelopeRule(pocketID: pocket.rawValue)
                context.insert(row)
                rows[pocket.rawValue] = row
                return row
            }
            try context.save()
            planningRevision += 1
            return true
        } catch {
            context.rollback()
            return false
        }
    }

    /// The months, bills and goals the plan runs over. A month without its own plan repeats the latest one.
    func planningInput(rules: PlanningRules) -> CashFlowPlan.Input {
        let calendar = BudgetPeriod.utc
        let current = currentMonth
        let ordered = months.sorted { $0.periodKey < $1.periodKey }
        let past = ordered.filter { $0.periodKey < current.periodKey }
        func monthsAhead(_ period: Date) -> Int {
            calendar.dateComponents([.month], from: current.periodKey, to: period).month ?? 0
        }
        func amounts(_ month: BudgetMonth) -> [Pocket: Int] {
            Dictionary(month.envelopes.map { ($0.pocket, $0.planned) }) { first, _ in first }
        }
        func plansOutgoing(_ month: BudgetMonth) -> Bool {
            month.envelopes.contains { $0.pocket.group != .income && $0.planned > 0 }
        }
        func plansIncome(_ month: BudgetMonth) -> Bool {
            month.envelopes.contains { $0.pocket.group == .income && $0.planned > 0 }
        }

        let bills = rules.bills
            .compactMap { pocket, schedule in
                schedule.funding(from: current.periodKey).map { CashFlowPlan.BillInput(pocket: pocket, funding: $0) }
            }
            .sorted { $0.pocket.title < $1.pocket.title }
        let scheduled = Set(rules.bills.keys)

        let latest = [current] + past.reversed()
        var outgoing = latest.first(where: plansOutgoing).map(amounts) ?? [:]
        var incoming = latest.first(where: plansIncome).map(amounts) ?? [:]

        let savings = Pocket.allCases.filter { $0.group == .savings }
        let goals = rules.orderedGoals(among: savings).compactMap { pocket -> CashFlowPlan.GoalInput? in
            let envelope = current.envelope(pocket)
            let saved = (envelope?.openingBalance ?? 0) - (envelope?.netSpending ?? 0)
            let contributed = envelope?.contributed ?? 0
            let plan = rules.goals[pocket]
            let usual = outgoing[pocket] ?? 0
            guard plan != nil || usual > 0 || saved != 0 || contributed != 0 || pocket.goalTarget != nil else { return nil }
            return CashFlowPlan.GoalInput(pocket: pocket, rule: plan?.rule ?? .fixed(usual), saved: saved,
                                          contributed: contributed, target: pocket.goalTarget,
                                          deadline: plan?.deadline.map(monthsAhead))
        }

        let furthest = (bills.map(\.funding.firstDue) + goals.compactMap(\.deadline)).max() ?? 0
        let count = min(Self.longestHorizon, max(Self.planningHorizon, furthest + 1))
        var inputs: [CashFlowPlan.MonthInput] = []
        for offset in 0..<count {
            let period = calendar.date(byAdding: .month, value: offset, to: current.periodKey)!
            let stored = ordered.first { $0.periodKey == period }
            var isEstimate = true
            if let stored {
                let ownOutgoing = plansOutgoing(stored), ownIncome = plansIncome(stored)
                if ownOutgoing { outgoing = amounts(stored) }
                if ownIncome { incoming = amounts(stored) }
                isEstimate = (!ownOutgoing && !outgoing.isEmpty) || (!ownIncome && !incoming.isEmpty)
            }
            func total(_ source: [Pocket: Int], _ group: BudgetGroup) -> Int {
                source.reduce(0) { $0 + ($1.key.group == group && !scheduled.contains($1.key) ? $1.value : 0) }
            }
            var income = total(incoming, .income)
            if offset == 0 {
                // Income that has already arrived counts even when it is more than was expected.
                let received = current.envelopes.filter { $0.pocket.group == .income }.reduce(0) { $0 + $1.progress }
                income = max(income, received)
            }
            inputs.append(CashFlowPlan.MonthInput(period: period, income: income, bills: total(outgoing, .essentials),
                                                  everyday: total(outgoing, .flexible), isEstimate: isEstimate))
        }
        return CashFlowPlan.Input(months: inputs, bills: bills, goals: goals, floor: rules.floor)
    }
}

extension Budget {
    /// The stored schedule restated as of the current month, so an edit starts from what is true now.
    func currentSchedule(for pocket: Pocket, rules: PlanningRules? = nil) -> BillSchedule? {
        let start = planningStart
        guard let stored = (rules ?? planningRules).bills[pocket], let funding = stored.funding(from: start),
              let due = BudgetPeriod.utc.date(byAdding: .month, value: funding.firstDue, to: start) else { return nil }
        return BillSchedule(amount: stored.amount, nextDue: due, repeatMonths: stored.repeatMonths,
                            strategy: stored.strategy, reserved: funding.reserved, anchor: start)
    }

    /// The plan as it would be with one envelope's rule replaced. Nothing is saved.
    func cashFlowPlan(trying schedule: BillSchedule?, for pocket: Pocket) -> CashFlowPlan {
        var rules = planningRules
        rules.bills[pocket] = schedule
        return CashFlowPlan(planningInput(rules: rules))
    }

    func cashFlowPlan(trying plan: GoalPlan?, for pocket: Pocket) -> CashFlowPlan {
        var rules = planningRules
        rules.goals[pocket] = plan
        return CashFlowPlan(planningInput(rules: rules))
    }
}
