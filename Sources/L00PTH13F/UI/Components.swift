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
