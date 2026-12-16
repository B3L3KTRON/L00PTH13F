import AppKit
import SwiftUI

// MARK: - 3D-Slab-Button: echte Körper mit Seitenfläche, drückt sich beim Klicken ein

struct SlabButtonStyle: ButtonStyle {
    var face: Color
    var side: Color
    var textColor: Color = .black
    var height: CGFloat = 46
    var glow: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        SlabBody(configuration: configuration, face: face, side: side,
                 textColor: textColor, height: height, glow: glow)
    }

    private struct SlabBody: View {
        let configuration: ButtonStyleConfiguration
        let face: Color, side: Color, textColor: Color
        let height: CGFloat
        let glow: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let depth: CGFloat = configuration.isPressed ? 1 : 5
            ZStack {
                RoundedRectangle(cornerRadius: 7).fill(side)
                    .offset(y: 5)
                RoundedRectangle(cornerRadius: 7)
                    .fill(LinearGradient(colors: [face, face.opacity(0.86)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                        .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center)))
                    .offset(y: 5 - depth)
                configuration.label
                    .font(Theme.mono(13, .bold))
                    .foregroundStyle(textColor)
                    .offset(y: 5 - depth)
            }
            .frame(height: height)
            .padding(.bottom, 5)
            .shadow(color: glow && enabled ? face.opacity(0.55) : .clear, radius: 14)
            .opacity(enabled ? 1 : 0.35)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.06), value: configuration.isPressed)
        }
    }
}

// MARK: - Panel mit 3D-Kante

struct Panel<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.uppercased())
                    .font(Theme.mono(10, .semibold))
                    .foregroundStyle(Theme.dim)
                    .tracking(1.5)
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.black).offset(y: 4)
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [Theme.panelHi, Theme.panel], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1)
            }
        )
    }
}

// MARK: - Kleine eckige Taste (±, ½, ×2)

struct ChipButton: View {
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .font(Theme.mono(12, .bold))
                .foregroundStyle(Theme.text)
                .frame(minWidth: 26, minHeight: 24)
                .padding(.horizontal, 4)
                .background(RoundedRectangle(cornerRadius: 5).fill(Theme.panelHi))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Aktiv-Schalter wie im Original

struct ActiveSwitch: View {
    @Binding var isOn: Bool
    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 8) {
                Text(isOn ? "ACTIVE" : "IDLE")
                    .font(Theme.mono(11, .bold))
                    .foregroundStyle(isOn ? Theme.neon : Theme.dim)
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(isOn ? Theme.yellow : Theme.line).frame(width: 40, height: 22)
                    Circle().fill(isOn ? Color.black : Theme.dim).frame(width: 16, height: 16).padding(3)
                }
                .shadow(color: isOn ? Theme.neon.opacity(0.7) : .clear, radius: 8)
            }
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: isOn)
    }
}

// MARK: - LED-Pegelanzeige

struct LevelMeter: View {
    var level: Float
    private let segments = 14
    var body: some View {
        let db = 20 * log10(max(Double(level), 1e-5))
        let lit = Int(((db + 48) / 48 * Double(segments)).rounded())
        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i < lit ? color(i) : Theme.line)
                    .frame(width: 5, height: 14)
            }
        }
    }
    private func color(_ i: Int) -> Color {
        i >= segments - 1 ? Theme.red : (i >= segments - 4 ? Theme.neon : Theme.mint)
    }
}

// MARK: - Logo: extrudierter Schriftzug (klares 3D-Objekt, keine Spiegeleffekte)

struct Logo: View {
    var body: some View {
        ZStack {
            ForEach((1...5).reversed(), id: \.self) { d in
                word(main: Theme.yellowDeep.opacity(0.9 - Double(d) * 0.12), slash: Theme.yellowDeep)
                    .offset(x: CGFloat(d) * 0.8, y: CGFloat(d) * 0.8)
            }
            word(main: Theme.text, slash: Theme.yellow)
        }
    }

    private func word(main: Color, slash: Color) -> some View {
        HStack(spacing: 0) {
            Text("L00P").foregroundStyle(main)
            Text("//").foregroundStyle(slash)
            Text("TH13F").foregroundStyle(main)
        }
        .font(Theme.mono(24, .heavy))
    }
}

// MARK: - 3D-Drehregler: Zylinder mit Seitenwand, Wertebogen und Zeiger

struct Knob: View {
    @Binding var value: Double          // 0…1
    var label: String
    var color: Color = Theme.yellow
    var display: (Double) -> String = { "\(Int(($0 * 100).rounded()))" }
    var size: CGFloat = 40
    @State private var start: Double?

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().fill(Color.black).offset(y: 3)                         // Seitenwand
                Circle().fill(RadialGradient(colors: [Theme.panelHi.opacity(1), Color(hex: 0x0C0C0E)],
                                             center: .init(x: 0.35, y: 0.3), startRadius: 1, endRadius: size * 0.7))
                Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Theme.line, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135)).padding(-5)
                Circle().trim(from: 0, to: 0.75 * value)
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135)).padding(-5)
                    .shadow(color: color.opacity(value > 0.01 ? 0.6 : 0), radius: 4)
                Capsule().fill(color).frame(width: 2.5, height: size * 0.32)
                    .offset(y: -size * 0.22)
                    .rotationEffect(.degrees(-135 + 270 * value))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if start == nil { start = value }
                    let fine = NSEvent.modifierFlags.contains(.shift) ? 0.25 : 1
                    value = min(1, max(0, start! - Double(g.translation.height) / 160 * fine + Double(g.translation.width) / 400 * fine))
                }
                .onEnded { _ in start = nil })
            .padding(.top, 5)
            Text(label).font(Theme.mono(9, .bold)).foregroundStyle(Theme.dim)
            Text(display(value)).font(Theme.mono(9)).foregroundStyle(Theme.text)
        }
        .frame(minWidth: 52)
    }
}

/// Kleiner Umschalter (z. B. RAMP, WARP)
struct ToggleChip: View {
    let label: String
    @Binding var isOn: Bool
    var color: Color = Theme.yellow
    var body: some View {
        Button { isOn.toggle() } label: {
            Text(label)
                .font(Theme.mono(11, .bold))
                .foregroundStyle(isOn ? Color.black : Theme.text)
                .padding(.horizontal, 8).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 5).fill(isOn ? color : Theme.panelHi))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isOn ? color : Theme.line))
                .shadow(color: isOn ? color.opacity(0.5) : .clear, radius: 6)
        }
        .buttonStyle(.plain)
    }
}

/// Taste, die gedrückt gehalten wird (Stutter)
struct HoldButton: View {
    let label: String
    var active: Bool
    let onPress: () -> Void
    let onRelease: () -> Void
    @State private var down = false
    var body: some View {
        Text(label)
            .font(Theme.mono(12, .heavy))
            .foregroundStyle(active ? Color.black : Theme.text)
            .frame(width: 46, height: 36)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Color.black).offset(y: down ? 1 : 4)
                    RoundedRectangle(cornerRadius: 6).fill(active ? Theme.lilac : Theme.panelHi)
                    RoundedRectangle(cornerRadius: 6).strokeBorder(active ? Theme.lilac : Theme.line)
                })
            .offset(y: down ? 3 : 0)
            .shadow(color: active ? Theme.lilac.opacity(0.7) : .clear, radius: 10)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !down { down = true; onPress() } }
                .onEnded { _ in down = false; onRelease() })
            .padding(.bottom, 4)
    }
}

/// Würfel-Knopf
struct DiceButton: View {
    var label: String = ""
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "dice.fill")
                if !label.isEmpty { Text(label).font(Theme.mono(11, .bold)) }
            }
            .foregroundStyle(Color.black)
            .padding(.horizontal, 8).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.yellow))
            .shadow(color: Theme.neon.opacity(0.5), radius: 5)
        }
        .buttonStyle(.plain)
    }
}
