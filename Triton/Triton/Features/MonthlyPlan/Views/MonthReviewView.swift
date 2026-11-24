import SwiftUI

struct MonthReviewView: View {
    @Environment(\.dismiss) private var dismiss
    let budget: Budget
    let month: BudgetMonth
    @State private var saveError = false

    private var name: String { month.periodKey.formatted(.dateTime.month(.wide)) }

    var body: some View {
        let (totals, rollover) = budget.reviewSummary(for: month)
        let isClosed = month.reviewedTotals == totals
        VStack(alignment: .leading, spacing: 16) {
            Text(isClosed ? "\(month.title) review" : "Review \(month.title)")
                .font(serif(28))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("month-review-title")
            if isClosed {
                Label("Closed", systemImage: "checkmark.circle")
            } else {
                if month.reviewedTotalsData != nil {
                    Text("Totals have changed since you closed this month.")
                        .font(.callout.weight(.semibold))
                }
                Text("Compare this month’s income and purchases with your bank or card app side by side. If anything is missing or duplicated, update it in Income or Transactions before closing.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            expenseSummary(totals)
            PlanIncomeSummary(totals: totals, rollover: rollover)
            Text("Ending balance is available funds minus total expenses. Saving counts money you set aside this month.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if saveError {
                Text("Couldn’t save the review. Check the totals and try again.")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                if isClosed {
                    Button("Reopen \(name)") {
                        if budget.reopenMonth(month) { dismiss() } else { saveError = true }
                    }
                    .accessibilityIdentifier("reopen-month")
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Close \(name)") {
                        if budget.closeMonth(month, reviewing: totals) { dismiss() } else { saveError = true }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("close-month")
                }
            }
        }
        .padding(25)
        .frame(width: 480)
    }

    private func expenseSummary(_ totals: MonthReviewTotals) -> some View {
        let variance = totals.expenseVariance
        let resultColor = variance == 0 ? Ink.text : (variance > 0 ? Ink.forest : Ink.red)
        return VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 9) {
                GridRow {
                    Text("Budget group")
                    Text("Planned").gridColumnAlignment(.trailing)
                    Text("Actual").gridColumnAlignment(.trailing)
                }
                .foregroundStyle(.secondary)
                ForEach(BudgetGroup.planGroups) { group in
                    expenseRow(group.title, amounts: totals[group])
                }
                Divider()
                expenseRow("Total Expenses", amounts: totals.expenses)
                    .fontWeight(.semibold)
            }
            LabeledContent("Budget result") {
                Text(totals.expenseResult)
                    .foregroundStyle(resultColor)
                    .accessibilityIdentifier("review-expense-variance")
            }
            .fontWeight(.semibold)
        }
        .font(.callout)
        .monospacedDigit()
    }

    private func expenseRow(_ name: String, amounts: MonthlyPlanTotals.Amounts) -> some View {
        GridRow {
            Text(name)
            Text(money(amounts.planned)).accessibilityLabel("\(money(amounts.planned)) planned")
            Text(money(amounts.actual)).accessibilityLabel("\(money(amounts.actual)) actual")
        }
    }
}

#if DEBUG
@MainActor
private func reviewPreview(closed: Bool) -> some View {
    let december = Calendar(identifier: .gregorian).date(byAdding: .month, value: 1, to: Budget.sampleDate)!
    let budget = try! Budget(container: TritonSchema.container(inMemory: true), legacyDefaults: nil,
                             sampleHousehold: true, referenceDate: december)
    budget.selectMonth(Budget.sampleDate)
    let month = budget.month
    if closed { _ = budget.closeMonth(month, reviewing: budget.reviewTotals(for: month)) }
    return MonthReviewView(budget: budget, month: month)
}

#Preview("Review over budget") { reviewPreview(closed: false) }
#Preview("Closed month") { reviewPreview(closed: true) }
#endif
