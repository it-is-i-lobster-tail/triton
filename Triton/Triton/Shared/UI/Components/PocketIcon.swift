import SwiftUI

struct PocketIcon: View {
    let symbol: String
    let group: BudgetGroup
    var body: some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .regular))
            .foregroundStyle(group.tint).frame(width: 42, height: 42)
            .background(group.wash, in: RoundedRectangle(cornerRadius: 13))
            .accessibilityHidden(true)
    }
}
