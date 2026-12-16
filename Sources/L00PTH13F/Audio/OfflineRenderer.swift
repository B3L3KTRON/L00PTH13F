import AVFoundation
import Foundation
import TLCore

/// Offline-Rendering für Export und Bibliothek:
/// 1. Slicer + Sampler + Effekte über eine Kopie der Live-Engine (nahtlos inkl. Fahnen)
/// 2. optional Warp/Key-Lock über AVAudioUnitTimePitch im Offline-Modus
enum OfflineRenderer {
    /// Rendert den Loop mit den aktuellen Engine-Einstellungen.
    static func process(loop: AudioClip, player: LoopPlayer) -> AudioClip {
        guard let tmp = tl_engine_new(Int32(loop.sampleRate)) else { return loop }
        defer { tl_engine_free(tmp) }
        player.withEngine { live in tl_engine_copy_settings(tmp, live) }
        let n = loop.count
        var oL = [Float](repeating: 0, count: n)
        var oR = [Float](repeating: 0, count: n)
        loop.l.withUnsafeBufferPointer { lp in
            loop.r.withUnsafeBufferPointer { rp in
                oL.withUnsafeMutableBufferPointer { ol in
                    oR.withUnsafeMutableBufferPointer { orr in
                        tl_engine_render(tmp, lp.baseAddress, rp.baseAddress, n, ol.baseAddress, orr.baseAddress)
                    }
                }
            }
        }
        return AudioClip(l: oL, r: oR, sampleRate: loop.sampleRate)
    }

    /// Tempo (rate) und Tonhöhe (cents) ändern. Ergebnis ist exakt `targetLength`
    /// Samples lang und loopt nahtlos (eingeschwungener Zustand aus drei Durchläufen).
    static func warp(_ clip: AudioClip, rate: Double, cents: Double, targetLength: Int) throws -> AudioClip {
        let sr = clip.sampleRate
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2),
              let src = clip.pcmBuffer() else { throw RenderError.format }
        let eng = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let tp = AVAudioUnitTimePitch()
        tp.rate = Float(rate)
        tp.pitch = Float(cents)
        try eng.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
        eng.attach(player); eng.attach(tp)
        eng.connect(player, to: tp, format: fmt)
        eng.connect(tp, to: eng.mainMixerNode, format: fmt)
        try eng.start()
        player.scheduleBuffer(src, at: nil, options: .loops, completionHandler: nil)
        player.play()

        let latency = Int((tp.auAudioUnit.latency * sr).rounded())
        let total = targetLength * 3 + latency + 4096
        var L = [Float](), R = [Float]()
        L.reserveCapacity(total); R.reserveCapacity(total)
        guard let out = AVAudioPCMBuffer(pcmFormat: eng.manualRenderingFormat, frameCapacity: 4096) else { throw RenderError.format }
        while L.count < total {
            let want = AVAudioFrameCount(min(4096, total - L.count))
            let st = try eng.renderOffline(want, to: out)
            guard st == .success, let ch = out.floatChannelData else { break }
            let m = Int(out.frameLength)
            L.append(contentsOf: UnsafeBufferPointer(start: ch[0], count: m))
            R.append(contentsOf: UnsafeBufferPointer(start: out.format.channelCount > 1 ? ch[1] : ch[0], count: m))
        }
        player.stop(); eng.stop()
        let start = targetLength + latency      // zweiter Durchlauf, latenzkorrigiert
        guard L.count >= start + targetLength else { throw RenderError.short }
        return AudioClip(l: Array(L[start..<start + targetLength]), r: Array(R[start..<start + targetLength]), sampleRate: sr)
    }

    enum RenderError: LocalizedError {
        case format, short
        var errorDescription: String? {
            switch self {
            case .format: return "Audioformat für den Offline-Render nicht verfügbar."
            case .short: return "Offline-Render zu kurz."
            }
        }
    }
}

/// Stem-Trennung "light" (DSP) über TLCore.
enum StemSplitter {
    private final class ProgressBox { let f: (Double) -> Void; init(_ f: @escaping (Double) -> Void) { self.f = f } }

    /// Liefert [Drums, Bass, Vocals, Other].
    static func split(_ clip: AudioClip, progress: @escaping (Double) -> Void) -> [AudioClip]? {
        let n = clip.count
        guard n > 0 else { return nil }
        let bufs = (0..<8).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: n) }
        defer { bufs.forEach { $0.deallocate() } }
        let ptrs: [UnsafeMutablePointer<Float>?] = bufs
        let box = Unmanaged.passRetained(ProgressBox(progress))
        defer { box.release() }
        let rc = clip.l.withUnsafeBufferPointer { lp in
            clip.r.withUnsafeBufferPointer { rp in
                ptrs.withUnsafeBufferPointer { pp in
                    tl_stems(lp.baseAddress, rp.baseAddress, Int32(n), Int32(clip.sampleRate), pp.baseAddress,
                             { frac, ctx in
                                 guard let ctx else { return }
                                 Unmanaged<ProgressBox>.fromOpaque(ctx).takeUnretainedValue().f(frac)
                             }, box.toOpaque())
                }
            }
        }
        guard rc == 0 else { return nil }
        return (0..<4).map { s in
            AudioClip(l: Array(UnsafeBufferPointer(start: bufs[2 * s], count: n)),
                      r: Array(UnsafeBufferPointer(start: bufs[2 * s + 1], count: n)),
                      sampleRate: clip.sampleRate)
        }
    }
}
