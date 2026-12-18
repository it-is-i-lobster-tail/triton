import SwiftUI

struct RefundEditor: View {
    @Environment(\.dismiss) private var dismiss
    let budget: Budget
    let purchase: Purchase
    let original: PurchaseRefund?
    let showPurchase: (Purchase) -> Void

    @State private var id: UUID
    @State private var amount: String
    @State private var date: Date
    @State private var accountID: UUID?
    @State private var error: String?
    @State private var confirmsDuplicate = false
    @State private var confirmsDeletion = false

    init(budget: Budget, purchase: Purchase, original: PurchaseRefund?, showPurchase: @escaping (Purchase) -> Void) {
        self.budget = budget
        self.purchase = purchase
        self.original = original
        self.showPurchase = showPurchase
        _id = State(initialValue: original?.id ?? UUID())
        _amount = State(initialValue: original.map { editAmount($0.cents) } ?? "")
        _date = State(initialValue: original?.date ?? budget.defaultRefundDate(for: purchase))
        _accountID = State(initialValue: original?.accountID ?? purchase.accountID)
    }

    var body: some View {
        let refunded = budget.linkedRefunds(for: purchase.id).filter { $0.id != id }.reduce(0) { $0 + $1.cents }
        let remaining = purchase.cents - refunded
        let cents = parseCents(amount)
        let exceedsLimit = cents.map { $0 > remaining } ?? false
        let canSave = cents.map { $0 > 0 && $0 <= remaining } == true && accountID != nil
        VStack(alignment: .leading, spacing: 16) {
            Text(original == nil ? "Record refund" : "Edit refund").font(serif(28))
            VStack(alignment: .leading, spacing: 4) {
                Text("Original purchase").font(.caption).foregroundStyle(.secondary)
                Text(purchase.merchant).font(.headline)
                Text("\(purchase.date.formatted(.dateTime.month(.abbreviated).day().year())) · \(money(-purchase.cents))")
                    .monospacedDigit()
                if original != nil {
                    Button("View Original Purchase") { showPurchase(purchase) }
                        .buttonStyle(.link)
                        .inlineActionHover()
                        .accessibilityIdentifier("view-refund-purchase")
                }
            }
            LabeledContent("Amount") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text("+$").accessibilityHidden(true)
                        TextField("0.00", text: $amount)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 110)
                            .accessibilityLabel("Refund amount in dollars")
                            .accessibilityIdentifier("refund-amount")
                    }
                    Text("Credit · Refund").font(.caption).foregroundStyle(Ink.forest)
                    Text(exceedsLimit ? "Enter \(money(remaining)) or less." : "Refund up to \(money(remaining)).")
                        .font(.caption)
                        .foregroundStyle(exceedsLimit ? Ink.red : .secondary)
                        .accessibilityIdentifier("refund-amount-limit")
                }
            }
            LabeledContent("Funding envelope", value: purchase.pocket.title)
            BankAccountPicker(accounts: budget.accounts, selection: $accountID)
                .accessibilityIdentifier("refund-account")
            DatePicker("Received", selection: $date, in: budget.refundDateRange(for: purchase),
                       displayedComponents: .date)
                .accessibilityIdentifier("refund-date")
            if let error { Text(error).foregroundStyle(Ink.red) }
            HStack {
                if original != nil {
                    Button("Delete", role: .destructive) { confirmsDeletion = true }
                        .accessibilityIdentifier("delete-refund")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Record Refund" : "Done") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                    .accessibilityIdentifier("save-refund")
            }
        }
        .padding(25)
        .frame(width: 400)
        .alert("A matching refund already exists", isPresented: $confirmsDuplicate) {
            Button("Cancel", role: .cancel) {}
            Button("Save Anyway") { save(allowingDuplicate: true) }
        } message: {
            Text("This purchase already has a refund with the same amount, date, and account.")
        }
        .alert("Delete this refund?", isPresented: $confirmsDeletion) {
            Button("Cancel", role: .cancel) {}
            Button("Delete Refund", role: .destructive) {
                guard let original else { return }
                if budget.deleteRefund(original.id) { dismiss() } else { error = "Couldn’t delete the refund." }
            }
        } message: {
            Text("You can undo this from the toolbar.")
        }
    }

    private func save(allowingDuplicate: Bool = false) {
        guard let cents = parseCents(amount), let accountID else { return }
        let refund = PurchaseRefund(id: id, purchaseID: purchase.id, cents: cents, date: date, accountID: accountID)
        switch budget.save(refund, allowingDuplicate: allowingDuplicate) {
        case .saved: dismiss()
        case .duplicate: confirmsDuplicate = true
        case .invalid: error = "Check the refund amount, received date, and account."
        }
    }
}
