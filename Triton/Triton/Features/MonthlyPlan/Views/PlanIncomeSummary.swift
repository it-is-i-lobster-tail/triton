import SwiftUI

struct PlanIncomeSummary: View {
    let totals: MonthReviewTotals
    let rollover: MonthRollover

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            LabeledContent("Income received", value: money(totals.income.actual))
                .fontWeight(.semibold)
            LabeledContent("Expected income", value: money(totals.income.planned))
            LabeledContent("Rollover from the Previous Month") {
                Text(rollover.displayValue)
                    .foregroundStyle(amountColor(rollover.amount ?? 0))
                    .accessibilityIdentifier("month-rollover")
            }
            .help(rollover.confirmedAmount == nil ? "" : "Included in available funds.")
            if let explanation = rollover.tentativeExplanation {
                Text(explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LabeledContent("Available funds", value: money(totals.availableFunds))
            Divider()
            LabeledContent("Ending balance") {
                Text(totals.netResult)
                    .foregroundStyle(amountColor(totals.net))
            }
                .font(.headline)
                .fontWeight(.semibold)
                .accessibilityIdentifier("month-net")
        }
        .font(.callout)
        .monospacedDigit()
    }

    private func amountColor(_ amount: Decimal) -> Color {
        guard amount != 0 else { return Ink.text }
        return amount > 0 ? Ink.forest : Ink.red
    }
}
