import AVFoundation
import Foundation
import os

/// Echtzeitsicherer Loop-Player.
/// - Render-Callback (AVAudioSourceNode) liest aus vorab allokierten Puffern.
/// - Ein neuer Loop wird als "pending" hinterlegt und exakt an der Loopgrenze
///   übernommen – egal wie oft man würfelt oder zieht, es bleibt im Takt.
/// - Speicher wird nie im Audio-Thread freigegeben (Retired-Slots, Aufräumen
///   im Main-Thread).
final class LoopPlayer {
    private let engine = AVAudioEngine()
    private let state = LoopState()
    private var node: AVAudioSourceNode!

    init(sampleRate: Double = AudioClip.workingRate) {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let st = state
        node = AVAudioSourceNode(format: fmt) { _, _, frameCount, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl)
            let n = Int(frameCount)
            guard list.count >= 1, let l = list[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let r = list.count > 1 ? (list[1].mData?.assumingMemoryBound(to: Float.self) ?? l) : l
            st.render(l, r, n)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
    }

    var isPlaying: Bool { state.isPlaying }

    /// Startet die Wiedergabe oder tauscht den Loop an der nächsten Loopgrenze.
    func play(_ clip: AudioClip) throws {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
        state.set(clip)
        state.setPlaying(true)
        state.collect()
    }

    func stop() {
        state.setPlaying(false)
        state.collect()
    }

    /// Position im Loop 0..1.
    var position: Double { state.position }

    /// Gibt ausgemusterte Puffer frei (regelmäßig im Main-Thread aufrufen).
    func housekeeping() { state.collect() }
}

final class LoopState: @unchecked Sendable {
    private struct Buf {
        let l: UnsafeMutablePointer<Float>
        let r: UnsafeMutablePointer<Float>
        let len: Int
        func free() { l.deallocate(); r.deallocate() }
    }

    private let lk: UnsafeMutablePointer<os_unfair_lock>
    private var cur: Buf?
    private var pending: Buf?
    private var retired = [Buf?](repeating: nil, count: 16)
    private var pos = 0
    private var playing = false

    init() {
        lk = .allocate(capacity: 1)
        lk.initialize(to: os_unfair_lock())
    }

    deinit {
        cur?.free(); pending?.free()
        for b in retired { b?.free() }
        lk.deallocate()
    }

    // MARK: Main-Thread

    func set(_ clip: AudioClip) {
        let n = clip.count
        guard n > 0 else { return }
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        clip.l.withUnsafeBufferPointer { l.initialize(from: $0.baseAddress!, count: n) }
        clip.r.withUnsafeBufferPointer { r.initialize(from: $0.baseAddress!, count: n) }
        let b = Buf(l: l, r: r, len: n)
        os_unfair_lock_lock(lk)
        if !playing || cur == nil {
            if let c = cur { retire(c) }
            cur = b
            pos = 0
        } else {
            if let p = pending { retire(p) }   // nur der zuletzt gewählte Loop zählt
            pending = b
        }
        os_unfair_lock_unlock(lk)
    }

    func setPlaying(_ on: Bool) {
        os_unfair_lock_lock(lk)
        if on && !playing {
            pos = 0
            if let p = pending { if let c = cur { retire(c) }; cur = p; pending = nil }
        }
        playing = on
        os_unfair_lock_unlock(lk)
    }

    var isPlaying: Bool {
        os_unfair_lock_lock(lk); defer { os_unfair_lock_unlock(lk) }
        return playing
    }

    var position: Double {
        os_unfair_lock_lock(lk); defer { os_unfair_lock_unlock(lk) }
        guard let c = cur, c.len > 0 else { return 0 }
        return Double(pos) / Double(c.len)
    }

    /// Gibt ausgemusterte Puffer frei (nur im Main-Thread aufrufen).
    func collect() {
        var toFree: [Buf] = []
        os_unfair_lock_lock(lk)
        for i in retired.indices { if let b = retired[i] { toFree.append(b); retired[i] = nil } }
        os_unfair_lock_unlock(lk)
        for b in toFree { b.free() }
    }

    // nur unter Lock aufrufen; alloziert nichts
    private func retire(_ b: Buf) {
        for i in retired.indices where retired[i] == nil { retired[i] = b; return }
        // alle Slots voll (sollte nie passieren): lieber leaken als im Audio-Thread freigeben
    }

    // MARK: Audio-Thread

    func render(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int) {
        guard os_unfair_lock_trylock(lk) else {
            outL.update(repeating: 0, count: n)
            if outR != outL { outR.update(repeating: 0, count: n) }
            return
        }
        defer { os_unfair_lock_unlock(lk) }
        guard playing, var c = cur else {
            outL.update(repeating: 0, count: n)
            if outR != outL { outR.update(repeating: 0, count: n) }
            return
        }
        for i in 0..<n {
            if pos >= c.len {
                pos = 0
                if let p = pending { retire(c); cur = p; c = p; pending = nil }
            }
            outL[i] = c.l[pos]
            outR[i] = c.r[pos]
            pos += 1
        }
    }
}
