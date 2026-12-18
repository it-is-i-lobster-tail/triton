import SwiftUI

struct AccountEditor: View {
    enum Field: Hashable { case displayName, institution }

    @FocusState private var localFocus: Field?
    private let sharedFocus: FocusState<Field?>.Binding?
    let budget: Budget
    let original: BankAccount?
    let close: () -> Void
    @State private var name: String
    @State private var institution: String
    @State private var kind: BankAccount.Kind
    @State private var saveError = false

    init(budget: Budget, original: BankAccount?, focus: FocusState<Field?>.Binding? = nil,
         close: @escaping () -> Void) {
        self.budget = budget
        self.original = original
        self.sharedFocus = focus
        self.close = close
        _name = State(initialValue: original?.name ?? "")
        _institution = State(initialValue: original?.institution ?? "")
        _kind = State(initialValue: original?.kind ?? .checking)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(original == nil ? "Add bank account" : "Edit bank account")
                    .font(serif(29))
                if original != nil {
                    Spacer()
                    DoneButton(action: close)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("close-account-inspector")
                }
            }
            Form {
                TextField("Display name", text: editing($name))
                    .focused(focus, equals: .displayName)
                    .accessibilityIdentifier("account-display-name")
                TextField("Institution", text: editing($institution), prompt: Text("Optional"))
                    .focused(focus, equals: .institution)
                    .accessibilityIdentifier("account-institution")
                Picker("Type", selection: editing($kind)) {
                    ForEach(BankAccount.Kind.allCases.filter { $0 != .other || original?.kind == .other }) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
            }
            .formStyle(.columns)
            if original != nil, trimmedName.isEmpty {
                Text("Enter a display name.")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            if saveError {
                HStack {
                    Text("Couldn’t save the account.").foregroundStyle(.red)
                    if original != nil {
                        Button("Retry", action: saveEdits)
                    }
                }
                .font(.callout)
            }
            if original == nil {
                HStack {
                    Spacer()
                    Button("Cancel", action: close)
                        .keyboardShortcut(.cancelAction)
                    Button("Add account") {
                        let account = BankAccount(name: name, institution: institution, kind: kind)
                        if budget.save(account) { close() } else { saveError = true }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
                }
            }
        }
        .padding(original == nil ? 24 : 20)
        .onAppear { focus.wrappedValue = .displayName }
    }

    private var focus: FocusState<Field?>.Binding { sharedFocus ?? $localFocus }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func editing<Value>(_ field: Binding<Value>) -> Binding<Value> {
        Binding(get: { field.wrappedValue }, set: { value in
            field.wrappedValue = value
            saveEdits()
        })
    }

    private func saveEdits() {
        guard let original else { return }
        let name = trimmedName.isEmpty ? original.name : trimmedName
        let institution = institution.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != original.name || institution != original.institution || kind != original.kind else {
            saveError = false
            return
        }
        let account = BankAccount(id: original.id, name: name, institution: institution, kind: kind)
        saveError = !budget.save(account)
    }
}
