import AppKit
import SwiftUI

struct MonthlyPlan: View {
    let month: BudgetMonth
    let isPlanning: Bool
    let rollover: MonthRollover
    let orderedEnvelopes: [Pocket]
    let saveEnvelopeOrder: ([Pocket]) -> Void
    let expanded: Set<BudgetGroup>
    let selection: Pocket?
    var focusedPocket: FocusState<Pocket?>.Binding?
    let open: (Pocket) -> Void
    let openReview: (() -> Void)?
    let setExpanded: (BudgetGroup, Bool) -> Void

    private var monthIllustration: Image {
        let calendar = Calendar(identifier: .gregorian)
        let year = calendar.component(.year, from: month.start)
        let monthNumber = calendar.component(.month, from: month.start)
        let name = String(format: "PlanCalendar%04ld-%02ld", year, monthNumber)
        if let illustration = NSImage(named: NSImage.Name(name)) {
            return Image(nsImage: illustration)
        }
        return Image(.windowsill)
    }

    var body: some View {
        let totals = MonthlyPlanTotals(month: month, groups: BudgetGroup.planGroups)
        let income = MonthlyPlanTotals(month: month, groups: [.income])
        let review = MonthReviewTotals(plan: totals, income: income.total, rollover: rollover.confirmedAmount)
        let monthlyAllowance = totals.allowance
        GeometryReader { proxy in
            let compact = proxy.size.width < 650
            let inset: CGFloat = proxy.size.width < 360 ? 8 : (compact ? 18 : min(74, proxy.size.width * 0.068))
            let tableWidth = min(1050, proxy.size.width) - inset * 2
            let numberWidth: CGFloat = compact ? min(102, max(42, tableWidth * 0.15)) : 108
            let percentWidth: CGFloat = tableWidth < 320 ? 48 : (compact ? 58 : 82)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                            if isPlanning {
                                Eyebrow(label: "Planning")
                            }
                            Text(month.title)
                                .font(serif(compact ? 35 : 51)).tracking(-1.8)
                                .foregroundStyle(Ink.text).fixedSize()
                                .accessibilityIdentifier("plan-month-title")
                            HStack(spacing: 8) {
                                Text("Monthly allowance")
                                    .foregroundStyle(Ink.muted)
                                Text(money(monthlyAllowance))
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                            }
                            .font(.callout)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("monthly-allowance")
                            if let openReview {
                                reviewAction(totals: review, open: openReview)
                            }
                        }
                        Spacer(minLength: 4)
                        if !compact {
                            monthIllustration.resizable().scaledToFit()
                                .frame(width: min(proxy.size.width * 0.25, 235), height: 151)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.bottom, compact ? 25 : 22)

                    sectionHeading("Expenses", group: .essentials, numberWidth: numberWidth, percentWidth: percentWidth)
                    ForEach(BudgetGroup.spendingGroups) { group in
                        groupDisclosure(group, totals: totals, compact: compact,
                                        numberWidth: numberWidth, percentWidth: percentWidth)
                    }
                    sectionTotal("Total Expenses", review.spending, group: .essentials, allowance: monthlyAllowance,
                                 numberWidth: numberWidth, percentWidth: percentWidth)

                    sectionDivider
                    sectionHeading("Savings", group: .savings, numberWidth: numberWidth, percentWidth: percentWidth)
                    groupDisclosure(.savings, title: "Savings envelopes", totals: totals, compact: compact,
                                    numberWidth: numberWidth, percentWidth: percentWidth)
                    sectionTotal("Total Savings", review[.savings], group: .savings, allowance: monthlyAllowance,
                                 numberWidth: numberWidth, percentWidth: percentWidth)

                    sectionDivider
                    sectionHeading("Income", group: .income, numberWidth: numberWidth, percentWidth: percentWidth)
                    groupDisclosure(.income, title: "Income sources", totals: income, compact: compact,
                                    numberWidth: numberWidth, percentWidth: percentWidth)
                    sectionTotal("Total Income", review.income, group: .income, allowance: monthlyAllowance,
                                 numberWidth: numberWidth, percentWidth: percentWidth)

                    sectionDivider
                    PlanAccountingSummary(totals: review, rollover: rollover)
                }
                .padding(.horizontal, inset).padding(.top, compact ? 27 : 24).padding(.bottom, 34)
                .frame(maxWidth: 1050)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("plan-month-content")
        }
    }

    private var sectionDivider: some View {
        Rule().padding(.top, 22).padding(.bottom, 18)
    }

    private func sectionHeading(_ title: String, group: BudgetGroup, numberWidth: CGFloat,
                                percentWidth: CGFloat) -> some View {
        let actual = switch group {
        case .savings: "Saved"
        case .income: "Received"
        default: "Actual"
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Ink.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            columnHeading(actual, width: numberWidth)
            columnHeading(group == .income ? "Expected" : "Planned", width: numberWidth)
            if group == .income {
                Color.clear.frame(width: numberWidth, height: 0).accessibilityHidden(true)
                Color.clear.frame(width: percentWidth, height: 0).accessibilityHidden(true)
            } else {
                columnHeading("Remaining", width: numberWidth)
                columnHeading("% of budget", width: percentWidth)
                    .help("Planned amount as a share of the monthly allowance")
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(Ink.muted)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    private func sectionTotal(_ title: String, _ amounts: MonthlyPlanTotals.Amounts, group: BudgetGroup,
                              allowance: Int, numberWidth: CGFloat, percentWidth: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer()
            amountColumns(actual: amounts.actual, planned: amounts.planned, group: group,
                          monthlyAllowance: allowance, numberWidth: numberWidth, percentWidth: percentWidth)
        }
        .font(.callout)
        .fontWeight(.semibold)
        .monospacedDigit()
        .padding(.horizontal, 10)
        .padding(.top, 10)
    }

    private func groupDisclosure(_ group: BudgetGroup, title: String? = nil, totals: MonthlyPlanTotals, compact: Bool,
                                 numberWidth: CGFloat, percentWidth: CGFloat) -> some View {
        let monthlyAllowance = totals.allowance
        let planned = totals.groups[group]?.planned ?? 0
        let actual = totals.groups[group]?.actual ?? 0
        return DisclosureGroup(isExpanded: Binding(
            get: { expanded.contains(group) },
            set: { setExpanded(group, $0) }
        )) {
            let pockets = month.visibleEnvelopes(orderedEnvelopes.filter { $0.group == group })
            envelopeRows(pockets, allowsReordering: group != .income) { pocket in
                let pocketPlanned = totals.pockets[pocket]?.planned ?? 0
                let pocketActual = totals.pockets[pocket]?.actual ?? 0
                let button = Button { open(pocket) } label: {
                    HStack(spacing: 8) {
                        HStack(spacing: compact ? 6 : 10) {
                            Image(systemName: pocket.symbol).foregroundStyle(group.tint)
                                .frame(width: 17)
                            Text(pocket.title).lineLimit(2)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .medium)).foregroundStyle(Ink.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        amountColumns(actual: pocketActual, planned: pocketPlanned, group: group,
                                      monthlyAllowance: monthlyAllowance, numberWidth: numberWidth,
                                      percentWidth: percentWidth)
                    }.font(.system(size: 13)).monospacedDigit()
                        .padding(.leading, compact ? 0 : 25).padding(.trailing, 10)
                        .padding(.vertical, 10)
                        .background(selection == pocket ? group.wash : group.wash.opacity(0.25),
                                    in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(HoverRow())
                .accessibilityAddTraits(selection == pocket ? .isSelected : [])
                .accessibilityLabel(pocket.title)
                .accessibilityValue(envelopeSummary(actual: pocketActual, planned: pocketPlanned,
                                                    group: group, monthlyAllowance: monthlyAllowance))
                .accessibilityIdentifier("envelope-" + pocket.rawValue)
                if let focusedPocket {
                    button.focused(focusedPocket, equals: pocket)
                } else {
                    button
                }
            }
            Color.clear.frame(height: 8).accessibilityHidden(true)
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: compact ? 7 : 15) {
                    if !compact {
                        PocketIcon(symbol: group.symbol, group: group)
                    }
                    Text(title ?? group.title)
                        .font(.system(size: compact ? 14 : 18, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                amountColumns(actual: actual, planned: planned, group: group,
                              monthlyAllowance: monthlyAllowance, numberWidth: numberWidth,
                              percentWidth: percentWidth)
            }.font(.system(size: compact ? 16 : 20, weight: .regular, design: .rounded))
                .monospacedDigit()
                .frame(minHeight: compact ? 42 : 56)
        }
        .disclosureGroupStyle(SectionDisclosureStyle(indent: 20, tint: group.wash,
                                                    trailingInset: 10, headerID: "open-" + group.rawValue))
    }

    private func reviewAction(totals: MonthReviewTotals, open: @escaping () -> Void) -> some View {
        let isClosed = month.reviewedTotals == totals
        let name = month.periodKey.formatted(.dateTime.month(.wide))
        return HStack(spacing: 10) {
            Button(isClosed ? "View \(name) review" : "Review \(name)", action: open)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("review-month")
            if month.reviewedTotalsData != nil {
                Label(isClosed ? "Closed" : "Review needed", systemImage: isClosed ? "checkmark.circle" : "clock.arrow.circlepath")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("month-review-status")
            }
        }
    }

    @ViewBuilder
    private func envelopeRows<Row: View>(_ pockets: [Pocket], allowsReordering: Bool,
                                         @ViewBuilder row: @escaping (Pocket) -> Row) -> some View {
        if allowsReordering {
            VStack(spacing: 4) {
                ForEach(pockets, content: row).reorderable()
            }
            .reorderContainer(for: Pocket.self) { difference in
                let moving = pockets.filter { difference.sources.contains($0.id) }
                guard !moving.isEmpty else { return }
                var reordered = pockets.filter { !moving.contains($0) }
                switch difference.destination.position {
                case .before(let destination):
                    guard let index = reordered.firstIndex(where: { $0.id == destination }) else { return }
                    reordered.insert(contentsOf: moving, at: index)
                case .end:
                    reordered.append(contentsOf: moving)
                }
                saveEnvelopeOrder(reordered)
            }
        } else {
            VStack(spacing: 4) {
                ForEach(pockets, content: row)
            }
        }
    }

    private func budgetShare(_ planned: Int, allowance: Int) -> String {
        guard allowance > 0 else { return "—" }
        return (Double(planned) / Double(allowance)).formatted(.percent.precision(.fractionLength(0...1)))
    }

    private func shareDescription(_ planned: Int, allowance: Int) -> String {
        allowance > 0 ? "\(budgetShare(planned, allowance: allowance)) of budget" : "No monthly allowance"
    }

    private func budgetShareCell(_ planned: Int, total: Int, width: CGFloat) -> some View {
        let percentage = budgetShare(planned, allowance: total)
        return Text(percentage)
            .font(.callout)
            .foregroundStyle(Ink.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: width, alignment: .trailing)
            .accessibilityLabel(shareDescription(planned, allowance: total))
    }

    private func columnHeading(_ title: String, width: CGFloat) -> some View {
        Text(title)
            .multilineTextAlignment(.trailing)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .frame(width: width, alignment: .trailing)
    }

    @ViewBuilder
    private func amountColumns(actual: Int, planned: Int, group: BudgetGroup, monthlyAllowance: Int,
                               numberWidth: CGFloat, percentWidth: CGFloat) -> some View {
        moneyCell(money(actual), width: numberWidth)
            .accessibilityLabel("\(money(actual)) \(group.progressLabel)")
        moneyCell(money(planned), width: numberWidth)
            .accessibilityLabel("\(money(planned)) \(group == .income ? "expected" : "planned")")
        if group == .income {
            Color.clear.frame(width: numberWidth, height: 0).accessibilityHidden(true)
            Color.clear.frame(width: percentWidth, height: 0).accessibilityHidden(true)
        } else {
            moneyCell(remainingAmount(actual: actual, planned: planned, group: group), width: numberWidth,
                      color: actual > planned ? group.abovePlanColor : Ink.text)
            budgetShareCell(planned, total: monthlyAllowance, width: percentWidth)
        }
    }

    private func moneyCell(_ amount: String, width: CGFloat, color: Color = Ink.text) -> some View {
        Text(amount)
            .font(.callout)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: width, alignment: .trailing)
    }

    private func remainingAmount(actual: Int, planned: Int, group: BudgetGroup) -> String {
        if group == .savings, actual > planned { return "+" + money(actual - planned) }
        return money(Decimal(planned) - Decimal(actual))
    }

    private func envelopeSummary(actual: Int, planned: Int, group: BudgetGroup, monthlyAllowance: Int) -> String {
        if group == .income { return "\(money(planned)) expected, \(money(actual)) received" }
        let summary = "\(money(planned)) planned, \(money(actual)) \(group.progressLabel)"
        let remaining = remainingAmount(actual: actual, planned: planned, group: group)
        let balanceLabel = group == .savings && actual > planned ? "above plan" : "remaining"
        return summary + ", \(remaining) \(balanceLabel), " + shareDescription(planned, allowance: monthlyAllowance)
    }
}
