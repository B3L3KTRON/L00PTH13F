import AppKit
import Foundation
import TLCore
import UniformTypeIdentifiers

/// Zentrale Steuerung: Capture -> Grab -> Analyse -> Stems -> Loop -> Engine (Slicer/Stutter/Sampler/FX)
/// -> Warp/Key-Lock -> Wiedergabe / Export / Bibliothek.
@MainActor
final class Session: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case loop = "LOOP", slicer = "SLICER", sampler = "SAMPLER", fx = "FX", library = "LIBRARY", midi = "MIDI"
        var id: String { rawValue }
    }

    enum Stem: Int, CaseIterable, Identifiable {
        case full = 0, drums, bass, vocals, other
        var id: Int { rawValue }
        var title: String { ["FULL", "DRUMS", "BASS", "VOCALS", "OTHER"][rawValue] }
    }

    @Published var tab: Tab = .loop

    // Quelle & Capture
    @Published var apps: [SourceApp] = []
    @Published var selectedApp: String? = nil          // nil = alle Apps
    @Published private(set) var isCapturing = false
    @Published var grabSeconds: Double = 30
    @Published var needsPermission = false

    // Clip & Analyse
    @Published private(set) var clip: AudioClip?
    @Published private(set) var peaks: [(Float, Float)] = [] { didSet { peaksVersion &+= 1 } }
    private(set) var peaksVersion = 0
    @Published private(set) var isAnalyzing = false
    @Published private(set) var analysis: TLAnalysis?
    @Published private(set) var bpm: Double = 120
    @Published private(set) var keyName: String = "–"
    @Published private(set) var keyRoot = 0
    @Published private(set) var keyMinor = false
    @Published private(set) var keyConfidence: Double = 0
    @Published private(set) var tempoConfidence: Double = 0
    @Published private(set) var sourceName: String = ""
    @Published private(set) var canUndoClear = false

    // Stems
    @Published var stem: Stem = .full { didSet { if stem != oldValue { stemChanged() } } }
    @Published private(set) var stemProgress: Double?
    @Published var aiStems = UserDefaults.standard.object(forKey: "aiStems") as? Bool ?? true {
        didSet { UserDefaults.standard.set(aiStems, forKey: "aiStems"); if aiStems != oldValue { stems = nil; stemChanged() } }
    }
    @Published private(set) var stemsAreAI = false
    private var stems: [AudioClip]?
    let demucs = DemucsModel()

    // Loop
    @Published var bars: Int = 2 { didSet { if bars != oldValue { recut() } } }
    @Published private(set) var loopStart: Double = 0     // Samples im Clip
    @Published private(set) var loopLength: Int = 0
    @Published private(set) var loop: AudioClip?
    @Published private(set) var isPlaying = false

    // Slicer
    @Published var slicerOn = false { didSet { pushSlicer() } }
    @Published var sliceCount = 8 { didSet { pushSlicer() } }
    @Published var sliceSteps: [TLSliceStep] = Session.identitySteps() { didSet { pushSlicer() } }
    @Published var slicerAmount: Double = 0.5

    // Stutter
    @Published private(set) var stutterDiv: Int?
    @Published var stutterRamp = false
    @Published var stutterDrop = false

    // FX
    @Published var fx: TLFXParams = Session.defaultFX() { didSet { pushFX() } }
    @Published var fxAmount: Double = 0.6

    // Sampler
    @Published var sampler = SamplerModel() { didSet { if sampler != oldValue { pushSampler() } } }
    @Published var selectedPad = 0
    @Published var samplerAmount: Double = 0.5

    // Warp / Key-Lock / Link
    @Published var warpOn = false { didSet { pushWarp() } }
    @Published var targetBPM: Double = 120 { didSet { pushWarp() } }
    @Published var keyLockOn = false { didSet { pushWarp() } }
    @Published var targetKeyRoot = 9 { didSet { pushWarp() } }
    @Published var targetKeyMinor = true { didSet { pushWarp() } }
    @Published var linkOn = false { didSet { setLink(linkOn) } }
    @Published private(set) var linkPeers = 0

    @Published var status: String = "Quelle wählen, aktivieren, abspielen – dann GRAB."

    static let barChoices = [1, 2, 4, 8, 16]
    let retro = RetroBuffer(seconds: 300, sampleRate: AudioClip.workingRate)
    let meters = Meters()
    let playheadState = PlayheadState()
    let steps = StepState()
    private var recordMark = 0
    let library = LibraryStore()
    let midi = MIDIController()
    let link = LinkSession()
    private lazy var engine = CaptureEngine(buffer: retro)
    let player = LoopPlayer()
    private var timer: Timer?
    private var analysisTask: Task<Void, Never>?
    private var stemTask: Task<Void, Never>?
    private var undo: (clip: AudioClip, source: String, analysis: TLAnalysis?, stems: [AudioClip]?)?

    init() {
        pushFX(); pushSlicer(); pushSampler(); pushWarp()
        midi.onTarget = { [weak self] t, v in self?.handleMIDI(t, v) }
        demucs.onReady = { [weak self] in
            guard let self else { return }
            self.status = "KI-Modell bereit – Stems jetzt in Demucs-Qualität."
            if self.stem != .full && !self.stemsAreAI { self.stems = nil; self.stemChanged() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        // Nur veröffentlichen, was sich sichtbar ändert
        let m = meters
        if isCapturing {
            let buf = retro.filledSeconds
            if abs(buf - m.bufferSeconds) >= 0.1 { m.bufferSeconds = buf }
            let rec = Double(retro.totalFrames - recordMark) / retro.sampleRate
            if abs(rec - m.recordedSeconds) >= 0.1 { m.recordedSeconds = max(0, rec) }
            let lv = max(retro.takePeak(), m.level * 0.85)
            if abs(lv - m.level) > 0.004 { m.level = lv }
        } else if m.level > 0.001 {
            m.level *= 0.8
        } else if m.level != 0 {
            m.level = 0
        }
        if isPlaying {
            let p = player.position
            if abs(p - playheadState.position) > 0.0005 { playheadState.position = p }
        } else if playheadState.position != 0 {
            playheadState.position = 0
        }
        let sl = player.currentSlice, st = player.currentStep
        if sl != steps.slice { steps.slice = sl }
        if st != steps.step { steps.step = st }
        if linkOn {
            let peers = link.peers
            if peers != linkPeers { linkPeers = peers }
            let t = link.tempo
            if abs(t - targetBPM) > 0.01 { targetBPM = t; if !warpOn { warpOn = true } }
        }
        player.housekeeping()
    }

    // MARK: - Quelle & Capture

    func refreshApps() async {
        do {
            apps = try await engine.availableApps()
            needsPermission = false
        } catch {
            needsPermission = true
            status = "Aufnahme-Erlaubnis fehlt: Systemeinstellungen › Datenschutz & Sicherheit › Bildschirm- & Systemaudioaufnahme › L00PTH13F aktivieren, dann App neu starten."
        }
    }

    func setActive(_ on: Bool) {
        Task {
            if on {
                do {
                    engine.onStop = { [weak self] err in
                        Task { @MainActor in
                            self?.isCapturing = false
                            if let err { self?.status = "Aufnahme gestoppt: \(err.localizedDescription)" }
                        }
                    }
                    let wasCapturing = isCapturing
                    try await engine.start(bundleID: selectedApp)
                    if !wasCapturing { recordMark = retro.totalFrames; meters.recordedSeconds = 0 }
                    isCapturing = true
                    needsPermission = false
                    status = "Hört mit: \(currentSourceName). Der Retro-Buffer hält die letzten 5 Minuten."
                } catch {
                    isCapturing = false
                    needsPermission = true
                    status = "Start fehlgeschlagen: \(error.localizedDescription)"
                }
            } else {
                await engine.stop()
                isCapturing = false
                status = "Pausiert. Der Puffer bleibt erhalten."
            }
        }
    }

    func selectApp(_ id: String?) {
        selectedApp = id
        if isCapturing { setActive(true) }
    }

    var currentSourceName: String {
        guard let id = selectedApp else { return "Alle Apps" }
        return apps.first { $0.id == id }?.name ?? id
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Grab / Import / Clear

    func grab(seconds: Double? = nil) {
        let s = seconds ?? grabSeconds
        let c = retro.snapshot(seconds: s)
        guard c.duration >= 4 else {
            status = "Noch zu wenig im Puffer (mind. 4 s). Erst etwas abspielen."
            return
        }
        load(c, source: currentSourceName)
    }

    func importFile(_ url: URL) {
        status = "Lade \(url.lastPathComponent) …"
        Task.detached(priority: .userInitiated) {
            do {
                let c = try AudioClip.load(url: url)
                await MainActor.run { self.load(c, source: url.deletingPathExtension().lastPathComponent) }
            } catch {
                await MainActor.run { self.status = "Import fehlgeschlagen: \(error.localizedDescription)" }
            }
        }
    }

    /// Loop und Clip verwerfen (rückgängig machbar).
    func clearLoop() {
        if let c = clip { undo = (c, sourceName, analysis, stems); canUndoClear = true }
        player.clear()
        isPlaying = false
        clip = nil; loop = nil; peaks = []; analysis = nil; stems = nil; stemsAreAI = false
        stemTask?.cancel(); stemProgress = nil
        if stem != .full { stem = .full }
        loopLength = 0; keyName = "–"
        status = "Geleert. ⌘Z holt den letzten Clip zurück."
    }

    /// Retro-Buffer leeren: "ab jetzt neu mithören".
    func clearBuffer() {
        retro.reset()
        recordMark = 0
        meters.bufferSeconds = 0
        meters.recordedSeconds = 0
        status = "Retro-Buffer geleert – hört ab jetzt neu mit."
    }

    /// Alles auf Anfang: Wiedergabe, Clip, Loop, Puffer, Slicer, Sampler, FX, Warp.
    /// Die Aufnahme (ACTIVE) und die Bibliothek bleiben.
    func resetSession() {
        stutter(nil)
        player.clear()
        isPlaying = false
        analysisTask?.cancel(); stemTask?.cancel()
        isAnalyzing = false; stemProgress = nil
        undo = nil; canUndoClear = false
        clip = nil; loop = nil; peaks = []; analysis = nil; stems = nil; stemsAreAI = false
        loopLength = 0; loopStart = 0
        keyName = "–"; keyConfidence = 0; tempoConfidence = 0; bpm = 120
        if stem != .full { stem = .full }
        bars = 2
        slicerOn = false; sliceCount = 8; sliceSteps = Self.identitySteps()
        fx = Self.defaultFX()
        sampler = SamplerModel(); selectedPad = 0
        warpOn = false; keyLockOn = false; targetBPM = 120
        player.withEngine { tl_engine_reset($0) }
        retro.reset()
        recordMark = 0
        meters.bufferSeconds = 0; meters.recordedSeconds = 0
        playheadState.position = 0; steps.slice = -1; steps.step = -1
        tab = .loop
        status = isCapturing ? "Neue Session – alles zurückgesetzt, die Aufnahme läuft ab 0:00 weiter."
                             : "Neue Session – alles zurückgesetzt."
    }

    func undoClear() {
        guard let u = undo else { return }
        undo = nil; canUndoClear = false
        clip = u.clip; sourceName = u.source; stems = u.stems
        peaks = u.clip.peaks(buckets: 1600)
        if let a = u.analysis { finishAnalysis(a) } else { load(u.clip, source: u.source) }
    }

    private func load(_ c: AudioClip, source: String) {
        if let old = clip { undo = (old, sourceName, analysis, stems); canUndoClear = true }
        clip = c
        sourceName = source
        stems = nil; stemsAreAI = false
        stemTask?.cancel(); stemProgress = nil
        peaks = c.peaks(buckets: 1600)
        analysis = nil
        loop = nil
        isAnalyzing = true
        status = String(format: "%.1f s geholt – analysiere Tempo, Raster und Tonart …", c.duration)
        analysisTask?.cancel()
        analysisTask = Task.detached(priority: .userInitiated) { [c] in
            let mono = c.mono()
            let (rc, a): (Int32, TLAnalysis) = mono.withUnsafeBufferPointer { p in
                var r = TLAnalysis()
                let code = tl_analyze(p.baseAddress, Int32(p.count), Int32(c.sampleRate), 0, 0, &r)
                return (code, r)
            }
            if Task.isCancelled { return }
            await MainActor.run {
                self.isAnalyzing = false
                if rc == 0 { self.finishAnalysis(a) } else { self.status = "Analyse fehlgeschlagen – Clip zu kurz?" }
            }
        }
        if stem != .full { stemChanged() }
    }

    private func finishAnalysis(_ a: TLAnalysis) {
        guard let c = clip else { return }
        isAnalyzing = false
        analysis = a
        bpm = a.bpm
        if !warpOn && !linkOn { targetBPM = (a.bpm).rounded() }
        tempoConfidence = a.tempo_confidence
        keyConfidence = a.key_confidence
        keyRoot = Int(a.key_root); keyMinor = a.key_minor != 0
        keyName = KeyMath.name(root: keyRoot, minor: keyMinor)
        fitBars()
        let start = latestFittingDownbeat(near: Double(c.count) * 0.25)
        setLoopStart(start)
        pushWarp()
        status = String(format: "%.1f BPM · %@ · Loop %d Takte. Ziehen, würfeln, slicen oder exportieren.", bpm, keyName, bars)
    }

    // MARK: - Stems

    private func stemChanged() {
        guard let c = clip else { return }
        if stem == .full || stems != nil { recut(); return }
        stemTask?.cancel()
        stemProgress = 0
        let useAI = aiStems && demucs.isReady
        let modelURL = demucs.modelURL
        if aiStems && !demucs.isReady {
            status = "KI-Modell fehlt – trenne erst mit Stems light. Für Demucs-Qualität: KI-MODELL LADEN."
        } else {
            status = useAI ? "KI-Trennung (HTDemucs v4) läuft – Drums, Bass, Vocals, Other …"
                           : "Trenne Stems light (DSP) …"
        }
        let t0 = Date()
        stemTask = Task.detached(priority: .userInitiated) { [c] in
            let report: (Double) -> Void = { f in
                Task { @MainActor in if self.stemProgress != nil { self.stemProgress = f } }
            }
            var res: [AudioClip]?
            var ai = false
            if useAI {
                res = DemucsEngine.shared.split(c, modelURL: modelURL, progress: report)
                ai = res != nil
            }
            if res == nil { res = StemSplitter.split(c, progress: report) }
            if Task.isCancelled { return }
            let secs = Date().timeIntervalSince(t0)
            await MainActor.run {
                self.stemProgress = nil
                guard let res else { self.status = "Stem-Trennung fehlgeschlagen."; return }
                self.stems = res
                self.stemsAreAI = ai
                self.status = String(format: "%@ in %.1f s – %@ läuft.", ai ? "KI-Stems (Demucs)" : "Stems light", secs, self.stem.title)
                if useAI && !ai { self.status += " (KI-Modell ließ sich nicht laden – light verwendet)" }
                self.recut()
            }
        }
    }

    /// Aktive Quelle für den Loop: ganzer Clip oder gewählter Stem.
    private var sourceClip: AudioClip? {
        if stem == .full { return clip }
        return stems?[stem.rawValue - 1] ?? clip
    }

    // MARK: - Tempo-Korrektur

    func setBPM(_ v: Double) {
        guard var a = analysis, v >= 40, v <= 300 else { return }
        bpm = (v * 100).rounded() / 100
        a.bpm = bpm
        a.beat_period = 60.0 * AudioClip.workingRate / bpm
        analysis = a
        fitBars()
        recut()
        pushWarp()
    }

    func nudgeBPM(_ d: Double) { setBPM(bpm + d) }
    func halveBPM() { setBPM(bpm / 2) }
    func doubleBPM() { setBPM(bpm * 2) }

    // MARK: - Loop

    private var barLength: Double { 60.0 * AudioClip.workingRate / bpm * 4 }

    private func fitBars() {
        guard let c = clip else { return }
        while bars > 1 && Double(bars) * barLength + 0.01 * AudioClip.workingRate > Double(c.count) {
            bars = Self.barChoices.last { $0 < bars } ?? 1
        }
    }

    private func latestFittingDownbeat(near pos: Double) -> Double {
        guard let a = analysis, let c = clip else { return 0 }
        var a2 = a
        let len = Double(bars) * barLength + 0.008 * AudioClip.workingRate
        var p = tl_snap_to_grid(&a2, pos, 4, 1)
        while p + len > Double(c.count) && p - barLength >= 0 { p -= barLength }
        return max(0, p)
    }

    func setLoopStart(_ pos: Double, beatsOnly: Bool = false, commit: Bool = true) {
        guard var a = analysis, let c = clip else { return }
        var p = tl_snap_to_grid(&a, pos, 4, beatsOnly ? 0 : 1)
        let len = Double(bars) * barLength
        let maxStart = Double(c.count) - len
        if p > maxStart {
            let step = beatsOnly ? a.beat_period : barLength
            p -= ceil((p - maxStart) / step) * step
        }
        loopStart = max(0, p)
        if commit { recut() }
    }

    func moveLoop(byBars n: Int) { setLoopStart(loopStart + Double(n) * barLength) }

    func randomizeLoop() {
        guard let a = analysis, let c = sourceClip else { return }
        let len = Int(Double(bars) * barLength)
        var candidates: [(Double, Float)] = []
        var p = a.first_downbeat
        while p + Double(len) + 0.008 * AudioClip.workingRate <= Double(c.count) {
            candidates.append((p, c.rms(from: Int(p), length: len)))
            p += barLength
        }
        guard !candidates.isEmpty else { return }
        let sorted = candidates.map { $0.1 }.sorted()
        let median = sorted[sorted.count / 2]
        var pool = candidates.filter { $0.1 >= median * 0.5 && abs($0.0 - loopStart) > 1 }
        if pool.isEmpty { pool = candidates }
        if let pick = pool.randomElement() { setLoopStart(pick.0) }
    }

    private func recut() {
        guard let c = sourceClip, analysis != nil, bpm > 0 else { return }
        fitBars()
        let len = Int(tl_loop_length(bpm, Int32(c.sampleRate), Int32(bars), 4).rounded())
        guard len > 0, len <= c.count else { return }
        var oL = [Float](repeating: 0, count: len)
        var oR = [Float](repeating: 0, count: len)
        let s = c.l.withUnsafeBufferPointer { lp in
            c.r.withUnsafeBufferPointer { rp in
                oL.withUnsafeMutableBufferPointer { ol in
                    oR.withUnsafeMutableBufferPointer { orr in
                        tl_cut_loop(lp.baseAddress, rp.baseAddress, c.count, Int32(c.sampleRate),
                                    loopStart, len, 1.5, 6.0, ol.baseAddress, orr.baseAddress)
                    }
                }
            }
        }
        guard s >= 0 else { return }
        loopLength = len
        let l = AudioClip(l: oL, r: oR, sampleRate: c.sampleRate)
        loop = l
        player.setLoop(l)            // läuft es, wird an der Loopgrenze getauscht
        let b = bpm
        player.withEngine { tl_engine_set_tempo($0, b) }
        updateLinkLoopBeats()
    }

    // MARK: - Wiedergabe

    func togglePlay() {
        if isPlaying {
            player.stop()
            isPlaying = false
        } else if loop != nil {
            do { try player.play(); isPlaying = true }
            catch { status = "Audio-Ausgabe fehlgeschlagen: \(error.localizedDescription)" }
        }
    }

    // MARK: - Stutter

    func stutter(_ div: Int?) {
        stutterDiv = div
        let ramp: Int32 = stutterRamp ? 1 : 0
        let drop: Float = stutterDrop ? 1 : 0
        player.withEngine { e in
            if let d = div { tl_engine_stutter(e, 1, Int32(d), ramp, drop) } else { tl_engine_stutter(e, 0, 16, 0, 0) }
        }
    }

    // MARK: - Slicer

    static func identitySteps() -> [TLSliceStep] {
        var s = [TLSliceStep](repeating: TLSliceStep(), count: Int(TL_MAX_SLICES))
        tl_slicer_identity(&s, Int32(TL_MAX_SLICES))
        return s
    }

    private func pushSlicer() {
        let steps = sliceSteps, on = slicerOn, n = sliceCount
        player.withEngine { e in
            steps.withUnsafeBufferPointer { tl_engine_set_slicer(e, on ? 1 : 0, Int32(n), $0.baseAddress) }
        }
    }

    func randomizeSlicer() {
        var s = Self.identitySteps()
        tl_slicer_randomize(&s, Int32(sliceCount), Float(slicerAmount), UInt32.random(in: 1...UInt32.max))
        sliceSteps = s
        if !slicerOn { slicerOn = true }
    }

    func resetSlicer() { sliceSteps = Self.identitySteps() }

    func cycleSliceSource(_ i: Int) { sliceSteps[i].src = (sliceSteps[i].src + 1) % Int32(sliceCount); if !slicerOn { slicerOn = true } }
    func toggleSliceReverse(_ i: Int) { sliceSteps[i].reverse = sliceSteps[i].reverse == 0 ? 1 : 0; if !slicerOn { slicerOn = true } }
    func cycleSliceRepeat(_ i: Int) {
        let r = sliceSteps[i].repeats
        sliceSteps[i].repeats = r == 1 ? 2 : r == 2 ? 4 : 1
        if !slicerOn { slicerOn = true }
    }
    func cycleSliceGate(_ i: Int) {
        let g = sliceSteps[i].gate
        sliceSteps[i].gate = g > 0.9 ? 0.5 : g > 0.4 ? 0.25 : 1
        if !slicerOn { slicerOn = true }
    }
    func toggleSliceMute(_ i: Int) { sliceSteps[i].gain = sliceSteps[i].gain > 0.5 ? 0 : 1; if !slicerOn { slicerOn = true } }

    // MARK: - FX

    static func defaultFX() -> TLFXParams {
        var p = TLFXParams()
        tl_fx_default(&p)
        return p
    }

    private func pushFX() {
        var p = fx
        player.withEngine { tl_engine_set_fx($0, &p) }
    }

    func randomizeFX(_ slot: FXSlot?) {
        var p = fx
        tl_fx_randomize(&p, Int32(slot?.rawValue ?? -1), Float(fxAmount), UInt32.random(in: 1...UInt32.max))
        fx = p
    }

    func resetFX(_ slot: FXSlot?) {
        let d = Self.defaultFX()
        guard let slot else { fx = d; return }
        var p = fx
        switch slot {
        case .filter: p.filter_mix = 0
        case .drive: p.drive = 0
        case .chorus: p.chorus_mix = 0
        case .phaser: p.phaser_mix = 0
        case .delay: p.delay_mix = 0
        case .reverb: p.reverb_mix = 0
        }
        fx = p
    }

    func isFXOn(_ slot: FXSlot) -> Bool {
        switch slot {
        case .filter: return fx.filter_mix > 0.001
        case .drive: return fx.drive > 0.001
        case .chorus: return fx.chorus_mix > 0.001
        case .phaser: return fx.phaser_mix > 0.001
        case .delay: return fx.delay_mix > 0.001
        case .reverb: return fx.reverb_mix > 0.001
        }
    }

    // MARK: - Sampler

    private func pushSampler() {
        var p = sampler.cParams()
        player.withEngine { e in
            tl_engine_set_slice_count(e, 16)
            tl_engine_set_sampler(e, &p)
        }
    }

    func triggerPad(_ pad: Int) {
        selectedPad = pad
        player.triggerPad(pad, semis: 0, velocity: 0.9)
    }

    func toggleStep(_ i: Int) {
        sampler.pads[i] = sampler.pads[i] == selectedPad ? -1 : selectedPad
        if sampler.mode == .chords && sampler.pads[i] >= 0 {
            sampler.chords[i] = SamplerModel.triad(degree: 0, scale: scale)
        }
    }

    func nudgeStepPitch(_ i: Int, _ d: Float) {
        sampler.pitch[i] = max(-24, min(24, sampler.pitch[i] + d))
    }

    private var scale: [Int] { keyMinor ? SamplerModel.minorScale : SamplerModel.majorScale }

    func randomizeSampler() {
        var m = sampler
        m.randomize(amount: samplerAmount, scale: scale, minor: keyMinor)
        m.enabled = true
        sampler = m
    }

    func clearSampler() {
        var m = sampler
        m.pads = [Int](repeating: -1, count: 16)
        m.pitch = [Float](repeating: 0, count: 16)
        sampler = m
    }

    /// MIDI-Datei des Patterns (für Drag & Drop / Speichern)
    func prepareMIDI() -> URL? {
        var p = sampler.cParams()
        let need = tl_midi_write(&p, effectiveBPM, Int32(bars), nil, 0)
        guard need > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(need))
        let got = bytes.withUnsafeMutableBufferPointer { tl_midi_write(&p, effectiveBPM, Int32(bars), $0.baseAddress, need) }
        guard got == need else { return nil }
        let name = "L00PTH13F_\(sampler.mode.title.lowercased())_\(Int(effectiveBPM.rounded()))bpm.mid"
        let url = Exporter.dragFolder.appendingPathComponent(name)
        do { try Data(bytes).write(to: url); return url } catch { status = "MIDI-Export fehlgeschlagen."; return nil }
    }

    func saveMIDI() {
        guard let src = prepareMIDI() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = src.lastPathComponent
        panel.allowedContentTypes = [UTType(filenameExtension: "mid") ?? .data]
        if panel.runModal() == .OK, let dst = panel.url {
            try? FileManager.default.removeItem(at: dst)
            try? FileManager.default.copyItem(at: src, to: dst)
            status = "MIDI gespeichert: \(dst.lastPathComponent)"
        }
    }

    // MARK: - Warp / Key-Lock / Link

    var keyShift: Int {
        KeyMath.shift(fromRoot: keyRoot, fromMinor: keyMinor, toRoot: targetKeyRoot, toMinor: targetKeyMinor)
    }

    var effectiveBPM: Double { warpOn ? targetBPM : bpm }
    var effectiveKeyName: String {
        keyLockOn && analysis != nil ? KeyMath.name(root: keyRoot + keyShift, minor: keyMinor) : keyName
    }

    private func pushWarp() {
        let rate = warpOn && bpm > 0 ? targetBPM / bpm : 1
        let cents = keyLockOn && analysis != nil ? Double(keyShift * 100) : 0
        player.setWarp(rate: rate, cents: cents)
    }

    private func setLink(_ on: Bool) {
        link.setEnabled(on)
        if on {
            link.setTempo(targetBPM)
            let st = player.state
            let linkRef = link
            st.syncPosition = { [weak st] host, len in
                guard st != nil else { return -1 }
                return linkRef.loopPosition(hostTime: host, loopLength: len, loopBeats: 0)
            }
            updateLinkLoopBeats()
            status = "Ableton Link an – Tempo und Takt folgen der Session."
        } else {
            player.state.syncPosition = nil
            linkPeers = 0
        }
    }

    private func updateLinkLoopBeats() {
        link.loopBeats = Double(bars * 4)
        link.sourceBPM = bpm
    }

    func pushTempoToLink() { if linkOn { link.setTempo(targetBPM) } }

    // MARK: - Export & Bibliothek

    var exportFileName: String {
        Exporter.fileName(bpm: effectiveBPM, key: effectiveKeyName, bars: bars,
                          source: sourceName + (stem == .full ? "" : "_" + stem.title.capitalized))
    }

    /// Endgültiger Loop: Slicer + Sampler + FX + Warp/Key-Lock.
    func renderFinal() throws -> AudioClip {
        guard let l = loop else { throw Exporter.ExportError.empty }
        var out = OfflineRenderer.process(loop: l, player: player)
        let rate = warpOn && bpm > 0 ? targetBPM / bpm : 1
        let cents = keyLockOn ? Double(keyShift * 100) : 0
        if abs(rate - 1) > 1e-6 || cents != 0 {
            let target = Int((Double(l.count) / rate).rounded())
            out = try OfflineRenderer.warp(out, rate: rate, cents: cents, targetLength: target)
        }
        return out
    }

    func prepareExport() -> URL? {
        let url = Exporter.dragFolder.appendingPathComponent(exportFileName)
        do {
            try Exporter.writeWAV(try renderFinal(), to: url)
            return url
        } catch {
            status = "Export fehlgeschlagen: \(error.localizedDescription)"
            return nil
        }
    }

    func saveAs() {
        guard let src = prepareExport() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = src.lastPathComponent
        panel.allowedContentTypes = [.wav]
        if panel.runModal() == .OK, let dst = panel.url {
            do {
                try? FileManager.default.removeItem(at: dst)
                try FileManager.default.copyItem(at: src, to: dst)
                status = "Gespeichert: \(dst.lastPathComponent)"
            } catch {
                status = "Speichern fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    func saveToLibrary() {
        do {
            let c = try renderFinal()
            let name = (exportFileName as NSString).deletingPathExtension
            try library.add(c, name: name, source: sourceName, bpm: effectiveBPM, key: effectiveKeyName,
                            bars: bars, stem: stem.title)
            status = "In der Bibliothek gemerkt: \(name)"
        } catch {
            status = "Merken fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    // MARK: - MIDI

    private func handleMIDI(_ t: MIDITarget, _ v: Double) {
        let pressed = v >= 0.5
        switch t {
        case .grab: if pressed { grab() }
        case .play: if pressed { togglePlay() }
        case .randomize: if pressed { randomizeLoop() }
        case .clear: if pressed { clearLoop() }
        case .stutter4: stutter(pressed ? 4 : nil)
        case .stutter8: stutter(pressed ? 8 : nil)
        case .stutter16: stutter(pressed ? 16 : nil)
        case .stutter32: stutter(pressed ? 32 : nil)
        case .slicerDice: if pressed { randomizeSlicer() }
        case .fxDice: if pressed { randomizeFX(nil) }
        case .samplerToggle: if pressed { sampler.enabled.toggle() }
        case .loopLeft: if pressed { moveLoop(byBars: -1) }
        case .loopRight: if pressed { moveLoop(byBars: 1) }
        case .filterCutoff: fx.filter_cutoff = Float(20 * pow(1000, v)); if fx.filter_mix < 0.01 { fx.filter_mix = 1 }
        case .filterMix: fx.filter_mix = Float(v)
        case .drive: fx.drive = Float(v)
        case .chorusMix: fx.chorus_mix = Float(v)
        case .phaserMix: fx.phaser_mix = Float(v)
        case .delayMix: fx.delay_mix = Float(v)
        case .reverbMix: fx.reverb_mix = Float(v)
        case .samplerLevel: sampler.level = Float(v)
        case .loopLevel: sampler.loopLevel = Float(v)
        }
    }
}
