import AVFoundation
import Foundation

/// Stereo-Audio im Speicher (Float32, nicht verschachtelt).
struct AudioClip {
    var l: [Float]
    var r: [Float]
    var sampleRate: Double

    var count: Int { l.count }
    var duration: Double { Double(count) / sampleRate }

    /// Mono-Mischung für die Analyse.
    func mono() -> [Float] {
        var m = [Float](repeating: 0, count: count)
        for i in 0..<count { m[i] = 0.5 * (l[i] + r[i]) }
        return m
    }

    func pcmBuffer() -> AVAudioPCMBuffer? {
        guard count > 0,
              let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(count)),
              let ch = buf.floatChannelData else { return nil }
        buf.frameLength = AVAudioFrameCount(count)
        l.withUnsafeBufferPointer { ch[0].update(from: $0.baseAddress!, count: count) }
        r.withUnsafeBufferPointer { ch[1].update(from: $0.baseAddress!, count: count) }
        return buf
    }

    /// RMS eines Ausschnitts (für "Randomize": leise Stellen meiden).
    func rms(from start: Int, length: Int) -> Float {
        let s = max(0, start), e = min(count, start + length)
        guard e > s else { return 0 }
        var acc: Float = 0
        var i = s
        while i < e { let v = 0.5 * (l[i] + r[i]); acc += v * v; i += 4 }
        return sqrt(acc / Float((e - s + 3) / 4))
    }

    /// Peak-Paare (min, max) für die Wellenformanzeige.
    func peaks(buckets: Int) -> [(Float, Float)] {
        guard count > 0, buckets > 0 else { return [] }
        var out = [(Float, Float)](repeating: (0, 0), count: buckets)
        let per = max(1, count / buckets)
        for b in 0..<buckets {
            let s = b * count / buckets
            let e = min(count, s + per)
            var lo: Float = 0, hi: Float = 0
            var i = s
            while i < e {
                let v = 0.5 * (l[i] + r[i])
                if v < lo { lo = v }
                if v > hi { hi = v }
                i += 1
            }
            out[b] = (lo, hi)
        }
        return out
    }

    /// Abtastratenwandlung (höchste Qualität), Ergebnis Stereo.
    func resampled(to rate: Double) -> AudioClip? {
        if abs(rate - sampleRate) < 0.5 { return self }
        guard let inBuf = pcmBuffer(),
              let outFmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let conv = AVAudioConverter(from: inBuf.format, to: outFmt) else { return nil }
        conv.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        let cap = AVAudioFrameCount(Double(count) * rate / sampleRate) + 4096
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: cap) else { return nil }
        var fed = false
        var err: NSError?
        let st = conv.convert(to: outBuf, error: &err) { _, s in
            if fed { s.pointee = .endOfStream; return nil }
            fed = true
            s.pointee = .haveData
            return inBuf
        }
        guard st != .error, let ch = outBuf.floatChannelData else { return nil }
        let n = Int(outBuf.frameLength)
        return AudioClip(l: Array(UnsafeBufferPointer(start: ch[0], count: n)),
                         r: Array(UnsafeBufferPointer(start: ch[1], count: n)), sampleRate: rate)
    }

    /// Auf exakt n Samples kürzen oder mit Stille auffüllen.
    func fitted(to n: Int) -> AudioClip {
        if count == n { return self }
        if count > n { return AudioClip(l: Array(l[0..<n]), r: Array(r[0..<n]), sampleRate: sampleRate) }
        let pad = [Float](repeating: 0, count: n - count)
        return AudioClip(l: l + pad, r: r + pad, sampleRate: sampleRate)
    }

    // MARK: Datei-Import (beliebiges Format -> 48 kHz Stereo)

    static let workingRate: Double = 48_000

    static func load(url: URL, maxSeconds: Double = 600) throws -> AudioClip {
        let file = try AVAudioFile(forReading: url)
        let inFmt = file.processingFormat
        let frames = AVAudioFrameCount(min(Double(file.length), maxSeconds * inFmt.sampleRate))
        guard frames > 0, let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: frames) else {
            throw ClipError.empty
        }
        try file.read(into: inBuf, frameCount: frames)

        var src = inBuf
        if inFmt.sampleRate != workingRate {
            guard let outFmt = AVAudioFormat(standardFormatWithSampleRate: workingRate,
                                             channels: inFmt.channelCount),
                  let conv = AVAudioConverter(from: inFmt, to: outFmt) else { throw ClipError.convert }
            let cap = AVAudioFrameCount(Double(inBuf.frameLength) * workingRate / inFmt.sampleRate) + 4096
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: cap) else { throw ClipError.convert }
            var fed = false
            var err: NSError?
            let status = conv.convert(to: outBuf, error: &err) { _, st in
                if fed { st.pointee = .endOfStream; return nil }
                fed = true
                st.pointee = .haveData
                return inBuf
            }
            if status == .error { throw err ?? ClipError.convert }
            src = outBuf
        }
        guard let ch = src.floatChannelData else { throw ClipError.convert }
        let n = Int(src.frameLength)
        let l = Array(UnsafeBufferPointer(start: ch[0], count: n))
        let r = src.format.channelCount > 1 ? Array(UnsafeBufferPointer(start: ch[1], count: n)) : l
        return AudioClip(l: l, r: r, sampleRate: workingRate)
    }

    enum ClipError: LocalizedError {
        case empty, convert
        var errorDescription: String? {
            switch self {
            case .empty: return "Die Datei enthält kein Audio."
            case .convert: return "Die Datei konnte nicht nach 48 kHz umgewandelt werden."
            }
        }
    }
}
