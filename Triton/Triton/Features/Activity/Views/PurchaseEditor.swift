import SwiftUI

struct PurchaseEditor: View {
    @Environment(\.dismiss) private var dismiss
    let budget: Budget
    private let autosaves: Bool
    private let viewportHeight: CGFloat?
    private let onDelete: (() -> Void)?
    let original: Purchase?
    private let suggestedPocket: Pocket?
    @State private var fields: PurchaseDraft
    @State private var editedNotes: String?
    @State private var saveError = false
    @State private var confirmingDeletion = false
    @State private var deleteError = false
    /// How each field was chosen, kept until the purchase is saved.
    @State private var outcomes: [SuggestionField: SuggestionOutcome] = [:]
    @FocusState private var merchantFocused: Bool

    init(budget: Budget, original: Purchase?, suggestedPocket: Pocket? = nil, autosaves: Bool = false,
         viewportHeight: CGFloat? = nil, onDelete: (() -> Void)? = nil) {
        self.viewportHeight = viewportHeight
        self.autosaves = autosaves
        self.budget = budget
        self.original = original
        self.onDelete = onDelete
        self.suggestedPocket = suggestedPocket
        _fields = State(initialValue: PurchaseDraft(original: original, defaultDate: budget.defaultEntryDate))
    }

    private var notes: String {
        editedNotes ?? original?.notesText ?? ""
    }

    private var draft: Purchase? { fields.purchase(notes: notes) }

    private func editing<Value>(_ field: Binding<Value>) -> Binding<Value> {
        Binding(get: { field.wrappedValue }, set: { value in
            field.wrappedValue = value
            if autosaves {
                saveError = draft.map { !budget.editTransaction($0, preservingNotes: true) } ?? true
            }
        })
    }

    /// Autosaving editors log each pick as it lands; others log everything on save.
    private func note(_ outcome: SuggestionOutcome) {
        guard autosaves else {
            outcomes[outcome.field] = outcome
            return
        }
        if let original { budget.record([outcome], for: original.id) }
    }

    /// Outcomes to save with the purchase. A typed merchant counts as chosen by hand.
    private func savedOutcomes(for purchase: Purchase) -> [SuggestionOutcome] {
        var result = outcomes
        if original?.merchant != purchase.merchant {
            result[.merchant] = SuggestionOutcome(field: .merchant, chosen: purchase.merchant)
        }
        return SuggestionField.allCases.compactMap { result[$0] }
    }

    private func evidence(relatedTo choice: String?) -> TransactionEvidence {
        TransactionEvidence(merchant: fields.merchant, notes: notes, relatedChoiceID: choice,
                            cents: fields.cents, date: fields.date)
    }

    @ViewBuilder
    private var merchantField: some View {
        if original == nil {
            PurchaseMerchantField(
                budget: budget, merchant: $fields.merchant, focused: $merchantFocused,
                evidence: TransactionEvidence(notes: notes, relatedChoiceID: (fields.pocket ?? suggestedPocket)?.rawValue,
                                              cents: fields.cents, date: fields.date, category: fields.category)
            )
        } else {
            TextField("Where did you shop?", text: editing($fields.merchant))
                .accessibilityLabel("Merchant")
                .accessibilityIdentifier("purchase-merchant")
                .focused($merchantFocused)
        }
    }

    private var fundingPicker: some View {
        PurchaseChoicePicker(field: .funding, current: fields.pocket.map(PurchaseSuggestionSearch.envelopeChoice),
                             viewportHeight: viewportHeight) {
            PurchaseSuggestionSearch.funding(for: evidence(relatedTo: fields.category), purchases: budget.purchases,
                                             envelopes: budget.activeEnvelopes,
                                             excluding: original?.id)
        } choose: { choice in
            guard let pocket = budget.envelope(withID: choice.id) else { return }
            editing($fields.pocket).wrappedValue = pocket
        } record: { note($0) }
    }

    private var accountPicker: some View {
        let selected = budget.accounts.first { $0.id == fields.accountID }.map(PurchaseSuggestionSearch.accountChoice)
        return PurchaseChoicePicker(field: .account, current: selected, viewportHeight: viewportHeight) {
            let related = PurchaseSuggestionSearch.accountContext(pocket: fields.pocket ?? suggestedPocket, category: fields.category)
            return PurchaseSuggestionSearch.account(for: evidence(relatedTo: related), purchases: budget.purchases,
                                                     accounts: budget.accounts, excluding: original?.id)
        } choose: { choice in
            guard let id = UUID(uuidString: choice.id) else { return }
            editing($fields.accountID).wrappedValue = id
        } record: { note($0) }
    }

    private var categoryPicker: some View {
        let selected = fields.category.map { SuggestionChoice(id: SuggestionText.folded($0), name: $0) }
        return PurchaseChoicePicker(field: .category, current: selected, viewportHeight: viewportHeight) {
            SymbolCatalog.categorySearch(for: evidence(relatedTo: (fields.pocket ?? suggestedPocket)?.rawValue),
                                         purchases: budget.categoryHistory(through: fields.date),
                                         current: fields.category, excluding: original?.id)
        } choose: { choice in
            editing($fields.category).wrappedValue = choice.name
        } record: { note($0) }
    }

    var body: some View {
        let hasRefunds = original.map { !budget.linkedRefunds(for: $0.id).isEmpty } ?? false
        VStack(alignment: .leading, spacing: 19) {
            if !autosaves {
                Text(original == nil ? "Add a purchase" : "Edit purchase").font(serif(29))
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 13) {
                GridRow {
                    Text("Amount")
                    VStack(alignment: .leading, spacing: 4) {
                        CurrencyAmountField(prefix: "−$", amount: editing($fields.amount),
                                            accessibilityLabel: "Amount in dollars", accessibilityID: "purchase-amount")
                        Text("Debit · Purchase").font(.caption).foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Text("Date")
                    DatePicker("Purchase date", selection: editing($fields.date),
                               in: budget.activeMonthInterval.start...budget.activeMonthInterval.end.addingTimeInterval(-1),
                               displayedComponents: .date).labelsHidden()
                }
                GridRow {
                    Text("Merchant")
                    merchantField
                }
                if !autosaves {
                    GridRow {
                        Text("Notes")
                        TextField("Add a note", text: Binding(get: { notes }, set: { editedNotes = $0 }), axis: .vertical)
                            .lineLimit(1...3)
                            .accessibilityLabel("Notes").accessibilityIdentifier("purchase-notes")
                    }
                }
                GridRow {
                    Text("Funding From")
                    fundingPicker
                        .disabled(hasRefunds)
                }
                GridRow {
                    Text("Account")
                    accountPicker
                }
                GridRow {
                    Text("Category")
                    categoryPicker
                }
            }.textFieldStyle(.roundedBorder)
            if !autosaves, let pocket = fields.pocket, let cents = fields.cents, cents > 0 {
                let previous = original?.pocket == pocket ? (original?.cents ?? 0) : 0
                let remaining = budget.balance(pocket) + Decimal(previous) - Decimal(cents)
                Label(remaining >= 0 ? "\(money(remaining)) will be left in \(pocket.title)." :
                        "\(pocket.title) will be \(money(-remaining)) over plan.",
                      systemImage: "envelope")
                    .font(.callout).foregroundStyle(Ink.muted)
            }
            if hasRefunds {
                Text("Linked refunds keep this purchase’s funding envelope and prevent deletion.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if saveError {
                Text(hasRefunds ? "Check the purchase details. Its amount and date must cover the linked refunds."
                     : "Check the amount, merchant, and purchase date.")
                    .foregroundStyle(.red)
            }
            if deleteError { Text("Couldn’t delete the purchase. Try again.").foregroundStyle(.red) }
            if autosaves {
                deleteButton.disabled(hasRefunds)
            } else {
                HStack {
                    if original != nil { deleteButton.disabled(hasRefunds) }
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(original == nil ? "Add purchase" : "Save changes") {
                        guard let draft else { return }
                        if budget.save(draft, preservingNotes: editedNotes == nil, outcomes: savedOutcomes(for: draft)) {
                            dismiss()
                        } else {
                            saveError = true
                        }
                    }.keyboardShortcut(.defaultAction).disabled(draft == nil).accessibilityIdentifier("save-purchase")
                }
            }
        }
        .padding(!autosaves ? 26 : 20)
        .frame(width: !autosaves ? 410 : nil)
        .onChange(of: original) { previous, updated in
            guard autosaves, let updated, draft != updated else { return }
            var previousWithUpdatedNotes = previous
            previousWithUpdatedNotes?.notes = updated.notes
            guard previousWithUpdatedNotes != updated else { return }
            fields = PurchaseDraft(original: updated, defaultDate: budget.defaultEntryDate)
            saveError = false
        }
        .onAppear { merchantFocused = original == nil }
        .alert("Delete this purchase?", isPresented: $confirmingDeletion) {
            Button("Cancel", role: .cancel) {}
            Button("Delete Purchase", role: .destructive) {
                guard let original else { return }
                guard budget.deletePurchase(original.id) else {
                    deleteError = true
                    return
                }
                if let onDelete { onDelete() } else { dismiss() }
            }
        } message: {
            Text("You can undo this from the toolbar.")
        }
    }

    private var deleteButton: some View {
        Button("Delete Purchase", role: .destructive) { confirmingDeletion = true }
            .accessibilityIdentifier("delete-purchase")
    }
}
