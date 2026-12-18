import SwiftUI

struct EnvelopeInspector: View {
    let budget: Budget
    let pocket: Pocket
    let close: () -> Void
    let present: (PlanSheet) -> Void

    private var isGoal: Bool { pocket.group == .savings }
    private var balance: Decimal { budget.balance(pocket) }

    private var headlineAmount: Decimal {
        pocket.group == .income ? Decimal(budget.progress(pocket)) : abs(balance)
    }

    private var headlineCaption: String {
        switch pocket.group {
        case .income: "received this month"
        case .savings: "saved so far"
        case .essentials, .flexible: balance < 0 ? "over plan this month" : "left this month"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    PocketIcon(symbol: pocket.symbol, group: pocket.group)
                    Spacer()
                    DoneButton(action: close)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("close-inspector")
                        .help("Close details")
                }
                Text(pocket.title).font(serif(30)).padding(.top, 16)
                HStack(alignment: .firstTextBaseline) {
                    Text(pocket.isArchived ? pocket.group.title + " · Archived" : pocket.group.title)
                        .font(.subheadline).foregroundStyle(Ink.muted)
                    Spacer()
                    Button(pocket.group == .income ? "Edit source" : "Edit envelope") {
                        present(.envelope(pocket.group, pocket))
                    }
                    .buttonStyle(.link).foregroundStyle(Ink.forest).inlineActionHover()
                    .accessibilityIdentifier("edit-envelope")
                }.padding(.top, 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(money(headlineAmount)).font(serif(41)).tracking(-1)
                        .foregroundStyle(pocket.group.tint).accessibilityIdentifier("envelope-balance")
                    Text(headlineCaption)
                        .font(.subheadline).foregroundStyle(Ink.muted)
                }.padding(.vertical, 20)
                Rule()
                HStack {
                    Text(budget.monthStart.formatted(.dateTime.month(.wide))).font(.headline)
                    Spacer()
                    Button(pocket.group == .income ? "Edit expectation" : "Edit plan") { present(.planning(pocket)) }
                        .buttonStyle(.link).foregroundStyle(Ink.forest).inlineActionHover()
                }.padding(.top, 16).padding(.bottom, 11)
                if pocket.group == .income {
                    amountLine("Expected", Decimal(budget.planned(pocket)))
                } else {
                    BudgetProgressSummary(actual: budget.progress(pocket), planned: budget.planned(pocket),
                                          group: pocket.group)
                    PlanningRuleSummary(budget: budget, pocket: pocket) { present(.envelopeRule(pocket)) }
                        .padding(.top, 12)
                }

                if isGoal {
                    if let target = pocket.goalTarget {
                        Rule().padding(.vertical, 14)
                        amountLine("Goal", Decimal(target))
                        amountLine("Still to save", max(0, Decimal(target) - balance))
                    }
                    Button("Set money aside") { present(.contribution(pocket)) }
                        .buttonStyle(.glass(.regular.interactive())).padding(.top, 16).accessibilityIdentifier("record-saving")
                        .disabled(budget.progress(pocket) >= budget.planned(pocket))
                    if budget.progress(pocket) >= budget.planned(pocket) {
                        Text("You’ve set aside this month’s planned amount.")
                            .font(.caption).foregroundStyle(Ink.muted).padding(.top, 8)
                    }
                } else if pocket.group == .income {
                    incomeDetails
                } else {
                    Rule().padding(.vertical, 16)
                    HStack {
                        Text("Purchases").font(.headline)
                        Spacer()
                        Button { present(.purchase(nil, pocket)) } label: {
                            Image(systemName: "plus")
                        }.buttonStyle(.glass(.regular.interactive())).controlSize(.small)
                            .accessibilityLabel("Add purchase").accessibilityIdentifier("add-purchase")
                            .help("Add a purchase")
                    }.padding(.bottom, 6)
                    let purchases = budget.purchases(for: pocket)
                    if purchases.isEmpty {
                        Text("No purchases in this envelope yet.").font(.subheadline).foregroundStyle(Ink.muted)
                            .padding(.vertical, 10)
                    }
                    ForEach(purchases) { item in
                        Button { present(.purchase(item, item.pocket)) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.merchant).font(.system(size: 13, weight: .medium))
                                    Text(item.date.formatted(.dateTime.month(.abbreviated).day()) + " · " + item.category)
                                        .font(.caption).foregroundStyle(Ink.muted)
                                }
                                Spacer(minLength: 6)
                                Text(money(item.cents)).monospacedDigit().font(.system(size: 13))
                            }.padding(.vertical, 7).padding(.horizontal, 3)
                        }.buttonStyle(HoverRow()).accessibilityLabel("Edit \(item.merchant), \(money(item.cents))")
                    }
                }
            }.padding(21)
        }.accessibilityIdentifier("envelope-inspector")
    }

    @ViewBuilder private var incomeDetails: some View {
        let remaining = budget.planned(pocket) - budget.progress(pocket)
        amountLine(remaining < 0 ? "Above expectation" : "Still expected", Decimal(abs(remaining)))
        Rule().padding(.vertical, 16)
        HStack {
            Text("Deposits").font(.headline)
            Spacer()
            Button("Record income") { present(.income(pocket, nil)) }
                .buttonStyle(.glass(.regular.interactive())).controlSize(.small).accessibilityIdentifier("record-income")
        }.padding(.bottom, 7)
        let receipts = budget.receipts(for: pocket)
        if receipts.isEmpty {
            Text("No income received yet.").font(.subheadline).foregroundStyle(Ink.muted)
        }
        ForEach(receipts) { receipt in
            Button { present(.income(pocket, receipt)) } label: {
                HStack {
                    Text(receipt.date.formatted(.dateTime.month(.abbreviated).day()))
                    Spacer()
                    Text(money(receipt.cents)).monospacedDigit()
                }.font(.subheadline).padding(.vertical, 8).padding(.horizontal, 3)
            }.buttonStyle(HoverRow())
                .accessibilityLabel("Edit \(money(receipt.cents)) deposit on \(receipt.date.formatted(.dateTime.month(.abbreviated).day()))")
                .accessibilityIdentifier("income-deposit")
        }
    }

    private func amountLine(_ title: String, _ cents: Decimal) -> some View {
        HStack {
            Text(title).foregroundStyle(Ink.muted)
            Spacer()
            Text(money(cents)).monospacedDigit()
        }.font(.subheadline).padding(.vertical, 4)
    }
}
