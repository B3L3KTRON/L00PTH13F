import AppKit
import SwiftUI

/// Wellenform mit Beat-Raster und Loop-Fenster.
/// Zwei Ebenen: die statische Zeichnung wird nur neu berechnet, wenn sich Clip,
/// Raster oder Loop ändern; der Abspielkopf liegt als eigene, billige Ebene darüber.
/// Ziehen im Loop = verschieben, Klick daneben = Loop dorthin setzen.
/// Rastet auf Takte ein, mit gedrückter ⌥-Taste auf Schläge.
struct WaveformView: View {
    @ObservedObject var s: Session
    @State private var dragOrigin: Double?

    var body: some View {
        let snap = WaveSnapshot(
            version: s.peaksVersion, count: s.clip?.count ?? 0, sampleRate: s.clip?.sampleRate ?? 48000,
            firstDownbeat: s.analysis?.first_downbeat, bpm: s.bpm,
            loopStart: s.loopStart, loopLength: s.loopLength, bars: s.bars, analyzing: s.isAnalyzing)
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                WaveformCanvas(snap: snap, peaks: s.peaks).equatable()
                if s.isPlaying && snap.count > 0 && snap.loopLength > 0 {
                    PlayheadLayer(state: s.playheadState,
                                  start: snap.loopStart / Double(snap.count),
                                  width: Double(snap.loopLength) / Double(snap.count))
                }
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
        }
    }
}

struct WaveSnapshot: Equatable {
    var version: Int
    var count: Int
    var sampleRate: Double
    var firstDownbeat: Double?
    var bpm: Double
    var loopStart: Double
    var loopLength: Int
    var bars: Int
    var analyzing: Bool
}

struct WaveformCanvas: View, Equatable {
    let snap: WaveSnapshot
    let peaks: [(Float, Float)]

    static func == (a: WaveformCanvas, b: WaveformCanvas) -> Bool { a.snap == b.snap }

    var body: some View {
        Canvas(rendersAsynchronously: true) { ctx, size in draw(ctx: ctx, size: size) }
            .drawingGroup()
    }

    private func draw(ctx: GraphicsContext, size: CGSize) {
        let w = size.width, h = size.height, mid = h / 2
        guard snap.count > 0, !peaks.isEmpty else {
            let t = Text(snap.analyzing ? "analysiere …" : "noch nichts geholt – Quelle aktivieren, abspielen, GRAB")
                .font(Theme.mono(12)).foregroundColor(Theme.dim)
            ctx.draw(t, at: CGPoint(x: w / 2, y: mid))
            return
        }
        let n = Double(snap.count)
        func x(_ sample: Double) -> CGFloat { CGFloat(sample / n) * w }

        // Beat-Raster: Takte und Schläge je als ein Pfad
        if let fdb = snap.firstDownbeat, snap.bpm > 0 {
            let beat = 60.0 * snap.sampleRate / snap.bpm
            var bars = Path(), beats = Path()
            var p = fdb.truncatingRemainder(dividingBy: beat)
            var k = Int(((fdb - p) / beat).rounded())
            let showBeats = x(beat) > 6
            while p < n {
                let isBar = ((k % 4) + 4) % 4 == 0
                if isBar { bars.move(to: CGPoint(x: x(p), y: 0)); bars.addLine(to: CGPoint(x: x(p), y: h)) }
                else if showBeats { beats.move(to: CGPoint(x: x(p), y: 0)); beats.addLine(to: CGPoint(x: x(p), y: h)) }
                p += beat; k -= 1
            }
            ctx.stroke(beats, with: .color(Color.white.opacity(0.05)), lineWidth: 0.5)
            ctx.stroke(bars, with: .color(Theme.yellow.opacity(0.22)), lineWidth: 1)

            // Taktnummern unten (jeder 2. Takt, bei engem Raster seltener)
            let barLen = beat * 4
            let every = max(2, Int((28 / max(1, x(barLen))).rounded(.up)))
            var b = 0
            while fdb + Double(b) * barLen < n {
                if b % every == 0 {
                    ctx.draw(Text("\(b + 1)").font(Theme.mono(9)).foregroundColor(Theme.dim),
                             at: CGPoint(x: x(fdb + Double(b) * barLen) + 3, y: h - 6), anchor: .leading)
                }
                b += 1
            }
        }

        // Wellenform
        let maxAmp = max(0.02, peaks.reduce(Float(0)) { max($0, max(-$1.0, $1.1)) })
        let scale = CGFloat(0.92 / maxAmp) * mid
        var wave = Path()
        let step = w / CGFloat(peaks.count)
        for (i, pk) in peaks.enumerated() {
            let top = mid - CGFloat(pk.1) * scale
            let bot = mid - CGFloat(pk.0) * scale
            wave.addRect(CGRect(x: CGFloat(i) * step, y: top, width: max(1, step * 0.8), height: max(1, bot - top)))
        }
        ctx.fill(wave, with: .color(Color(hex: 0x4A4A52)))

        // Loop-Fenster
        guard snap.loopLength > 0 else { return }
        let lx = x(snap.loopStart), lw = x(Double(snap.loopLength))
        let loopRect = CGRect(x: lx, y: 0, width: lw, height: h)
        ctx.fill(Path(loopRect), with: .color(Theme.yellow.opacity(0.08)))
        var inner = ctx
        inner.clip(to: Path(loopRect))
        inner.fill(wave, with: .color(Theme.yellow))
        ctx.stroke(Path(roundedRect: loopRect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 2),
                   with: .color(Theme.yellow), lineWidth: 1.5)
        let tab = CGRect(x: lx, y: 0, width: min(lw, 74), height: 16)
        ctx.fill(Path(roundedRect: tab, cornerRadius: 3), with: .color(Theme.yellow))
        ctx.draw(Text("\(snap.bars) BAR\(snap.bars == 1 ? "" : "S")").font(Theme.mono(10, .heavy)).foregroundColor(.black),
                 at: CGPoint(x: tab.midX, y: tab.midY))
    }
}

/// Abspielkopf als eigene Ebene – beobachtet nur die Position.
struct PlayheadLayer: View {
    @ObservedObject var state: PlayheadState
    let start: Double
    let width: Double

    var body: some View {
        GeometryReader { g in
            let px = g.size.width * CGFloat(start + width * state.position)
            Rectangle()
                .fill(Theme.mint)
                .frame(width: 1.5, height: g.size.height)
                .offset(x: px)
        }
        .allowsHitTesting(false)
    }
}
