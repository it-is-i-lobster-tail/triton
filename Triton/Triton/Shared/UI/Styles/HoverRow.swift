import SwiftUI

struct HoverRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .modifier(ControlHoverHighlight(isPressed: configuration.isPressed))
    }
}

extension View {
    /// Adds hover feedback without replacing a native button or menu style.
    func controlHoverHighlight() -> some View {
        modifier(ControlHoverHighlight())
    }

    func inlineActionHover() -> some View {
        modifier(InlineActionHover())
    }
}

private struct InlineActionHover: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .underline(isEnabled && hovering)
            .pointerStyle(isEnabled ? .link : nil)
            .onHover { hovering = $0 }
    }
}

private struct ControlHoverHighlight: ViewModifier {
    var isPressed = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background {
                if isEnabled && (hovering || isPressed) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Ink.text.opacity(contrast == .increased ? 0.24 : 0.14))
                        .allowsHitTesting(false)
                }
            }
            .onHover { hovering = $0 }
    }
}
