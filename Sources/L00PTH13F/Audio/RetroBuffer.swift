import Foundation

/// Ringpuffer, der ständig die letzten N Sekunden Stereo-Audio hält.
/// Schreiben: Capture-Queue. Lesen: beliebiger Thread (Schnappschuss).
final class RetroBuffer: @unchecked Sendable {
    let sampleRate: Double
    let capacity: Int
    private var l: [Float]
    private var r: [Float]
    private var writePos = 0
    private var filled = 0
    private var total = 0          // seit dem letzten Reset geschriebene Frames (ohne Obergrenze)
    private var peak: Float = 0
    private let lock = NSLock()

    init(seconds: Double, sampleRate: Double) {
        self.sampleRate = sampleRate
        capacity = Int(seconds * sampleRate)
        l = [Float](repeating: 0, count: capacity)
        r = [Float](repeating: 0, count: capacity)
    }

    var filledSeconds: Double {
        lock.lock(); defer { lock.unlock() }
        return Double(filled) / sampleRate
    }

    var capacitySeconds: Double { Double(capacity) / sampleRate }

    /// Frames seit dem letzten Reset (läuft über die 5 Minuten hinaus weiter).
    var totalFrames: Int {
        lock.lock(); defer { lock.unlock() }
        return total
    }

    /// Spitzenpegel seit dem letzten Abruf (für die Pegelanzeige).
    func takePeak() -> Float {
        lock.lock(); defer { lock.unlock() }
        let p = peak; peak = 0; return p
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        writePos = 0; filled = 0; peak = 0; total = 0
    }

    func write(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        lock.lock(); defer { lock.unlock() }
        var src = 0
        // Bei Riesenblöcken nur das Ende behalten
        if count > capacity { src = count - capacity }
        var remaining = count - src
        for i in src..<count { let a = max(abs(left[i]), abs(right[i])); if a > peak { peak = a } }
        while remaining > 0 {
            let chunk = min(remaining, capacity - writePos)
            l.withUnsafeMutableBufferPointer { $0.baseAddress!.advanced(by: writePos).update(from: left + src, count: chunk) }
            r.withUnsafeMutableBufferPointer { $0.baseAddress!.advanced(by: writePos).update(from: right + src, count: chunk) }
            writePos = (writePos + chunk) % capacity
            src += chunk
            remaining -= chunk
        }
        filled = min(capacity, filled + count)
        total += count
    }

    /// Kopie der letzten `seconds` Sekunden (oder weniger, wenn noch nicht so viel da ist).
    func snapshot(seconds: Double) -> AudioClip {
        lock.lock(); defer { lock.unlock() }
        let n = min(filled, Int(seconds * sampleRate))
        var outL = [Float](repeating: 0, count: n)
        var outR = [Float](repeating: 0, count: n)
        var start = writePos - n
        if start < 0 { start += capacity }
        let first = min(n, capacity - start)
        for i in 0..<first { outL[i] = l[start + i]; outR[i] = r[start + i] }
        for i in 0..<(n - first) { outL[first + i] = l[i]; outR[first + i] = r[i] }
        return AudioClip(l: outL, r: outR, sampleRate: sampleRate)
    }
}
