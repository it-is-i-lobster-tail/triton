import SwiftUI

struct AccountsView: View {
    let budget: Budget
    let viewTransactions: (BankAccount) -> Void
    @State private var selectedAccountID: UUID?
    @FocusState private var focusedField: AccountEditor.Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selectedAccount: BankAccount? {
        budget.accounts.first { $0.id == selectedAccountID }
    }

    var body: some View {
        GeometryReader { geometry in
            let inspectorWidth = min(348, max(294, geometry.size.width * 0.31))
            let account = selectedAccount
            let showsInspector = account != nil

            accountList
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { focusedField = nil })
                .padding(.trailing, showsInspector ? inspectorWidth + 12 : 0)
                .overlay(alignment: .trailing) {
                    ZStack(alignment: .trailing) {
                        if let account {
                            GeometryReader { viewport in
                                ScrollView {
                                    AccountEditor(budget: budget, original: account, focus: $focusedField) {
                                        selectedAccountID = nil
                                    }
                                    .id(account.id)
                                    .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .topLeading)
                                    .background {
                                        Color.clear
                                            .contentShape(Rectangle())
                                            .onTapGesture { focusedField = nil }
                                            .accessibilityHidden(true)
                                    }
                                }
                                .accessibilityIdentifier("account-inspector")
                            }
                            .frame(width: inspectorWidth)
                            .background {
                                RoundedRectangle(cornerRadius: 22).fill(.clear)
                                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
                            }
                            .padding([.top, .bottom, .trailing], 12)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showsInspector)
                }
                .clipped()
        }
    }

    private var accountList: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Accounts")
                .font(serif(35))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 16)

            List(budget.accounts) { account in
                HStack(spacing: 16) {
                    Button {
                        selectedAccountID = account.id
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: account.kind.symbolName)
                                .frame(width: 22)
                                .foregroundStyle(Ink.blue)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(account.name).font(.headline)
                                if !account.institution.isEmpty {
                                    Text(account.institution).foregroundStyle(Ink.muted)
                                }
                            }
                            Spacer()
                            Text(account.kind.title).foregroundStyle(Ink.muted)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(Ink.muted)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverRow())
                    .accessibilityAddTraits(selectedAccountID == account.id ? .isSelected : [])
                    .accessibilityIdentifier("edit-account")
                    .help("Edit this account")
                    Button("Transactions", systemImage: "list.bullet") { viewTransactions(account) }
                        .buttonStyle(.borderless)
                        .controlHoverHighlight()
                        .accessibilityLabel("View \(account.name) transactions")
                        .help("View transactions for this account")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .padding(.top, 28)
        .padding(.horizontal, 18)
        .frame(maxWidth: 750)
        .frame(maxWidth: .infinity)
    }
}
