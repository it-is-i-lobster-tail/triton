import SwiftUI

struct CurrencyAmountField: View {
    let prefix: String
    @Binding var amount: String
    let accessibilityLabel: String
    let accessibilityID: String
    @FocusState private var focused: Bool

    var body: some View {
        let border = RoundedRectangle(cornerRadius: 6)
        HStack(spacing: 3) {
            Text(prefix)
                .foregroundStyle(.secondary)
                .onTapGesture { focused = true }
                .accessibilityHidden(true)
            TextField("0.00", text: $amount)
                .textFieldStyle(.plain)
                .focused($focused)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityIdentifier(accessibilityID)
        }
        .padding(.horizontal, 6)
        .frame(height: 24)
        .background {
            border.fill(Color(nsColor: .textBackgroundColor))
                .onTapGesture { focused = true }
        }
        .overlay {
            border.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .overlay {
            if focused {
                border.inset(by: -1.5)
                    .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }
}
