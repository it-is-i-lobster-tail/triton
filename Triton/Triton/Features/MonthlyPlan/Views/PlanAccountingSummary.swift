import SwiftUI

struct PlanAccountingSummary: View {
    let totals: MonthReviewTotals
    let rollover: MonthRollover
    @State private var showsRollover = false

    var body: some View {
        let balance = totals.planBalance(including: rollover)
        let isTentative = rollover.tentativeStatus != nil
        let result = MonthReviewTotals.balanceResult(balance)

        VStack(alignment: .leading, spacing: 12) {
            DisclosureGroup(isExpanded: $showsRollover) {
                Text(rolloverDetail)
                    .font(.callout)
                    .foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            } label: {
                HStack(spacing: 8) {
                    Text("Rollover").font(.headline)
                    Spacer()
                    Text(rollover.displayValue)
                        .font(.callout)
                        .foregroundStyle(Ink.muted)
                        .monospacedDigit()
                }
                .frame(minHeight: 38)
            }
            .disclosureGroupStyle(SectionDisclosureStyle(indent: 20, tint: Ink.rule.opacity(0.55),
                                                        trailingInset: 10, headerID: "month-rollover"))

            Rule()
            HStack(spacing: 8) {
                Text("Grand Total")
                Spacer()
                Text(isTentative ? "\(result) · Tentative" : result)
                    .foregroundStyle(balance == 0 ? Ink.text : (balance > 0 ? Ink.forest : Ink.red))
                    .monospacedDigit()
            }
            .font(.title3.weight(.semibold))
            .padding(.horizontal, 10)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("plan-grand-total")
        }
    }

    private var rolloverDetail: String {
        if let status = rollover.tentativeStatus {
            return "\(status) Grand Total includes this estimate."
        }
        if rollover.confirmedAmount != nil {
            return "Grand Total includes the previous month’s confirmed balance."
        }
        return "No rollover is available from the previous month."
    }
}
