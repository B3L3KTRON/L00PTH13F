import AVFoundation
import Foundation
import os
import TLCore

/// Echtzeitsicherer Loop-Player rund um die C-Engine (TLEngine).
/// - Render-Callback (AVAudioSourceNode) ruft tl_engine_process auf vorab allokierten Puffern.
/// - Ein neuer Loop wird als "pending" hinterlegt und exakt an der Loopgrenze übernommen.
/// - Speicher wird nie im Audio-Thread freigegeben.
/// - Warp/Key-Lock: AVAudioUnitTimePitch hinter der Engine.
final class LoopPlayer {
    private let engine = AVAudioEngine()
    private let timePitch = AVAudioUnitTimePitch()
    let state: LoopState
    private var node: AVAudioSourceNode!

    init(sampleRate: Double = AudioClip.workingRate) {
        state = LoopState(sampleRate: sampleRate)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let st = state
        node = AVAudioSourceNode(format: fmt) { _, ts, frameCount, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl)
            let n = Int(frameCount)
            guard list.count >= 1, let l = list[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let r = list.count > 1 ? (list[1].mData?.assumingMemoryBound(to: Float.self) ?? l) : l
            st.render(l, r, n, hostTime: ts.pointee.mHostTime)
            return noErr
        }
        engine.attach(node)
        engine.attach(timePitch)
        engine.connect(node, to: timePitch, format: fmt)
        engine.connect(timePitch, to: engine.mainMixerNode, format: fmt)
    }

    var isPlaying: Bool { state.isPlaying }

    private func ensureRunning() throws {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    /// Neuer Loop: läuft die Wiedergabe, wird an der Loopgrenze getauscht.
    func setLoop(_ clip: AudioClip) {
        state.set(clip)
        state.collect()
    }

    func play() throws {
        try ensureRunning()
        state.setPlaying(true)
    }

    func stop() {
        state.setPlaying(false)
        state.collect()
    }

    func clear() {
        state.setPlaying(false)
        state.clearBuffers()
        state.collect()
    }

    /// Pad anspielen – auch wenn der Loop nicht läuft.
    func triggerPad(_ pad: Int, semis: Float, velocity: Float) {
        try? ensureRunning()
        state.withEngine { tl_engine_trigger_pad($0, Int32(pad), semis, velocity) }
    }

    /// Warp (Tempo) und Key-Lock (Tonhöhe in Cent), unabhängig voneinander.
    func setWarp(rate: Double, cents: Double) {
        timePitch.rate = Float(min(max(rate, 0.25), 4.0))
        timePitch.pitch = Float(min(max(cents, -2400), 2400))
    }

    var position: Double { state.position }
    var currentSlice: Int { state.currentSlice }
    var currentStep: Int { state.currentStep }

    func housekeeping() { state.collect() }

    /// Zugriff auf die Engine unter Lock (Parameter setzen).
    func withEngine(_ body: (OpaquePointer) -> Void) { state.withEngine(body) }
}

final class LoopState: @unchecked Sendable {
    private struct Buf {
        let l: UnsafeMutablePointer<Float>
        let r: UnsafeMutablePointer<Float>
        let len: Int
        func free() { l.deallocate(); r.deallocate() }
    }

    let engine: OpaquePointer
    private let lk: UnsafeMutablePointer<os_unfair_lock>
    private var cur: Buf?
    private var pending: Buf?
    private var retired = [Buf?](repeating: nil, count: 16)
    private var pos = 0
    private var playing = false

    /// Optionaler Takt-Sync (Ableton Link): liefert für den Host-Zeitpunkt die
    /// Soll-Position im Loop (in Samples) oder -1. Wird im Audio-Thread gerufen.
    var syncPosition: ((UInt64, Int) -> Int)?

    init(sampleRate: Double) {
        engine = tl_engine_new(Int32(sampleRate))!
        lk = .allocate(capacity: 1)
        lk.initialize(to: os_unfair_lock())
    }

    deinit {
        cur?.free(); pending?.free()
        for b in retired { b?.free() }
        tl_engine_free(engine)
        lk.deallocate()
    }

    func withEngine(_ body: (OpaquePointer) -> Void) {
        os_unfair_lock_lock(lk)
        body(engine)
        os_unfair_lock_unlock(lk)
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
            if let p = pending { retire(p); pending = nil }
            cur = b
            pos = 0
        } else {
            if let p = pending { retire(p) }   // nur der zuletzt gewählte Loop zählt
            pending = b
        }
        os_unfair_lock_unlock(lk)
    }

    func clearBuffers() {
        os_unfair_lock_lock(lk)
        if let c = cur { retire(c) }
        if let p = pending { retire(p) }
        cur = nil; pending = nil; pos = 0
        tl_engine_reset(engine)
        os_unfair_lock_unlock(lk)
    }

    func setPlaying(_ on: Bool) {
        os_unfair_lock_lock(lk)
        if on && !playing {
            pos = 0
            if let p = pending { if let c = cur { retire(c) }; cur = p; pending = nil }
        }
        if !on { tl_engine_stutter(engine, 0, 16, 0, 0) }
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

    var currentSlice: Int {
        os_unfair_lock_lock(lk); defer { os_unfair_lock_unlock(lk) }
        guard playing, let c = cur else { return -1 }
        return Int(tl_engine_current_slice(engine, pos, c.len))
    }

    var currentStep: Int {
        os_unfair_lock_lock(lk); defer { os_unfair_lock_unlock(lk) }
        guard playing else { return -1 }
        return Int(tl_engine_current_step(engine, pos))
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

    func render(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int, hostTime: UInt64) {
        guard os_unfair_lock_trylock(lk) else {
            outL.update(repeating: 0, count: n)
            if outR != outL { outR.update(repeating: 0, count: n) }
            return
        }
        defer { os_unfair_lock_unlock(lk) }
        guard var c = cur else {
            outL.update(repeating: 0, count: n)
            if outR != outL { outR.update(repeating: 0, count: n) }
            return
        }
        if !playing {
            // Pads vorhören (und Effektfahnen ausklingen lassen)
            tl_engine_process_pads(engine, c.l, c.r, c.len, outL, outR, Int32(n))
            return
        }
        if let sync = syncPosition {
            let want = sync(hostTime, c.len)
            if want >= 0 {
                let d = abs(want - pos)
                let drift = min(d, c.len - d)
                if drift > 480 { pos = want }   // > 10 ms daneben: nachziehen
            }
        }
        var off = 0
        while off < n {
            let toEnd = c.len - pos
            let m = min(n - off, toEnd)
            var p = pos
            tl_engine_process(engine, c.l, c.r, c.len, &p, outL + off, outR + off, Int32(m))
            pos = p
            off += m
            if pos == 0, let nx = pending {      // Loopgrenze: Tausch
                retire(c); cur = nx; c = nx; pending = nil
            }
        }
    }
}
