import SwiftUI

struct TransferEditor: View {
    @Environment(\.dismiss) private var dismiss
    let budget: Budget
    let original: AccountTransfer?

    @State private var id: UUID
    @State private var fromAccountID: UUID?
    @State private var toAccountID: UUID?
    @State private var pocket: Pocket?
    @State private var amount: String
    @State private var date: Date
    @State private var error: String?
    @State private var confirmsDuplicate = false
    @State private var confirmsDeletion = false

    init(budget: Budget, original: AccountTransfer?, scopedAccountID: UUID?) {
        self.budget = budget
        self.original = original
        let isCard = budget.accounts.first { $0.id == scopedAccountID }?.kind == .creditCard
        _id = State(initialValue: original?.id ?? UUID())
        _fromAccountID = State(initialValue: original?.fromAccountID ?? (isCard ? nil : scopedAccountID))
        _toAccountID = State(initialValue: original?.toAccountID ?? (isCard ? scopedAccountID : nil))
        _pocket = State(initialValue: original?.pocket)
        _amount = State(initialValue: original.map { editAmount($0.cents) } ?? "")
        _date = State(initialValue: original?.date ?? budget.defaultTransferDate)
    }

    private var validationMessage: String? {
        if let fromAccountID, fromAccountID == toAccountID {
            return "Choose two different accounts."
        }
        if !amount.isEmpty, (parseCents(amount) ?? 0) <= 0 {
            return "Enter an amount greater than zero, such as 500.00."
        }
        if !budget.canRecordTransfer(on: date) {
            return "Choose a date in an existing budget month through today."
        }
        return nil
    }

    private var envelopePicker: some View {
        PurchaseChoicePicker(field: .transferEnvelope, current: pocket.map(PurchaseSuggestionSearch.envelopeChoice),
                             viewportHeight: nil) {
            let envelopes = budget.activeEnvelopes.filter { $0.group != .income }
            return SuggestionSearch(field: SuggestionSearch.transferEnvelopeField,
                                    choices: envelopes.map(PurchaseSuggestionSearch.envelopeChoice),
                                    draft: .init(), history: [])
        } choose: { choice in
            pocket = budget.envelope(withID: choice.id)
        } clear: {
            pocket = nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(original == nil ? "Record transfer" : "Edit transfer").font(serif(28))
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 16) {
                GridRow {
                    Text("From account")
                    BankAccountPicker(title: "From account", accounts: budget.accounts, selection: $fromAccountID)
                        .labelsHidden()
                        .accessibilityIdentifier("transfer-from-account")
                }
                GridRow {
                    Text("To account")
                    BankAccountPicker(title: "To account", accounts: budget.accounts, selection: $toAccountID)
                        .labelsHidden()
                        .accessibilityIdentifier("transfer-to-account")
                }
                GridRow {
                    Text("Envelope")
                    envelopePicker
                }
                GridRow {
                    Text("Amount")
                    CurrencyAmountField(prefix: "$", amount: $amount, accessibilityLabel: "Transfer amount in dollars",
                                        accessibilityID: "transfer-amount")
                        .frame(width: 110)
                }
                GridRow {
                    Text("Date")
                    DatePicker("Date", selection: $date, in: budget.transferDateRange, displayedComponents: .date)
                        .labelsHidden()
                        .accessibilityIdentifier("transfer-date")
                }
            }
            if let message = validationMessage ?? error {
                Text(message).font(.caption).foregroundStyle(Ink.red)
            }
            HStack {
                if original != nil {
                    Button("Delete", role: .destructive) { confirmsDeletion = true }
                        .accessibilityIdentifier("delete-transfer")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Record Transfer" : "Done") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(validationMessage != nil || fromAccountID == nil || toAccountID == nil || amount.isEmpty)
                    .accessibilityIdentifier("save-transfer")
            }
        }
        .padding(25)
        .frame(width: 400)
        .alert("A matching transfer already exists", isPresented: $confirmsDuplicate) {
            Button("Cancel", role: .cancel) {}
            Button("Save Anyway") { save(allowingDuplicate: true) }
        } message: {
            Text("A transfer already has the same accounts, amount, and date.")
        }
        .alert("Delete this transfer?", isPresented: $confirmsDeletion) {
            Button("Cancel", role: .cancel) {}
            Button("Delete Transfer", role: .destructive) {
                guard let original else { return }
                if budget.deleteTransfer(original.id) { dismiss() }
                else { error = "Couldn’t delete the transfer." }
            }
        } message: {
            Text("This removes the debit and the credit. You can undo this from the toolbar.")
        }
    }

    private func save(allowingDuplicate: Bool = false) {
        guard let fromAccountID, let toAccountID, let cents = parseCents(amount) else { return }
        error = nil
        let transfer = AccountTransfer(id: id, fromAccountID: fromAccountID, toAccountID: toAccountID,
                                       cents: cents, date: date, pocket: pocket)
        switch budget.save(transfer, allowingDuplicate: allowingDuplicate) {
        case .saved: dismiss()
        case .duplicate: confirmsDuplicate = true
        case .invalid: error = "Check the accounts, amount, and date."
        case .failed: error = "Couldn’t save the transfer. Try again."
        }
    }
}
