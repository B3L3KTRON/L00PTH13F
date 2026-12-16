import SwiftUI

enum Theme {
    static let bg        = Color(hex: 0x0A0A0B)
    static let panel     = Color(hex: 0x141416)
    static let panelHi   = Color(hex: 0x1C1C1F)
    static let line      = Color(hex: 0x2A2A2F)
    static let text      = Color(hex: 0xEDEDED)
    static let dim       = Color(hex: 0x8A8A90)
    static let yellow    = Color(hex: 0xF4D635)   // Leitfarbe wie im Original
    static let yellowDeep = Color(hex: 0x9C8414)  // Seitenflächen / Extrusion
    static let neon      = Color(hex: 0xFFF23A)   // Glow für aktive Zustände
    static let mint      = Color(hex: 0x38E8A6)
    static let mintDeep  = Color(hex: 0x1B8A60)
    static let lilac     = Color(hex: 0x8E8CF0)
    static let red       = Color(hex: 0xFF4D5E)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}
