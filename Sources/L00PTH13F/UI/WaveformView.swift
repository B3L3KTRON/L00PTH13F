import AppKit
import SwiftUI

/// Wellenform des geholten Clips mit Beat-Raster, Loop-Fenster und Abspielkopf.
/// Ziehen im Loop = verschieben, Klick daneben = Loop dorthin setzen.
/// Rastet auf Takte ein, mit gedrückter ⌥-Taste auf Schläge.
struct WaveformView: View {
    @ObservedObject var s: Session
    @State private var dragOrigin: Double?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            Canvas { ctx, size in
                draw(ctx: ctx, size: size)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard let c = s.clip, w > 0 else { return }
                        let spp = Double(c.count) / Double(w)
                        if dragOrigin == nil {
                            let x0 = s.loopStart / spp
                            let x1 = (s.loopStart + Double(s.loopLength)) / spp
                            let inside = Double(v.startLocation.x) >= x0 && Double(v.startLocation.x) <= x1
                            dragOrigin = inside ? s.loopStart : Double(v.startLocation.x) * spp
                        }
                        let beats = NSEvent.modifierFlags.contains(.option)
                        s.setLoopStart(dragOrigin! + Double(v.translation.width) * spp, beatsOnly: beats, commit: false)
                    }
                    .onEnded { _ in
                        dragOrigin = nil
                        s.setLoopStart(s.loopStart, beatsOnly: true, commit: true)
                    }
            )
            .frame(width: w, height: h)
        }
    }

    private func draw(ctx: GraphicsContext, size: CGSize) {
        let w = size.width, h = size.height, mid = h / 2
        guard let c = s.clip, !s.peaks.isEmpty else {
            let t = Text(s.isAnalyzing ? "analysiere …" : "noch nichts geholt – Quelle aktivieren, abspielen, GRAB")
                .font(Theme.mono(12)).foregroundColor(Theme.dim)
            ctx.draw(t, at: CGPoint(x: w / 2, y: mid))
            return
        }
        let n = Double(c.count)
        func x(_ sample: Double) -> CGFloat { CGFloat(sample / n) * w }

        // Beat-Raster
        if let a = s.analysis, s.bpm > 0 {
            let beat = 60.0 * c.sampleRate / s.bpm
            let beatPx = x(beat)
            var p = a.first_downbeat.truncatingRemainder(dividingBy: beat)
            var k = Int(((a.first_downbeat - p) / beat).rounded())
            while p < n {
                let isBar = ((k % 4) + 4) % 4 == 0
                if isBar || beatPx > 6 {
                    var path = Path()
                    path.move(to: CGPoint(x: x(p), y: 0))
                    path.addLine(to: CGPoint(x: x(p), y: h))
                    ctx.stroke(path, with: .color(isBar ? Theme.yellow.opacity(0.22) : Color.white.opacity(0.05)),
                               lineWidth: isBar ? 1 : 0.5)
                }
                p += beat; k -= 1
            }
        }

        // Wellenform
        let peaks = s.peaks
        let maxAmp = max(0.02, peaks.reduce(Float(0)) { max($0, max(-$1.0, $1.1)) })
        let scale = CGFloat(0.92 / maxAmp) * mid
        var wave = Path()
        let step = w / CGFloat(peaks.count)
        for (i, pk) in peaks.enumerated() {
            let xx = CGFloat(i) * step
            let top = mid - CGFloat(pk.1) * scale
            let bot = mid - CGFloat(pk.0) * scale
            wave.addRect(CGRect(x: xx, y: top, width: max(1, step * 0.8), height: max(1, bot - top)))
        }
        ctx.fill(wave, with: .color(Color(hex: 0x4A4A52)))

        // Loop-Fenster
        guard s.loopLength > 0 else { return }
        let lx = x(s.loopStart), lw = x(Double(s.loopLength))
        let loopRect = CGRect(x: lx, y: 0, width: lw, height: h)
        ctx.fill(Path(loopRect), with: .color(Theme.yellow.opacity(0.08)))
        var inner = ctx
        inner.clip(to: Path(loopRect))
        inner.fill(wave, with: .color(Theme.yellow))
        ctx.stroke(Path(roundedRect: loopRect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 3),
                   with: .color(Theme.yellow), lineWidth: 1.5)

        // Reiter oben am Loop
        let tab = CGRect(x: lx, y: 0, width: min(lw, 74), height: 16)
        ctx.fill(Path(roundedRect: tab, cornerRadius: 3), with: .color(Theme.yellow))
        ctx.draw(Text("\(s.bars) BAR\(s.bars == 1 ? "" : "S")").font(Theme.mono(10, .heavy)).foregroundColor(.black),
                 at: CGPoint(x: tab.midX, y: tab.midY))

        // Abspielkopf
        if s.isPlaying {
            let px = lx + lw * CGFloat(s.playhead)
            var ph = Path()
            ph.move(to: CGPoint(x: px, y: 0)); ph.addLine(to: CGPoint(x: px, y: h))
            var glow = ctx
            glow.addFilter(.blur(radius: 4))
            glow.stroke(ph, with: .color(Theme.mint), lineWidth: 4)
            ctx.stroke(ph, with: .color(Theme.mint), lineWidth: 1.5)
        }
    }
}
