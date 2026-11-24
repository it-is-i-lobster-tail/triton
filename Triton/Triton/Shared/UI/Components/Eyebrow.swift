import SwiftUI

struct Eyebrow: View {
    let label: String
    var body: some View {
        Text(label.uppercased()).font(.system(size: 10.5, weight: .semibold))
            .tracking(1.35).foregroundStyle(Ink.muted)
    }
}
