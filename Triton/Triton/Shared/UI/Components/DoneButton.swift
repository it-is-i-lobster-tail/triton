import SwiftUI

struct DoneButton: View {
    let action: () -> Void

    var body: some View {
        Button("Done", action: action)
            .buttonStyle(.glass(.regular.interactive()))
            .buttonBorderShape(.capsule)
            .foregroundStyle(Ink.blue)
    }
}
