import SwiftUI

struct HoverRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { RowContent(configuration: configuration) }
    private struct RowContent: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background((hovering || configuration.isPressed) ? Ink.text.opacity(0.055) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}
