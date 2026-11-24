import SwiftUI

struct IncomeEditor: View {
    enum Edit { case expectation, deposit(IncomeReceipt?) }

    @Environment(\.dismiss) private var dismiss
    let budget: Budget
    let source: Pocket
    let edit: Edit
    @State private var amount: String
    @State private var accountID: UUID?
    @State private var date: Date
    @State private var saveError = false
    @State private var confirmingDeletion = false
    @State private var deleteError = false

    init(budget: Budget, source: Pocket, edit: Edit) {
        self.budget = budget
        self.source = source
        self.edit = edit
        switch edit {
        case .expectation:
            _amount = State(initialValue: editAmount(budget.planned(source)))
            _date = State(initialValue: budget.defaultEntryDate)
        case let .deposit(receipt):
            _accountID = State(initialValue: receipt?.accountID ?? (budget.accounts.count == 1 ? budget.accounts.first?.id : nil))
            _amount = State(initialValue: receipt.map { editAmount($0.cents) } ?? "")
            _date = State(initialValue: receipt?.date ?? budget.defaultEntryDate)
        }
    }

    private var title: String {
        switch edit {
        case .expectation: "Expected income"
        case .deposit(nil): "Record income"
        case .deposit: "Edit deposit"
        }
    }

    private var isDeposit: Bool {
        if case .deposit = edit { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(serif(28))
            Label(source.title, systemImage: source.symbol).foregroundStyle(source.group.tint)
            LabeledContent("Amount") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(isDeposit ? "+$" : "$").accessibilityHidden(true)
                        TextField("0.00", text: $amount)
                            .textFieldStyle(.roundedBorder).frame(width: 110)
                            .accessibilityLabel("Amount in dollars").accessibilityIdentifier("income-amount")
                    }
                    if isDeposit {
                        Text("Credit · Income").font(.caption).foregroundStyle(Ink.forest)
                    }
                }
            }
            if case .deposit = edit {
                BankAccountPicker(accounts: budget.accounts, selection: $accountID)
                    .accessibilityIdentifier("deposit-account")
                DatePicker("Received", selection: $date,
                           in: budget.activeMonthInterval.start...budget.activeMonthInterval.end.addingTimeInterval(-1),
                           displayedComponents: .date)
            } else {
                Text("Income becomes available to assign when you record a deposit.")
                    .font(.callout).foregroundStyle(Ink.muted)
            }
            if saveError { Text("Check the amount and date.").foregroundStyle(.red) }
            if deleteError { Text("Couldn’t delete the deposit. Try again.").foregroundStyle(.red) }
            HStack {
                if case .deposit(.some) = edit {
                    Button("Delete", role: .destructive) { confirmingDeletion = true }
                        .accessibilityIdentifier("delete-income")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let cents = parseCents(amount) else { return }
                    let saved: Bool
                    switch edit {
                    case .expectation: saved = budget.changePlan(to: cents, for: source)
                    case let .deposit(original):
                        guard let accountID else { return }
                        let receipt = IncomeReceipt(id: original?.id ?? UUID(), pocket: source, cents: cents, date: date, accountID: accountID)
                        saved = budget.save(receipt)
                    }
                    if saved { dismiss() } else { saveError = true }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!validAmount)
                .accessibilityIdentifier("save-income")
            }
        }
        .padding(25)
        .frame(width: 360)
        .alert("Delete this deposit?", isPresented: $confirmingDeletion) {
            Button("Cancel", role: .cancel) {}
            Button("Delete Deposit", role: .destructive) {
                guard case let .deposit(receipt?) = edit else { return }
                if budget.deleteIncome(receipt.id) { dismiss() } else { deleteError = true }
            }
        } message: {
            Text("This removes the deposit from this month’s income and available balance.")
        }
    }

    private var validAmount: Bool {
        guard let cents = parseCents(amount) else { return false }
        switch edit {
        case .expectation: return cents >= 0
        case .deposit: return cents > 0 && accountID != nil
        }
    }
}
