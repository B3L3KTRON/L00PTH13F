import AppKit
import CoreText
import SwiftUI

/// Flaches Design „Rev 02“: Signalgelb auf Schwarz, 1-px-Linien statt Schatten,
/// nummerierte Felder wie an einem Messgerät.
enum Theme {
    static let bg        = Color(hex: 0x0A0A0A)   // VOID
    static let panel     = Color(hex: 0x0E0E0E)
    static let panelHi   = Color(hex: 0x161616)
    static let line      = Color(hex: 0x262626)   // LINE
    static let text      = Color(hex: 0xE8E8E8)   // BONE
    static let dim       = Color(hex: 0x7A7A7A)
    static let yellow    = Color(hex: 0xF4D635)   // SIGNAL YELLOW
    static let yellowDeep = Color(hex: 0x9C8414)
    static let neon      = Color(hex: 0xFFF23A)
    static let mint      = Color(hex: 0x38E8A6)   // nur Abspielkopf / „wird geholt“ / bereit
    static let mintDeep  = Color(hex: 0x1B8A60)
    static let lilac     = Color(hex: 0x8E8CF0)
    static let red       = Color(hex: 0xE5483C)   // REC

    // MARK: Schrift

    /// JetBrains Mono für Werte, Labels, Status (die Null bleibt eine Null).
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case .heavy, .black: name = "JetBrainsMono-ExtraBold"
        case .bold, .semibold: name = "JetBrainsMono-Bold"
        case .medium: name = "JetBrainsMono-Medium"
        default: name = "JetBrainsMono-Regular"
        }
        if fontsAvailable { return .custom(name, fixedSize: size) }
        return .system(size: size, weight: weight, design: .monospaced)
    }

    /// Chakra Petch für große Knöpfe (GRAB · PLAY · CLEAR) und Reiter.
    static func display(_ size: CGFloat) -> Font {
        if fontsAvailable { return .custom("ChakraPetch-Bold", fixedSize: size) }
        return .system(size: size, weight: .bold, design: .monospaced)
    }

    nonisolated(unsafe) private static var fontsAvailable = false

    /// Schriften aus dem App-Bundle registrieren (zusätzlich zu ATSApplicationFontsPath).
    static func registerFonts() {
        if let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
           let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for f in files where f.pathExtension == "ttf" {
                CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil)
            }
        }
        fontsAvailable = NSFont(name: "JetBrainsMono-Regular", size: 12) != nil
            && NSFont(name: "ChakraPetch-Bold", size: 12) != nil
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
