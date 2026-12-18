import SwiftUI

/// Creates an envelope or income source, or renames, re-icons and archives an existing one.
struct EnvelopeEditor: View {
    @Environment(\.dismiss) private var dismiss
    let budget: Budget
    let original: Pocket?
    let didSave: (Pocket?) -> Void
    @State private var group: BudgetGroup
    @State private var title: String
    @State private var symbol: String
    @State private var symbolWasChosen: Bool
    @State private var goal: String
    @State private var isArchived: Bool
    @State private var saveError = false

    init(budget: Budget, group: BudgetGroup, original: Pocket?, didSave: @escaping (Pocket?) -> Void) {
        self.budget = budget
        self.original = original
        self.didSave = didSave
        _group = State(initialValue: original?.group ?? group)
        _title = State(initialValue: original?.title ?? "")
        _symbol = State(initialValue: original?.symbol ?? (group == .income ? "banknote" : "tray"))
        _symbolWasChosen = State(initialValue: original != nil)
        _goal = State(initialValue: original?.goalTarget.map(editAmount) ?? "")
        _isArchived = State(initialValue: original?.isArchived ?? false)
    }

    private var noun: String { group == .income ? "income source" : "envelope" }
    private var validTitle: String? { budget.validEnvelopeTitle(title, excluding: original) }
    private var goalCents: Int?? {
        let trimmed = goal.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .some(nil) }
        guard let cents = parseCents(trimmed), cents > 0 else { return nil }
        return .some(cents)
    }
    private var symbols: [String] {
        Pocket.suggestedSymbols.contains(symbol) ? Pocket.suggestedSymbols : [symbol] + Pocket.suggestedSymbols
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(original == nil ? "New \(noun)" : "Edit \(noun)").font(serif(28))
            Form {
                TextField("Name", text: $title)
                    .accessibilityIdentifier("envelope-name")
                    .onChange(of: title) { _, name in suggestSymbol(for: name) }
                if original == nil {
                    Picker("Group", selection: $group) {
                        ForEach(BudgetGroup.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("envelope-group")
                } else {
                    LabeledContent("Group", value: group.title)
                }
                Picker("Symbol", selection: Binding(get: { symbol }, set: { symbol = $0; symbolWasChosen = true })) {
                    ForEach(symbols, id: \.self) { name in
                        Label(name, systemImage: name).labelStyle(.iconOnly).tag(name)
                    }
                }
                .accessibilityIdentifier("envelope-symbol")
                if group == .savings {
                    LabeledContent("Goal (optional)") {
                        HStack(spacing: 5) {
                            Text("$")
                            TextField("Goal", text: $goal).textFieldStyle(.roundedBorder).frame(width: 110)
                                .labelsHidden()
                                .accessibilityIdentifier("envelope-goal")
                        }
                    }
                }
                if original != nil {
                    Toggle("Archived", isOn: $isArchived)
                        .accessibilityIdentifier("envelope-archived")
                }
            }
            .formStyle(.columns)
            Text(feedback).font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            if saveError {
                Text("Couldn’t save the \(noun).").font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Add \(noun)" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(validTitle == nil || goalCents == nil)
                    .accessibilityIdentifier("save-envelope")
            }
        }
        .padding(25)
        .frame(width: 400)
    }

    private var feedback: String {
        if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, validTitle == nil {
            return "Choose a name of up to \(Budget.maximumEnvelopeTitleLength) characters that no other envelope uses."
        }
        if goalCents == nil { return "Enter the goal as a dollar amount greater than zero, or leave it blank." }
        if isArchived {
            return "Archived \(noun)s leave the pickers and show only in months that still hold money or transactions for them."
        }
        return original == nil
            ? "The new \(noun) starts empty in every month. You can plan an amount for it once it’s added."
            : "Renaming changes the name in every month, including past ones."
    }

    private func suggestSymbol(for name: String) {
        guard !symbolWasChosen else { return }
        let suggestion = SymbolCatalog.symbol(forCategory: name.trimmingCharacters(in: .whitespacesAndNewlines))
        if suggestion != "tag" { symbol = suggestion }
    }

    private func save() {
        guard let goalCents else { return }
        if let original {
            var saved = budget.updateEnvelope(original, title: title, symbol: symbol, goalTarget: goalCents)
            if saved, isArchived != original.isArchived {
                saved = budget.setArchived(original, isArchived)
            }
            guard saved else {
                saveError = true
                return
            }
            didSave(original)
        } else {
            guard let pocket = budget.createEnvelope(title: title, group: group, symbol: symbol, goalTarget: goalCents) else {
                saveError = true
                return
            }
            didSave(pocket)
        }
        dismiss()
    }
}
