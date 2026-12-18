import SwiftUI

enum HomeDestination {
    case transactions
    case cashFlow
    case plan(period: Date, pocket: Pocket?)
}

/// The first page: what is free to spend, what is coming up, where the money went,
/// and how the goals are going. Plan, Accounts and Transactions hold the detail.
struct HomeView: View {
    let budget: Budget
    let open: (HomeDestination) -> Void

    var body: some View {
        let outlook = budget.cashOutlook
        let statuses = goalStatuses
        GeometryReader { proxy in
            let compact = proxy.size.width < 760
            let inset: CGFloat = proxy.size.width < 360 ? 8 : (compact ? 18 : min(74, proxy.size.width * 0.068))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    FreeToSpendSummary(outlook: outlook, compact: compact)
                    Rule().padding(.top, 24).padding(.bottom, 20)
                    if compact {
                        VStack(alignment: .leading, spacing: 28) {
                            ObligationTimeline(outlook: outlook, open: open)
                            SpendingSummary(outlook: outlook, open: open)
                            GoalPaceList(outlook: outlook, statuses: statuses, open: open)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 44) {
                            ObligationTimeline(outlook: outlook, open: open)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 28) {
                                SpendingSummary(outlook: outlook, open: open)
                                GoalPaceList(outlook: outlook, statuses: statuses, open: open)
                            }
                            .frame(width: min(360, proxy.size.width * 0.34))
                        }
                    }
                }
                .padding(.horizontal, inset).padding(.top, compact ? 27 : 24).padding(.bottom, 34)
                .frame(maxWidth: 1050)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("home-content")
        }
    }

    /// Goals with a date say whether the money will be there in time.
    private var goalStatuses: [Pocket: CashFlowPlan.GoalOutlook] {
        let dated = budget.cashFlowPlan.goals.filter { $0.deadline != nil }
        return Dictionary(dated.map { ($0.pocket, $0) }) { first, _ in first }
    }
}

private struct FreeToSpendSummary: View {
    let outlook: CashOutlook
    let compact: Bool

    private var caption: String {
        let end = outlook.monthEnd.formatted(.dateTime.month(.wide).day())
        if let daily = outlook.dailyAllowance {
            var whole = Decimal()
            var exact = daily
            NSDecimalRound(&whole, &exact, -2, .down)
            return "Through \(end), after bills and goals. About \(money(whole)) a day."
        }
        if outlook.freeToSpend < 0 {
            return "You’re \(money(-outlook.freeToSpend)) short of this month’s bills and goals."
        }
        return "Through \(end), after bills and goals."
    }

    var body: some View {
        let free = outlook.freeToSpend
        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            Eyebrow(label: "Free to spend")
            Text(money(free))
                .font(serif(compact ? 46 : 64)).tracking(-2)
                .foregroundStyle(free < 0 ? Ink.red : Ink.forest)
                .accessibilityLabel("\(money(free)) free to spend")
                .accessibilityIdentifier("free-to-spend")
            Text(caption).font(.callout).foregroundStyle(Ink.muted)

            let amounts = [
                ("Left this month", outlook.cash, "home-cash"),
                ("Bills still due", Decimal(outlook.billsDue), "home-bills"),
                ("Goals still to fund", Decimal(outlook.goalsDue), "home-goals")
            ]
            Grid(alignment: .leading, horizontalSpacing: compact ? 14 : 22, verticalSpacing: 3) {
                GridRow {
                    ForEach(amounts.indices, id: \.self) { index in
                        if index > 0 {
                            // An empty caption line keeps the sign level with the amounts.
                            VStack(spacing: 3) {
                                Text("−").font(.title3)
                                Text(" ").font(.caption)
                            }
                            .foregroundStyle(Ink.muted).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(money(amounts[index].1)).font(.title3.weight(.semibold)).monospacedDigit()
                            Text(amounts[index].0).font(.caption).foregroundStyle(Ink.muted)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier(amounts[index].2)
                    }
                }
            }
            .padding(.top, 8)

            let everyday = outlook.months.first?.everyday ?? .none
            if everyday.remaining > 0 && free > 0 {
                Text("About \(money(min(Decimal(everyday.remaining), free))) of it usually goes to everyday spending, like \(names(everyday, limit: 2)).")
                    .font(.caption).foregroundStyle(Ink.muted)
                    .accessibilityIdentifier("home-everyday-note")
            }
            if let note = outlook.rollover.tentativeStatus, let amount = outlook.rollover.amount {
                Text("Includes \(money(amount)) carried over as an estimate. \(note)")
                    .font(.caption).foregroundStyle(Ink.muted)
            }
            if outlook.expectedIncome > 0 {
                Text("\(money(outlook.expectedIncome)) of income is still expected this month and isn’t counted yet.")
                    .font(.caption).foregroundStyle(Ink.muted)
            }
        }
    }
}

private struct ObligationTimeline: View {
    let outlook: CashOutlook
    let open: (HomeDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Coming up")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Cash flow") { open(.cashFlow) }
                    .buttonStyle(.link).foregroundStyle(Ink.forest).inlineActionHover()
                    .accessibilityIdentifier("home-cash-flow")
            }
            Text("Bills and goals are both money you need by a date.")
                .font(.caption).foregroundStyle(Ink.muted).padding(.top, 3)
            ForEach(outlook.months) { month in
                monthSection(month).padding(.top, 18)
            }
        }
    }

    private func monthSection(_ month: CashOutlook.Month) -> some View {
        // This month counts only money already received, so it starts from the figure at the top.
        let onHand = month.spareOnHand
        let leftover = month.isCurrent && onHand >= 0 ? onHand : month.leftover
        let waitsOnIncome = month.isCurrent && onHand < 0 && leftover >= 0
        let name = month.start.formatted(.dateTime.month(.wide))
        return VStack(alignment: .leading, spacing: 4) {
            Button { open(.plan(period: month.period, pocket: nil)) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name).font(.headline)
                    if month.isEstimate {
                        Text("Estimate").font(.caption.weight(.medium)).foregroundStyle(Ink.muted)
                    }
                    Spacer()
                    Text(leftover < 0 ? "\(money(-leftover)) short"
                         : (waitsOnIncome ? "Covered once income arrives" : "Covered, \(money(leftover)) to spare"))
                        .font(.callout.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(leftover < 0 ? Ink.red : Ink.forest)
                }
                .padding(.horizontal, 10).frame(minHeight: 34)
            }
            .buttonStyle(HoverRow())
            .background(Ink.rule.opacity(0.55), in: .rect(cornerRadius: 8))
            .accessibilityIdentifier("home-month-\(month.isCurrent ? "current" : name.lowercased())")
            .help("Open the \(name) plan")

            Text(summary(month)).font(.caption).foregroundStyle(Ink.muted)
                .padding(.horizontal, 10).padding(.top, 2)
            ForEach(month.obligations) { obligation in
                ObligationRow(obligation: obligation) {
                    open(.plan(period: month.period, pocket: obligation.pocket))
                }
            }
            if !month.everyday.lines.isEmpty {
                EverydayRow(month: month) { open(.plan(period: month.period, pocket: nil)) }
            }
            if month.obligations.isEmpty && month.everyday.lines.isEmpty {
                Text("No bills, goals or everyday spending planned.").font(.subheadline).foregroundStyle(Ink.muted)
                    .padding(.horizontal, 10).padding(.vertical, 8)
            }
        }
    }

    private func summary(_ month: CashOutlook.Month) -> String {
        let everyday = month.everyday
        var text: String
        if month.isCurrent {
            let expected = month.expectedIncome > 0 ? " and \(money(month.expectedIncome)) still expected" : ""
            let usual = everyday.remaining > 0 ? " and about \(money(everyday.remaining)) of everyday spending still to come" : ""
            text = "\(money(month.cash)) left\(expected), against \(money(month.owed)) still owed\(usual)."
        } else {
            let usual = everyday.total > 0 ? " and about \(money(everyday.total)) of everyday spending" : ""
            text = "\(money(month.expectedIncome)) expected income, against \(money(month.owed)) in bills and goals\(usual)."
        }
        if month.isEstimate { text += " This month isn’t planned yet, so it repeats your latest plan." }
        if everyday.usesHistory {
            let span = everyday.historyMonths == 1 ? "last month" : "the last \(everyday.historyMonths) months"
            text += " Where you usually spend more than you plan, it uses your average from \(span)."
        }
        return text
    }
}

private struct ObligationRow: View {
    let obligation: Obligation
    let open: () -> Void

    private var subtitle: String {
        let day = obligation.due.formatted(.dateTime.month(.abbreviated).day())
        switch obligation.kind {
        case .goal: return "Goal, by \(day)"
        case .bill: return obligation.followsUsualDay ? "Bill, usually around \(day)" : "Budgeted through \(day)"
        }
    }

    var body: some View {
        let pocket = obligation.pocket
        Button(action: open) {
            HStack(spacing: 11) {
                Image(systemName: pocket.symbol)
                    .foregroundStyle(pocket.group.tint)
                    .frame(width: 30, height: 30)
                    .background(pocket.group.wash, in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pocket.title).font(.system(size: 13, weight: .medium))
                    Text(subtitle).font(.caption).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 6)
                if obligation.isCovered {
                    Label(obligation.kind == .goal ? "Set aside" : "Paid", systemImage: "checkmark")
                        .font(.caption).foregroundStyle(Ink.muted)
                } else {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(money(obligation.remaining)).font(.system(size: 13)).monospacedDigit()
                        if obligation.covered > 0 {
                            Text("of \(money(obligation.amount))").font(.caption).foregroundStyle(Ink.muted)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 10)
        }
        .buttonStyle(HoverRow())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("obligation-\(pocket.rawValue)")
    }
}

/// One row for the month's everyday spending, so the month's total is complete without
/// listing every small budget.
private struct EverydayRow: View {
    let month: CashOutlook.Month
    let open: () -> Void

    var body: some View {
        let everyday = month.everyday
        Button(action: open) {
            HStack(spacing: 11) {
                Image(systemName: "cart")
                    .foregroundStyle(BudgetGroup.flexible.tint)
                    .frame(width: 30, height: 30)
                    .background(BudgetGroup.flexible.wash, in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Everyday spending").font(.system(size: 13, weight: .medium))
                    Text(names(everyday, limit: 3)).font(.caption).foregroundStyle(Ink.muted)
                        .lineLimit(2)
                }
                Spacer(minLength: 6)
                if everyday.remaining == 0 {
                    Label("Spent", systemImage: "checkmark").font(.caption).foregroundStyle(Ink.muted)
                } else {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(money(everyday.remaining)).font(.system(size: 13)).monospacedDigit()
                        if everyday.remaining < everyday.total {
                            Text("of \(money(everyday.total))").font(.caption).foregroundStyle(Ink.muted)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 10)
        }
        .buttonStyle(HoverRow())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("everyday-\(month.isCurrent ? "current" : month.start.formatted(.dateTime.month(.wide)).lowercased())")
        .help(everyday.lines.map { line in
            "\(line.pocket.title): \(money(line.amount))\(line.isUsual ? ", from what you usually spend" : "")"
        }.joined(separator: "\n"))
    }
}

/// The largest envelopes in a month's everyday spending, such as "Dates, Gas and 2 more".
private func names(_ everyday: CashOutlook.Everyday, limit: Int) -> String {
    let titles = everyday.lines.map(\.pocket.title)
    guard titles.count > limit else { return titles.formatted(.list(type: .and)) }
    return titles.prefix(limit).joined(separator: ", ") + " and \(titles.count - limit) more"
}

private struct SpendingSummary: View {
    let outlook: CashOutlook
    let open: (HomeDestination) -> Void

    var body: some View {
        let month = outlook.today.formatted(.dateTime.month(.wide))
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Where it’s going")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("All transactions") { open(.transactions) }
                    .buttonStyle(.link).foregroundStyle(Ink.forest).inlineActionHover()
                    .accessibilityIdentifier("home-transactions")
            }
            Text(outlook.spending.isEmpty ? "No spending recorded in \(month) yet."
                 : "\(money(outlook.spentThisMonth)) spent in \(month).")
                .font(.caption).foregroundStyle(Ink.muted).padding(.top, 3).padding(.bottom, 8)
            ForEach(outlook.spending.prefix(6)) { line in
                let exceeded = line.planned > 0 && line.spent > line.planned
                let total = Double(max(1, line.planned, line.spent))
                Button { open(.plan(period: outlook.months[0].period, pocket: line.pocket)) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(line.pocket.title).font(.system(size: 13, weight: .medium))
                            Spacer(minLength: 6)
                            Text(line.planned > 0 ? "\(money(line.spent)) of \(money(line.planned))" : money(line.spent))
                                .font(.caption).monospacedDigit()
                                .foregroundStyle(exceeded ? Ink.red : Ink.muted)
                        }
                        ProgressView(value: Double(max(0, line.spent)), total: total)
                            .tint(exceeded ? Ink.red : line.pocket.group.tint)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 6).padding(.horizontal, 3)
                }
                .buttonStyle(HoverRow())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("spending-\(line.pocket.rawValue)")
            }
        }
    }
}

private struct GoalPaceList: View {
    let outlook: CashOutlook
    let statuses: [Pocket: CashFlowPlan.GoalOutlook]
    let open: (HomeDestination) -> Void

    var body: some View {
        if !outlook.goals.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Goals")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)
                ForEach(outlook.goals) { goal in
                    Button { open(.plan(period: outlook.months[0].period, pocket: goal.pocket)) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(goal.pocket.title).font(.system(size: 13, weight: .medium))
                                Spacer(minLength: 6)
                                Text(goal.target.map { "\(money(goal.saved)) of \(money($0))" } ?? money(goal.saved))
                                    .font(.caption).monospacedDigit().foregroundStyle(Ink.muted)
                            }
                            if let target = goal.target, target > 0 {
                                ProgressView(value: Double(max(0, min(goal.saved, target))), total: Double(target))
                                    .tint(goal.pocket.group.tint)
                                    .accessibilityHidden(true)
                            }
                            let status = statuses[goal.pocket]
                            Text(status?.statusText ?? pace(goal)).font(.caption)
                                .foregroundStyle(status?.needsAttention == true ? Ink.clay : Ink.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 6).padding(.horizontal, 3)
                    }
                    .buttonStyle(HoverRow())
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("goal-\(goal.pocket.rawValue)")
                }
            }
        }
    }

    private func pace(_ goal: CashOutlook.GoalPace) -> String {
        if goal.isReached { return "Reached" }
        guard goal.monthlyPace > 0 else { return "Nothing is planned for this goal each month." }
        let rate = "At \(money(goal.monthlyPace)) a month"
        guard let reached = goal.reached else { return "\(rate)." }
        return "\(rate), you’ll get there in \(reached.formatted(.dateTime.month(.wide).year()))."
    }
}

#if DEBUG
#Preview {
    @Previewable @State var budget = Budget.inMemory(sampleHousehold: true)

    HomeView(budget: budget) { _ in }
        .frame(width: 1040, height: 690)
        .background(Ink.paper)
}
#endif
