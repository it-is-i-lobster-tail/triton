import SwiftUI

struct PlanEditor: View {
    enum Mode { case plan, save }
    @Environment(\.dismiss) private var dismiss
    let budget: Budget
    let mode: Mode
    @State private var pocket: Pocket
    @State private var amount: String
    @State private var showError = false

    init(budget: Budget, pocket: Pocket, mode: Mode) {
        self.budget = budget
        self.mode = mode
        _pocket = State(initialValue: pocket)
        switch mode {
        case .plan: _amount = State(initialValue: editAmount(budget.planned(pocket)))
        case .save: _amount = State(initialValue: editAmount(budget.planned(pocket) - budget.progress(pocket)))
        }
    }

    private var cents: Int? { parseCents(amount) }
    private var maximum: Int {
        switch mode {
        case .plan: max(0, budget.available) + budget.planned(pocket)
        case .save: budget.planned(pocket) - budget.progress(pocket)
        }
    }
    private var minimum: Int {
        mode != .plan ? 1 : (pocket.group == .savings ? budget.progress(pocket) : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(title).font(serif(28))
            if mode != .save {
                Picker("Envelope", selection: $pocket) {
                    ForEach(planChoices) { Text($0.title).tag($0) }
                }.accessibilityIdentifier("planning-pocket")
                .onChange(of: pocket) { _, chosen in
                    if mode == .plan { amount = editAmount(budget.planned(chosen)) }
                }
            } else { Label(pocket.title, systemImage: pocket.symbol).foregroundStyle(pocket.group.tint) }
            LabeledContent(amountLabel) {
                HStack(spacing: 5) {
                    Text("$")
                    TextField("Amount", text: $amount).textFieldStyle(.roundedBorder).frame(width: 100)
                        .accessibilityLabel(amountLabel).accessibilityIdentifier("plan-amount")
                }
            }
            Text(feedback).font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            if showError { Text("Check the amount and try again.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(mode == .plan ? "Save plan" : title) {
                    guard let cents else { return }
                    let saved: Bool
                    switch mode {
                    case .plan: saved = budget.changePlan(to: cents, for: pocket)
                    case .save: saved = budget.contribute(cents, to: pocket)
                    }
                    if saved { dismiss() } else { showError = true }
                }.keyboardShortcut(.defaultAction).disabled(cents.map { $0 < minimum || $0 > maximum } ?? true)
                    .accessibilityIdentifier("commit-plan")
            }
        }.padding(25).frame(width: 365)
    }

    private var planChoices: [Pocket] {
        let choices = budget.activeEnvelopes.filter { $0.group != .income }
        return choices.contains(pocket) ? choices : choices + [pocket]
    }

    private var title: String {
        switch mode { case .plan: "Edit envelope plan"; case .save: "Set money aside" }
    }

    private var amountLabel: String {
        switch mode { case .plan: "\(budget.monthStart.formatted(.dateTime.month(.wide))) plan"; case .save: "Set aside now" }
    }

    private var feedback: String {
        guard let cents else { return "Enter a dollar amount with up to two decimal places." }
        if cents < minimum {
            return mode != .plan ? "Enter an amount greater than zero." : "\(money(minimum)) is already saved this month."
        }
        if cents > maximum {
            return mode == .save ? "\(money(maximum)) remains in this month’s savings plan." : "You can plan up to \(money(maximum)) for this envelope."
        }
        if mode == .plan {
            let remaining = budget.available + (budget.planned(pocket) - cents)
            return remaining < 0 ? "\(money(-remaining)) will still be overassigned." : "\(money(remaining)) will be left to assign this month."
        }
        return "Your saved balance will be \(money(budget.balance(pocket) + Decimal(cents)))."
    }
}
