import SwiftUI

extension Color {
    fileprivate init(day: UInt32, night: UInt32) {
        func make(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                    green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? make(night) : make(day)
        })
    }
}

enum Ink {
    static let paper = Color(day: 0xFBFAF6, night: 0x242722)
    static let active = Color(day: 0xDAEBE1, night: 0x29483F)
    static let forest = Color(day: 0x325F50, night: 0x9EDAC0)
    static let red = Color(day: 0xA63232, night: 0xF4A29D)
    static let text = Color(day: 0x292F29, night: 0xEEEFE5)
    static let muted = Color(day: 0x5F685F, night: 0xB6BDB0)
    static let rule = Color(day: 0xDDDFD3, night: 0x42483F)
    static let clay = Color(day: 0x855033, night: 0xE7B59B)
    static let clayWash = Color(day: 0xF1E3D9, night: 0x49382E)
    static let violet = Color(day: 0x6C5086, night: 0xD5B7EE)
    static let violetWash = Color(day: 0xECE3F2, night: 0x423548)
    static let blue = Color(day: 0x375E84, night: 0xA5C9F2)
    static let blueWash = Color(day: 0xDFEAF4, night: 0x2D4053)
}
