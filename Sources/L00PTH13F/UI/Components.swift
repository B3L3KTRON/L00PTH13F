import AppKit
import SwiftUI

// MARK: - Flache Taste: Fläche oder Rahmen, keine Schatten, keine Extrusion

struct SlabButtonStyle: ButtonStyle {
    var face: Color
    var side: Color = .clear          // bleibt für alte Aufrufe, wird nicht mehr gezeichnet
    var textColor: Color = .black
    var height: CGFloat = 44
    var glow: Bool = false            // dito
    var outline: Bool = false         // nur Rahmen + farbige Schrift

    func makeBody(configuration: Configuration) -> some View {
        FlatBody(configuration: configuration, face: face, textColor: textColor,
                 height: height, outline: outline)
    }

    private struct FlatBody: View {
        let configuration: ButtonStyleConfiguration
        let face: Color, textColor: Color
        let height: CGFloat
        let outline: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let pressed = configuration.isPressed
            configuration.label
                .font(Theme.display(14))
                .tracking(2.5)
                .foregroundStyle(outline ? face : textColor)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(Rectangle().fill(outline ? (pressed ? face.opacity(0.15) : Color.clear)
                                                     : (pressed ? face.opacity(0.75) : face)))
                .overlay(Rectangle().strokeBorder(outline ? face : Color.clear, lineWidth: 1.5))
                .opacity(enabled ? 1 : 0.35)
                .contentShape(Rectangle())
        }
    }
}

// MARK: - Feldbeschriftung „01 / REC“

struct FieldLabel: View {
    var index: String?
    var title: String
    var color: Color = Theme.dim
    var body: some View {
        Text(((index.map { "\($0) / " } ?? "") + title).uppercased())
            .font(Theme.mono(10, .medium))
            .tracking(2.2)
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

// MARK: - Panel: 1-px-Rahmen, eckig, nummerierter Titel

struct Panel<Content: View>: View {
    var title: String?
    var index: String? = nil
    var highlight: Bool = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                FieldLabel(index: index, title: title, color: highlight ? Color.black.opacity(0.75) : Theme.dim)
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Rectangle().fill(highlight ? Theme.yellow : Theme.bg))
        .overlay(Rectangle().strokeBorder(highlight ? Theme.yellow : Theme.line, lineWidth: 1))
    }
}

// MARK: - Warnstreifen (nur oben und unten am Fenster)

struct HazardStripes: View {
    var height: CGFloat = 6
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.bg))
            let w: CGFloat = 14
            var x: CGFloat = -size.height
            var p = Path()
            while x < size.width + size.height {
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                p.addLine(to: CGPoint(x: x + size.height + w, y: 0))
                p.addLine(to: CGPoint(x: x + w, y: size.height))
                p.closeSubpath()
                x += w * 2
            }
            ctx.fill(p, with: .color(Theme.yellow))
        }
        .frame(height: height)
        .drawingGroup()
    }
}

// MARK: - Schnittmarken an Signalflächen

struct CropMarks: View {
    var color: Color = Theme.yellow
    var length: CGFloat = 14
    var body: some View {
        Canvas { ctx, size in
            let l = length, w = size.width, h = size.height
            var p = Path()
            p.move(to: CGPoint(x: 0, y: l)); p.addLine(to: .zero); p.addLine(to: CGPoint(x: l, y: 0))
            p.move(to: CGPoint(x: w - l, y: 0)); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: l))
            p.move(to: CGPoint(x: 0, y: h - l)); p.addLine(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: l, y: h))
            p.move(to: CGPoint(x: w - l, y: h)); p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: w, y: h - l))
            ctx.stroke(p, with: .color(color), lineWidth: 2)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Segment-Reihe (15S | 30S | 60S | 2M, 1/4 | 1/8 …)

struct SegmentRow<T: Hashable>: View {
    let items: [(T, String)]
    let selected: T?
    var height: CGFloat = 40
    var width: CGFloat = 52
    let pick: (T) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                Button { pick(item.0) } label: {
                    Text(item.1)
                        .font(Theme.mono(12, .bold))
                        .foregroundStyle(selected == item.0 ? Color.black : Theme.text.opacity(0.75))
                        .frame(width: width, height: height)
                        .background(Rectangle().fill(selected == item.0 ? Theme.text : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if i < items.count - 1 { Rectangle().fill(Theme.line).frame(width: 1, height: height) }
            }
        }
        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
    }
}

// MARK: - Kleine eckige Taste (±, ½, ×2)

struct ChipButton: View {
    let label: String
    var fg: Color = Theme.text
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .font(Theme.mono(12, .bold))
                .foregroundStyle(fg)
                .frame(minWidth: 26, minHeight: 24)
                .padding(.horizontal, 4)
                .overlay(Rectangle().strokeBorder(fg == Theme.text ? Theme.line : fg.opacity(0.5)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Aktiv-Schalter: gelber Block „■ ACTIVE“

struct ActiveSwitch: View {
    @Binding var isOn: Bool
    @State private var blink = false
    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 8) {
                Rectangle().fill(isOn ? Theme.red : Theme.dim)
                    .frame(width: 8, height: 8)
                    .opacity(isOn && blink ? 0.25 : 1)
                Text(isOn ? "ACTIVE" : "IDLE")
                    .font(Theme.mono(12, .heavy))
                    .tracking(2)
                    .foregroundStyle(isOn ? Color.black : Theme.dim)
            }
            .padding(.horizontal, 14).frame(height: 32)
            .background(Rectangle().fill(isOn ? Theme.yellow : Color.clear))
            .overlay(Rectangle().strokeBorder(isOn ? Theme.yellow : Theme.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.8).repeatForever()) { blink = true }
        }
    }
}

// MARK: - Pegelanzeige: schmale Balken, gelb, oben rot

struct LevelMeter: View {
    var level: Float
    private let segments = 14
    var body: some View {
        let db = 20 * log10(max(Double(level), 1e-5))
        let lit = Int(((db + 48) / 48 * Double(segments)).rounded())
        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { i in
                Rectangle()
                    .fill(i < lit ? (i >= segments - 1 ? Theme.red : (i >= segments - 4 ? Theme.text : Theme.yellow)) : Theme.line)
                    .frame(width: 4, height: 22)
            }
        }
    }
}

// MARK: - Logo: Block „L00P“ + zwei Schrägbalken + „TH13F“ im Rahmen

struct Logo: View {
    var size: CGFloat = 22
    var body: some View {
        HStack(spacing: size * 0.12) {
            Text("L00P")
                .font(Theme.mono(size, .heavy))
                .foregroundStyle(Color.black)
                .padding(.horizontal, size * 0.36)
                .frame(height: size * 1.75)
                .background(Theme.yellow)
            let h = size * 1.75, d = h * 0.42, w = size * 0.3, gap = size * 0.14
            Canvas { ctx, _ in
                for k in 0..<2 {
                    let x0 = CGFloat(k) * (w + gap)
                    var p = Path()
                    p.move(to: CGPoint(x: x0, y: h))
                    p.addLine(to: CGPoint(x: x0 + d, y: 0))
                    p.addLine(to: CGPoint(x: x0 + d + w, y: 0))
                    p.addLine(to: CGPoint(x: x0 + w, y: h))
                    p.closeSubpath()
                    ctx.fill(p, with: .color(Theme.yellow))
                }
            }
            .frame(width: d + 2 * w + gap, height: h)
            Text("TH13F")
                .font(Theme.mono(size, .heavy))
                .foregroundStyle(Theme.yellow)
                .padding(.horizontal, size * 0.32)
                .frame(height: size * 1.75 - 4)
                .overlay(Rectangle().strokeBorder(Theme.yellow, lineWidth: 2))
                .padding(.vertical, 2)
        }
        .accessibilityLabel("L00P//TH13F")
    }
}

// MARK: - Drehregler, flach: Ring, gelber Wertebogen, Zeiger

struct Knob: View {
    @Binding var value: Double          // 0…1
    var label: String
    var color: Color = Theme.yellow
    var display: (Double) -> String = { "\(Int(($0 * 100).rounded()))" }
    var size: CGFloat = 40
    @State private var start: Double?

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().fill(Theme.panelHi)
                Circle().strokeBorder(Theme.line, lineWidth: 1)
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Theme.line, style: StrokeStyle(lineWidth: 3, lineCap: .butt))
                    .rotationEffect(.degrees(135)).padding(-5)
                Circle().trim(from: 0, to: 0.75 * value)
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .butt))
                    .rotationEffect(.degrees(135)).padding(-5)
                Rectangle().fill(color).frame(width: 2, height: size * 0.3)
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
            Text(label.uppercased()).font(Theme.mono(9, .bold)).tracking(1).foregroundStyle(Theme.dim)
            Text(display(value)).font(Theme.mono(10, .medium)).foregroundStyle(Theme.text)
        }
        .frame(minWidth: 52)
    }
}

/// Kleiner Umschalter (z. B. RAMP, WARP)
struct ToggleChip: View {
    let label: String
    @Binding var isOn: Bool
    var color: Color = Theme.yellow
    var onText: Color = .black
    var offText: Color = Theme.text.opacity(0.75)
    var body: some View {
        Button { isOn.toggle() } label: {
            Text(label)
                .font(Theme.mono(11, .bold))
                .tracking(1)
                .foregroundStyle(isOn ? onText : offText)
                .padding(.horizontal, 10).frame(height: 28)
                .background(Rectangle().fill(isOn ? color : Color.clear))
                .overlay(Rectangle().strokeBorder(isOn ? color : offText.opacity(0.4)))
                .contentShape(Rectangle())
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
            .font(Theme.mono(13, .heavy))
            .foregroundStyle(active ? Color.black : Theme.text)
            .frame(width: 54, height: 40)
            .background(Rectangle().fill(active ? Theme.yellow : (down ? Theme.panelHi : Color.clear)))
            .overlay(Rectangle().strokeBorder(active ? Theme.yellow : Theme.line))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !down { down = true; onPress() } }
                .onEnded { _ in down = false; onRelease() })
    }
}

/// Würfel-Knopf
struct DiceButton: View {
    var label: String = ""
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "dice")
                if !label.isEmpty { Text(label).font(Theme.mono(11, .bold)).tracking(1) }
            }
            .foregroundStyle(Theme.yellow)
            .padding(.horizontal, 10).frame(height: 28)
            .overlay(Rectangle().strokeBorder(Theme.yellow, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
