import SwiftUI

/// One month drawn as the planning pass: income at the top, then bills, set-asides,
/// the free money floor and each goal in priority order.
struct CashFlowView: View {
    let budget: Budget
    let month: BudgetMonth
    let present: (PlanSheet) -> Void

    var body: some View {
        let plan = budget.cashFlowPlan
        let rules = budget.planningRules
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let flow = plan.month(month.periodKey) {
                    header(flow)
                    notices(flow, plan: plan, rules: rules)
                    FlowSteps(month: flow) { present(.envelopeRule($0)) }
                        .padding(.top, 18)
                } else {
                    ContentUnavailableView(
                        "The cash flow plan looks ahead", systemImage: "calendar.badge.clock",
                        description: Text("\(month.title) has passed. The plan starts in \(planningMonth(budget.planningStart)).")
                    )
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                }
                if !plan.goals.isEmpty {
                    Rule().padding(.vertical, 22)
                    goalSection(plan)
                }
                Rule().padding(.vertical, 22)
                comingMonths(plan)
            }
            .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 34)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("cash-flow")
    }

    private func header(_ flow: CashFlowPlan.Month) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(label: "Where \(planningMonth(flow.period))’s money goes")
                Text(money(flow.freeMoney))
                    .font(serif(46)).tracking(-1.5)
                    .foregroundStyle(flow.floorShortfall > 0 ? Ink.red : Ink.forest)
                    .accessibilityLabel("\(money(flow.freeMoney)) free money")
                    .accessibilityIdentifier("cash-flow-free")
                Text(caption(flow)).font(.callout).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 8) {
                Button("Plan rules") { present(.planRules) }
                    .accessibilityIdentifier("plan-rules")
                Menu("Add a bill that isn’t monthly") {
                    ForEach(unscheduledBills) { pocket in
                        Button(pocket.title) { present(.envelopeRule(pocket)) }
                    }
                }
                .fixedSize()
                .controlHoverHighlight()
                .accessibilityIdentifier("add-bill-schedule")
            }
        }
    }

    private var unscheduledBills: [Pocket] {
        let scheduled = budget.planningRules.bills
        return budget.activeEnvelopes.filter { $0.group.isSpending && scheduled[$0] == nil }
    }

    private func caption(_ flow: CashFlowPlan.Month) -> String {
        var parts = [flow.floor > 0 ? "Free money, against a floor of \(money(flow.floor))."
                                    : "Free money, after bills and goals."]
        if flow.everyday > 0 { parts.append("\(money(flow.everyday)) of it is budgeted for everyday spending.") }
        if flow.isEstimate { parts.append("This month isn’t planned yet, so it repeats your latest plan.") }
        return parts.joined(separator: " ")
    }

    @ViewBuilder
    private func notices(_ flow: CashFlowPlan.Month, plan: CashFlowPlan, rules: PlanningRules) -> some View {
        if flow.billShortfall > 0 {
            notice("Bills are \(money(flow.billShortfall)) more than this month’s income.")
        } else if flow.floorShortfall > 0 {
            notice("Free money is \(money(flow.floorShortfall)) below your floor, even with every goal paused.")
        }
        ForEach(plan.suggestions.filter { $0.month == flow.period }) { suggestion in
            if case let .window(months) = suggestion.strategy {
                HStack(alignment: .firstTextBaseline) {
                    Text("Starting \(suggestion.pocket.title) \(months) months ahead keeps \(planningMonth(suggestion.month)) above the floor.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Start earlier") { apply(suggestion, rules: rules) }
                        .accessibilityIdentifier("apply-suggestion-\(suggestion.pocket.rawValue)")
                }
                .padding(.top, 10)
            }
        }
    }

    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.callout).foregroundStyle(Ink.red).padding(.top, 14)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func apply(_ suggestion: CashFlowPlan.Suggestion, rules: PlanningRules) {
        guard var schedule = budget.currentSchedule(for: suggestion.pocket, rules: rules) else { return }
        schedule.strategy = suggestion.strategy
        budget.setBillSchedule(schedule, for: suggestion.pocket)
    }

    private func goalSection(_ plan: CashFlowPlan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Goals, by their dates")
                .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text("A goal is on track when the money will be there by its date, however uneven the months are.")
                .font(.caption).foregroundStyle(Ink.muted).padding(.top, 3).padding(.bottom, 8)
            ForEach(plan.goals.enumerated(), id: \.element.pocket) { index, goal in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(index + 1). \(goal.pocket.title)").font(.system(size: 13, weight: .medium))
                        Text(goalDetail(goal)).font(.caption)
                            .foregroundStyle(goal.needsAttention ? Ink.clay : Ink.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if case let .catchingUp(monthly) = goal.status {
                        Button("Save \(money(monthly)) a month") {
                            budget.setGoalPlan(GoalPlan(rule: .fixed(monthly), deadline: goal.deadline), for: goal.pocket)
                        }
                        .accessibilityIdentifier("catch-up-\(goal.pocket.rawValue)")
                    }
                    Button("Edit rule") { present(.envelopeRule(goal.pocket)) }
                        .buttonStyle(.link).foregroundStyle(Ink.forest).inlineActionHover()
                        .accessibilityIdentifier("edit-goal-rule-\(goal.pocket.rawValue)")
                }
                .padding(.vertical, 7)
            }
        }
    }

    private func goalDetail(_ goal: CashFlowPlan.GoalOutlook) -> String {
        let saved = goal.target.map { "\(money(goal.saved)) of \(money($0))" } ?? "\(money(goal.saved)) saved"
        return ([goal.rule.summary, saved] + [goal.statusText].compactMap { $0 }).joined(separator: " · ")
    }

    private func comingMonths(_ plan: CashFlowPlan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("The months ahead")
                .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                .padding(.bottom, 8)
            ForEach(plan.months) { flow in
                let canOpen = budget.months.contains { $0.periodKey == flow.period }
                Button {
                    if canOpen { budget.selectMonth(flow.period) }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(planningMonth(flow.period, year: true)).font(.system(size: 13, weight: .medium))
                            .frame(width: 130, alignment: .leading)
                        Text(monthNote(flow)).font(.caption)
                            .foregroundStyle(flow.isTight ? Ink.clay : Ink.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text("\(money(flow.freeMoney)) free").font(.system(size: 13)).monospacedDigit()
                            .foregroundStyle(flow.floorShortfall > 0 ? Ink.red : Ink.text)
                    }
                    .padding(.vertical, 6).padding(.horizontal, 6)
                }
                .buttonStyle(HoverRow())
                .disabled(!canOpen)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func monthNote(_ flow: CashFlowPlan.Month) -> String {
        var notes: [String] = []
        if flow.billShortfall > 0 {
            notes.append("Bills are \(money(flow.billShortfall)) over income")
        } else if flow.floorShortfall > 0 {
            notes.append("\(money(flow.floorShortfall)) below the floor")
        }
        for bill in flow.setAsides where bill.isDue {
            notes.append("\(bill.pocket.title) \(money(bill.billAmount)) due")
        }
        let short = flow.shortGoals.map(\.pocket.title)
        if !short.isEmpty { notes.append("less for \(short.formatted(.list(type: .and)))") }
        return notes.joined(separator: " · ")
    }
}

private struct FlowSteps: View {
    struct Step: Identifiable {
        let id: String
        let title: String
        let detail: String
        let low: Int
        let high: Int
        let amount: Int
        let tint: Color
        var pocket: Pocket?
        var isStrong = false
    }

    let month: CashFlowPlan.Month
    let open: (Pocket) -> Void

    private var steps: [Step] {
        var level = month.income
        var steps = [Step(id: "income", title: "Income", detail: "Expected this month", low: 0, high: level,
                          amount: level, tint: BudgetGroup.income.tint)]
        func take(_ amount: Int) -> (low: Int, high: Int) {
            let high = level
            level -= amount
            return (level, high)
        }
        let bills = take(month.bills)
        steps.append(Step(id: "bills", title: "Monthly bills", detail: "Always paid, never flex",
                          low: bills.low, high: bills.high, amount: month.bills, tint: BudgetGroup.essentials.tint))
        for bill in month.setAsides {
            let range = take(bill.amount)
            steps.append(Step(id: "bill-\(bill.pocket.rawValue)",
                              title: bill.isDue ? bill.pocket.title : "\(bill.pocket.title) set-aside",
                              detail: bill.summary, low: range.low, high: range.high, amount: bill.amount,
                              tint: BudgetGroup.essentials.tint, pocket: bill.pocket))
        }
        if month.floor > 0 {
            let range = take(month.floorHeld)
            steps.append(Step(id: "floor", title: "Free money", detail: "The floor you protect",
                              low: range.low, high: range.high, amount: month.floorHeld, tint: Ink.forest,
                              isStrong: true))
        }
        for (index, goal) in month.allocations.enumerated() {
            let range = take(goal.given)
            let short = goal.isShort ? " · \(money(goal.given)) of \(money(goal.asked))" : ""
            steps.append(Step(id: "goal-\(goal.pocket.rawValue)", title: "\(index + 1). \(goal.pocket.title)",
                              detail: goal.rule.summary + short, low: range.low, high: range.high,
                              amount: goal.given, tint: BudgetGroup.savings.tint, pocket: goal.pocket))
        }
        if month.unclaimed > 0 || month.floor == 0 {
            let range = take(month.unclaimed)
            steps.append(Step(id: "unclaimed", title: month.floor > 0 ? "Also free" : "Free money",
                              detail: "Not claimed by any goal", low: range.low, high: range.high,
                              amount: month.unclaimed, tint: Ink.forest, isStrong: month.floor == 0))
        }
        return steps
    }

    var body: some View {
        let scale = max(1, month.income, month.bills + month.setAsideTotal)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(steps) { step in
                if let pocket = step.pocket {
                    Button { open(pocket) } label: { row(step, scale: scale) }
                        .buttonStyle(HoverRow())
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("flow-\(step.id)")
                        .help("Change how \(pocket.title) is planned")
                } else {
                    row(step, scale: scale)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("flow-\(step.id)")
                }
            }
        }
    }

    private func row(_ step: Step, scale: Int) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title).font(.system(size: 13, weight: step.isStrong ? .semibold : .medium))
                Text(step.detail).font(.caption).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 220, alignment: .leading)
            FlowBar(low: step.low, high: step.high, scale: scale, tint: step.tint)
            Text(money(step.amount)).font(.system(size: 13, weight: step.isStrong ? .semibold : .regular))
                .monospacedDigit().frame(width: 84, alignment: .trailing)
        }
        .padding(.vertical, 6).padding(.horizontal, 6)
    }
}

/// A bar that starts where the step above it ended.
private struct FlowBar: View {
    let low: Int
    let high: Int
    let scale: Int
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / CGFloat(scale)
            let start = CGFloat(max(0, low)) * unit
            let width = CGFloat(max(0, high) - max(0, low)) * unit
            RoundedRectangle(cornerRadius: 4)
                .fill(tint.opacity(0.78))
                .frame(width: max(2, width), height: 14)
                .offset(x: min(start, max(0, proxy.size.width - 2)))
                .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}

#if DEBUG
#Preview {
    @Previewable @State var budget = Budget.inMemory(sampleHousehold: true)

    CashFlowView(budget: budget, month: budget.currentMonth) { _ in }
        .frame(width: 860, height: 690)
        .background(Ink.paper)
}
#endif
