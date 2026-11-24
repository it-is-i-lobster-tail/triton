import SwiftUI

struct BudgetProgressSummary: View {
    let actual: Int
    let planned: Int
    let group: BudgetGroup
    private let barHeight: CGFloat = 9

    var body: some View {
        let isSaving = group == .savings
        let exceeded = actual > planned
        let scale = Double(max(1, planned, actual))
        let withinPlan = Double(max(0, min(actual, planned))) / scale
        let overPlan = exceeded ? Double(actual - planned) / scale : 0
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .bottom, spacing: 8) {
                VStack(spacing: 7) {
                    ProgressAmountLayout(fill: withinPlan + overPlan) {
                        Text(money(actual))
                            .fontWeight(.semibold)
                            .accessibilityLabel("\(money(actual)) \(group.progressLabel)")
                    }
                    progressBar(withinPlan: withinPlan, overPlan: overPlan)
                }
                Text(money(planned))
                    .foregroundStyle(Ink.muted)
                    .accessibilityLabel("\(money(planned)) planned")
                    .fixedSize(horizontal: true, vertical: false)
                    .alignmentGuide(.bottom) { $0[VerticalAlignment.center] + barHeight / 2 }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .font(.callout)
            .monospacedDigit()
            let balanceLabel = isSaving
                ? (exceeded ? "Saved above plan" : "Left to save")
                : (exceeded ? "Over Budget" : "Left to spend")
            Text("\(balanceLabel)  \(money(abs(Decimal(planned) - Decimal(actual))))")
                .font(.callout.weight(.semibold))
                .foregroundStyle(exceeded ? group.abovePlanColor : Ink.text)
        }
        .accessibilityElement(children: .combine)
    }
    private func progressBar(withinPlan: Double, overPlan: Double) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                group.tint.frame(width: geometry.size.width * withinPlan)
                group.abovePlanColor.frame(width: geometry.size.width * overPlan)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.rule)
            .clipShape(Capsule())
        }
        .frame(height: barHeight)
        .accessibilityHidden(true)
    }
}

private struct ProgressAmountLayout: Layout {
    let fill: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(proposal)
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let proposal = ProposedViewSize(width: bounds.width, height: nil)
        let size = subviews[0].sizeThatFits(proposal)
        let x = max(0, min(bounds.width - size.width, bounds.width * fill - size.width / 2))
        subviews[0].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(size))
    }
}
