import SwiftUI

struct BankAccountPicker: View {
    var title = "Account"
    let accounts: [BankAccount]
    @Binding var selection: UUID?

    var body: some View {
        Picker(title, selection: $selection) {
            if selection == nil { Text("Choose an account").tag(nil as UUID?) }
            ForEach(accounts) { account in
                Text(account.name)
                    .tag(Optional(account.id))
            }
        }
    }
}
