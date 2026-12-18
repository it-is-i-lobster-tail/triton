import SwiftUI

/// Sets how one envelope is planned: a funding strategy for a bill that isn't monthly,
/// or a waterfall rule and date for a savings goal.
struct EnvelopeRuleEditor: View {
    let budget: Budget
    let pocket: Pocket

    var body: some View {
        if pocket.group == .savings {
            GoalRuleForm(budget: budget, pocket: pocket)
        } else {
            BillScheduleForm(budget: budget, pocket: pocket)
        }
    }
}

private func planningPeriod(_ offset: Int, from start: Date) -> Date {
    BudgetPeriod.utc.date(byAdding: .month, value: offset, to: start)!
}

private func planningOffset(_ period: Date, from start: Date) -> Int {
    BudgetPeriod.utc.dateComponents([.month], from: start, to: period).month ?? 0
}

private struct BillScheduleForm: View {
    private enum Funding: String, CaseIterable, Identifiable {
        case even = "Evenly, every month"
        case window = "Starting a few months before"
        case lastMinute = "Mostly the month before"
        case payWhenDue = "Only when it’s due"

        var id: Self { self }
    }

    @Environment(\.dismiss) private var dismiss
    let budget: Budget
    let pocket: Pocket
    private let start: Date
    private let hadSchedule: Bool
    @State private var amount: String
    @State private var dueOffset: Int
    @State private var repeatMonths: Int
    @State private var funding: Funding
    @State private var windowMonths: Int
    @State private var percentBefore: Int
    @State private var reserved: String
    @State private var showError = false

    init(budget: Budget, pocket: Pocket) {
        self.budget = budget
        self.pocket = pocket
        let start = budget.planningStart
        self.start = start
        let existing = budget.currentSchedule(for: pocket)
        hadSchedule = existing != nil
        _amount = State(initialValue: editAmount(existing?.amount ?? budget.currentMonth.planned(pocket)))
        _dueOffset = State(initialValue: existing.map { planningOffset($0.nextDue, from: start) } ?? 3)
        _repeatMonths = State(initialValue: existing?.repeatMonths ?? 0)
        _reserved = State(initialValue: editAmount(existing?.reserved ?? 0))
        var funding = Funding.even, window = 3, percent = 50
        switch existing?.strategy {
        case let .window(months)?:
            funding = .window
            window = months
        case let .lastMinute(share)?:
            funding = .lastMinute
            percent = share
        case .payWhenDue?: funding = .payWhenDue
        default: break
        }
        _funding = State(initialValue: funding)
        _windowMonths = State(initialValue: window)
        _percentBefore = State(initialValue: percent)
    }

    private var strategy: FundingStrategy {
        switch funding {
        case .even: .even
        case .window: .window(months: windowMonths)
        case .lastMinute: .lastMinute(percentBefore: percentBefore)
        case .payWhenDue: .payWhenDue
        }
    }

    private var draft: BillSchedule? {
        guard let cents = parseCents(amount), cents > 0, let saved = parseCents(reserved), saved <= cents else { return nil }
        return BillSchedule(amount: cents, nextDue: planningPeriod(dueOffset, from: start),
                            repeatMonths: repeatMonths > 0 ? repeatMonths : nil, strategy: strategy,
                            reserved: saved, anchor: start)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("How to fund \(pocket.title)").font(serif(26)).padding([.horizontal, .top], 24)
            Text("For a bill that doesn’t come every month. Triton sets money aside ahead of it the way you choose.")
                .font(.callout).foregroundStyle(Ink.muted).padding(.horizontal, 24).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                Section {
                    TextField("Amount", text: $amount, prompt: Text("0.00"))
                        .accessibilityIdentifier("bill-amount")
                    Picker("Next due", selection: $dueOffset) {
                        ForEach(0..<36, id: \.self) { offset in
                            Text(planningMonth(planningPeriod(offset, from: start), year: true)).tag(offset)
                        }
                    }
                    .accessibilityIdentifier("bill-due")
                    Picker("Repeats", selection: $repeatMonths) {
                        Text("Doesn’t repeat").tag(0)
                        ForEach([2, 3, 4, 6, 12], id: \.self) { months in
                            Text(months == 12 ? "Every year" : "Every \(months) months").tag(months)
                        }
                    }
                    .accessibilityIdentifier("bill-repeat")
                }
                Section("Set money aside") {
                    Picker("How", selection: $funding) {
                        ForEach(Funding.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .accessibilityIdentifier("bill-funding")
                    if funding == .window {
                        Stepper("Start \(windowMonths) months before", value: $windowMonths, in: 2...24)
                    }
                    if funding == .lastMinute {
                        Stepper("\(percentBefore)% the month before", value: $percentBefore, in: 10...90, step: 10)
                    }
                    TextField("Already set aside", text: $reserved, prompt: Text("0.00"))
                        .accessibilityIdentifier("bill-reserved")
                }
                Section("What that looks like") {
                    preview
                }
            }
            .formStyle(.grouped)
            if showError { Text("Couldn’t save. Check the amounts and try again.").foregroundStyle(.red).padding(.horizontal, 24) }
            HStack {
                if hadSchedule {
                    Button("Treat as a monthly bill", role: .destructive) {
                        if budget.setBillSchedule(nil, for: pocket) { dismiss() } else { showError = true }
                    }
                    .accessibilityIdentifier("remove-bill-schedule")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let draft else { return }
                    if budget.setBillSchedule(draft, for: pocket) { dismiss() } else { showError = true }
                }
                .keyboardShortcut(.defaultAction).disabled(draft == nil)
                .accessibilityIdentifier("save-bill-schedule")
            }
            .padding(24)
        }
        .frame(width: 480, height: 640)
    }

    @ViewBuilder private var preview: some View {
        if let draft {
            let plan = budget.cashFlowPlan(trying: draft, for: pocket)
            let months = plan.months.prefix(min(12, dueOffset + 1))
            ForEach(months) { month in
                let line = month.setAsides.first { $0.pocket == pocket }
                LabeledContent(planningMonth(month.period, year: true)) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(line.map { $0.amount > 0 ? "\(money($0.amount)) set aside" : "Nothing more to set aside" }
                             ?? "Nothing set aside")
                            .monospacedDigit()
                        Text(month.floorShortfall > 0
                             ? "\(money(month.freeMoney)) free, \(money(month.floorShortfall)) below your floor"
                             : "\(money(month.freeMoney)) free")
                            .font(.caption).monospacedDigit()
                            .foregroundStyle(month.floorShortfall > 0 ? Ink.red : Ink.muted)
                    }
                }
            }
        } else {
            Text("Enter the bill’s amount. What’s already set aside can’t be more than the bill.")
                .foregroundStyle(Ink.muted)
        }
    }
}

private struct GoalRuleForm: View {
    private enum Kind: String, CaseIterable, Identifiable {
        case fixed = "A fixed amount"
        case percent = "A percent of what’s left"
        case remainder = "Whatever’s left"

        var id: Self { self }
    }

    @Environment(\.dismiss) private var dismiss
    let budget: Budget
    let pocket: Pocket
    private let start: Date
    @State private var kind: Kind
    @State private var amount: String
    @State private var percent: Int
    @State private var hasDeadline: Bool
    @State private var deadlineOffset: Int
    @State private var showError = false

    init(budget: Budget, pocket: Pocket) {
        self.budget = budget
        self.pocket = pocket
        let start = budget.planningStart
        self.start = start
        let current = budget.cashFlowPlan.outlook(for: pocket)
        let stored = budget.planningRules.goals[pocket]
        var kind = Kind.fixed, cents = budget.currentMonth.planned(pocket), percent = 10
        switch stored?.rule ?? current?.rule {
        case let .fixed(value)?: cents = value
        case let .percent(value)?:
            kind = .percent
            percent = value
        case .remainder?: kind = .remainder
        case nil: break
        }
        _kind = State(initialValue: kind)
        _amount = State(initialValue: editAmount(cents))
        _percent = State(initialValue: percent)
        _hasDeadline = State(initialValue: stored?.deadline != nil)
        _deadlineOffset = State(initialValue: stored?.deadline.map { max(0, planningOffset($0, from: start)) } ?? 6)
    }

    private var draft: GoalPlan? {
        let rule: GoalRule
        switch kind {
        case .fixed:
            guard let cents = parseCents(amount) else { return nil }
            rule = .fixed(cents)
        case .percent: rule = .percent(percent)
        case .remainder: rule = .remainder
        }
        let deadline = hasDeadline && pocket.goalTarget != nil ? planningPeriod(deadlineOffset, from: start) : nil
        return GoalPlan(rule: rule, deadline: deadline)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(pocket.title) savings rule").font(serif(26)).padding([.horizontal, .top], 24)
            Text("Goals fill in priority order from what’s left after bills and your free money floor.")
                .font(.callout).foregroundStyle(Ink.muted).padding(.horizontal, 24).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                Section {
                    Picker("Each month, save", selection: $kind) {
                        ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .accessibilityIdentifier("goal-rule")
                    if kind == .fixed {
                        TextField("Amount", text: $amount, prompt: Text("0.00"))
                            .accessibilityIdentifier("goal-amount")
                    }
                    if kind == .percent {
                        Stepper("\(percent)% of what the goals above it leave", value: $percent, in: 1...100)
                    }
                }
                Section {
                    if let target = pocket.goalTarget {
                        Toggle("Reach \(money(target)) by a date", isOn: $hasDeadline)
                            .accessibilityIdentifier("goal-has-deadline")
                        if hasDeadline {
                            Picker("By the end of", selection: $deadlineOffset) {
                                ForEach(0..<36, id: \.self) { offset in
                                    Text(planningMonth(planningPeriod(offset, from: start), year: true)).tag(offset)
                                }
                            }
                            .accessibilityIdentifier("goal-deadline")
                        }
                    } else {
                        Text("This goal has no target amount, so there’s no date to meet.")
                            .foregroundStyle(Ink.muted)
                    }
                }
                Section("What that looks like") {
                    preview
                }
            }
            .formStyle(.grouped)
            if showError { Text("Couldn’t save. Check the amount and try again.").foregroundStyle(.red).padding(.horizontal, 24) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let draft else { return }
                    if budget.setGoalPlan(draft, for: pocket) { dismiss() } else { showError = true }
                }
                .keyboardShortcut(.defaultAction).disabled(draft == nil)
                .accessibilityIdentifier("save-goal-rule")
            }
            .padding(24)
        }
        .frame(width: 480, height: 560)
    }

    @ViewBuilder private var preview: some View {
        if let draft {
            let plan = budget.cashFlowPlan(trying: draft, for: pocket)
            if let line = plan.months.first?.allocations.first(where: { $0.pocket == pocket }) {
                LabeledContent(planningMonth(start)) {
                    Text(line.isShort ? "\(money(line.given)) of \(money(line.asked))" : money(line.given))
                        .monospacedDigit()
                }
            }
            if let text = plan.outlook(for: pocket)?.statusText {
                Text(text).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
            let short = plan.months.filter { month in month.shortGoals.contains { $0.pocket == pocket } }
            if !short.isEmpty {
                Text("Gets less than its amount in \(short.map { planningMonth($0.period) }.formatted(.list(type: .and))).")
                    .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("Enter a dollar amount with up to two decimal places.").foregroundStyle(Ink.muted)
        }
    }
}

/// The free money floor and the order goals fill in.
struct PlanRulesEditor: View {
    @Environment(\.dismiss) private var dismiss
    let budget: Budget
    @State private var floor: String
    @State private var order: [Pocket]
    @State private var showError = false

    init(budget: Budget) {
        self.budget = budget
        let rules = budget.planningRules
        _floor = State(initialValue: editAmount(rules.floor))
        _order = State(initialValue: rules.orderedGoals(among: budget.activeEnvelopes.filter { $0.group == .savings }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Plan rules").font(serif(28))
            LabeledContent("Free money floor") {
                HStack(spacing: 5) {
                    Text("$")
                    TextField("Amount", text: $floor).textFieldStyle(.roundedBorder).frame(width: 100)
                        .accessibilityLabel("Free money floor").accessibilityIdentifier("free-money-floor")
                }
            }
            Text("The amount you want left each month that no bill or goal has claimed. Goals give way before it does.")
                .font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            Text("Goal priority").font(.headline).padding(.top, 6)
            Text("Drag to reorder. In a tight month the goals at the bottom get less first.")
                .font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(order) { pocket in
                    Label(pocket.title, systemImage: pocket.symbol)
                }
                .onMove { order.move(fromOffsets: $0, toOffset: $1) }
            }
            .frame(height: CGFloat(max(2, order.count)) * 30 + 16)
            .accessibilityIdentifier("goal-order")
            if showError { Text("Check the amount and try again.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let cents = parseCents(floor) else { return }
                    if budget.setFreeMoneyFloor(cents), budget.setGoalOrder(order) { dismiss() } else { showError = true }
                }
                .keyboardShortcut(.defaultAction).disabled(parseCents(floor) == nil)
                .accessibilityIdentifier("save-plan-rules")
            }
        }
        .padding(25).frame(width: 400)
    }
}

/// One line in the envelope inspector that says how the envelope is planned and opens its rule.
struct PlanningRuleSummary: View {
    let budget: Budget
    let pocket: Pocket
    let edit: () -> Void

    var body: some View {
        let rules = budget.planningRules
        VStack(alignment: .leading, spacing: 4) {
            if pocket.group == .savings {
                let outlook = budget.cashFlowPlan.outlook(for: pocket)
                if let outlook {
                    Text(([outlook.rule.summary] + [outlook.statusText].compactMap { $0 }).joined(separator: " · "))
                        .font(.caption).foregroundStyle(outlook.needsAttention ? Ink.clay : Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Savings rule") { edit() }
                    .buttonStyle(.link).foregroundStyle(Ink.forest).inlineActionHover()
                    .accessibilityIdentifier("edit-envelope-rule")
            } else if let schedule = budget.currentSchedule(for: pocket, rules: rules) {
                Text("\(money(schedule.amount)) due in \(planningMonth(schedule.nextDue, year: true)). \(schedule.strategy.summary).")
                    .font(.caption).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                Button("Change how it’s funded") { edit() }
                    .buttonStyle(.link).foregroundStyle(Ink.forest).inlineActionHover()
                    .accessibilityIdentifier("edit-envelope-rule")
            } else {
                Button("Not a monthly bill?") { edit() }
                    .buttonStyle(.link).foregroundStyle(Ink.forest).inlineActionHover()
                    .accessibilityIdentifier("edit-envelope-rule")
            }
        }
    }
}
