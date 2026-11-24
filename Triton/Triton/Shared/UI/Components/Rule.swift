import SwiftUI

struct Rule: View {
    var body: some View { Rectangle().fill(Ink.rule).frame(height: 1).accessibilityHidden(true) }
}
