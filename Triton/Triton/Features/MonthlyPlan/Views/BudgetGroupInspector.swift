import SwiftUI

struct BudgetGroupInspector: View {
    let budget: Budget
    let group: BudgetGroup
    let pockets: [Pocket]
    let close: () -> Void
    let create: () -> Void
    let open: (Pocket) -> Void

    var body: some View {
        let planned = pockets.reduce(0) { $0 + budget.planned($1) }
        let actual = pockets.reduce(0) { $0 + budget.progress($1) }
        let difference = Decimal(planned) - Decimal(actual)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    PocketIcon(symbol: group.symbol, group: group)
                    Spacer()
                    DoneButton(action: close)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("close-inspector")
                }
                Text(group.title).font(serif(30))
                Text(budget.monthTitle)
                    .foregroundStyle(Ink.muted)
                if group != .income {
                    BudgetProgressSummary(actual: actual, planned: planned, group: group)
                } else {
                    LabeledContent(group == .income ? "Expected" : "Planned", value: money(planned))
                    LabeledContent(group.progressLabel.capitalized, value: money(actual))
                    LabeledContent(balanceLabel(difference), value: money(abs(difference)))
                        .fontWeight(.semibold)
                }
                Rule()
                HStack {
                    Text(group == .income ? "Income sources" : "Envelopes").font(.headline)
                    Spacer()
                    Button(group == .income ? "New income source" : "New envelope", systemImage: "plus", action: create)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass).controlSize(.small)
                        .help(group == .income ? "Add an income source" : "Add an envelope")
                        .accessibilityIdentifier("new-envelope")
                }
                ForEach(pockets) { pocket in
                    Button { open(pocket) } label: {
                        HStack {
                            Image(systemName: pocket.symbol).foregroundStyle(group.tint)
                            Text(pocket.title)
                            if pocket.isArchived {
                                Text("Archived").font(.caption).foregroundStyle(Ink.muted)
                            }
                            Spacer()
                            Text(money(budget.progress(pocket))).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverRow())
                    .accessibilityIdentifier("group-pocket-" + pocket.rawValue)
                }
            }
            .padding(20)
        }
    }

    private func balanceLabel(_ difference: Decimal) -> String {
        switch group {
        case .income: difference < 0 ? "Above expectation" : "Still expected"
        case .savings: difference < 0 ? "Above plan" : "Left to save"
        case .essentials, .flexible: difference < 0 ? "Over Budget" : "Left to spend"
        }
    }
}
