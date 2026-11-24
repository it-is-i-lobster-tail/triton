import SwiftUI

struct SectionDisclosureStyle: DisclosureGroupStyle {
    let indent: CGFloat
    var tint = Ink.active
    var trailingInset: CGFloat = 26
    var headerID: String?

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 0) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption)
                        .frame(width: indent - 4)
                        .accessibilityHidden(true)
                    configuration.label
                }
                .padding(.leading, 6)
                .padding(.trailing, trailingInset)
                .contentShape(Rectangle())
            }
            .buttonStyle(HoverRow())
            .background(tint, in: .rect(cornerRadius: 8))
            .padding(.vertical, 3)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier(headerID ?? "", isEnabled: headerID != nil)
            if configuration.isExpanded {
                VStack(spacing: 0) { configuration.content }
                    .padding(.leading, indent)
            }
        }
    }
}
