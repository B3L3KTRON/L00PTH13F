import AppKit
import Foundation
import TLCore
import UniformTypeIdentifiers

/// Zentrale Steuerung: Capture -> Grab -> Analyse -> Loop -> Wiedergabe/Export.
@MainActor
final class Session: ObservableObject {
    // Quelle & Capture
    @Published var apps: [SourceApp] = []
    @Published var selectedApp: String? = nil          // nil = alle Apps
    @Published private(set) var isCapturing = false
    @Published private(set) var bufferSeconds: Double = 0
    @Published private(set) var level: Float = 0
    @Published var grabSeconds: Double = 30
    @Published var needsPermission = false

    // Clip & Analyse
    @Published private(set) var clip: AudioClip?
    @Published private(set) var peaks: [(Float, Float)] = []
    @Published private(set) var isAnalyzing = false
    @Published private(set) var analysis: TLAnalysis?
    @Published private(set) var bpm: Double = 120
    @Published private(set) var keyName: String = "–"
    @Published private(set) var keyConfidence: Double = 0
    @Published private(set) var tempoConfidence: Double = 0
    @Published private(set) var sourceName: String = ""

    // Loop
    @Published var bars: Int = 2 { didSet { if bars != oldValue { recut() } } }
    @Published private(set) var loopStart: Double = 0     // Samples im Clip
    @Published private(set) var loopLength: Int = 0
    @Published private(set) var loop: AudioClip?
    @Published private(set) var isPlaying = false
    @Published private(set) var playhead: Double = 0      // 0..1 im Loop
    @Published private(set) var exportURL: URL?

    @Published var status: String = "Quelle wählen, aktivieren, abspielen – dann GRAB."

    static let barChoices = [1, 2, 4, 8, 16]
    let retro = RetroBuffer(seconds: 300, sampleRate: AudioClip.workingRate)
    private lazy var engine = CaptureEngine(buffer: retro)
    private let player = LoopPlayer()
    private var timer: Timer?
    private var analysisTask: Task<Void, Never>?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        if isCapturing {
            bufferSeconds = retro.filledSeconds
            let p = retro.takePeak()
            level = max(p, level * 0.85)
        } else if level > 0 {
            level *= 0.8
        }
        playhead = isPlaying ? player.position : 0
        player.housekeeping()
    }

    // MARK: Quelle & Capture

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
                    try await engine.start(bundleID: selectedApp)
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
        if isCapturing { setActive(true) }   // neu starten mit neuer Quelle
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

    // MARK: Grab / Import

    /// Holt die letzten `seconds` Sekunden aus dem Retro-Buffer.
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

    private func load(_ c: AudioClip, source: String) {
        clip = c
        sourceName = source
        peaks = c.peaks(buckets: 1600)
        analysis = nil
        loop = nil
        exportURL = nil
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
            await MainActor.run { self.finishAnalysis(rc == 0 ? a : nil) }
        }
    }

    private func finishAnalysis(_ a: TLAnalysis?) {
        isAnalyzing = false
        guard let a, let c = clip else {
            status = "Analyse fehlgeschlagen – Clip zu kurz?"
            return
        }
        analysis = a
        bpm = a.bpm
        tempoConfidence = a.tempo_confidence
        keyConfidence = a.key_confidence
        var buf = [CChar](repeating: 0, count: 16)
        tl_key_name(a.key_root, a.key_minor, &buf, 16)
        keyName = String(cString: buf)
        // Start: erster Downbeat, der noch einen ganzen Loop + Überblendung zulässt
        fitBars()
        let start = latestFittingDownbeat(near: Double(c.count) * 0.25)
        setLoopStart(start)
        status = String(format: "%.1f BPM · %@ · Loop %d Takte. Ziehen, würfeln oder exportieren.", bpm, keyName, bars)
    }

    // MARK: Tempo-Korrektur

    func setBPM(_ v: Double) {
        guard var a = analysis, v >= 40, v <= 300 else { return }
        bpm = (v * 100).rounded() / 100
        a.bpm = bpm
        a.beat_period = 60.0 * AudioClip.workingRate / bpm
        analysis = a
        fitBars()
        recut()
    }

    func nudgeBPM(_ d: Double) { setBPM(bpm + d) }
    func halveBPM() { setBPM(bpm / 2) }
    func doubleBPM() { setBPM(bpm * 2) }

    // MARK: Loop

    private var barLength: Double { 60.0 * AudioClip.workingRate / bpm * 4 }

    /// Reduziert die Taktzahl, falls der Clip für den Loop zu kurz ist.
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

    /// Setzt den Loopstart (wird aufs Raster gezogen) und schneidet neu.
    /// commit = false: nur Anzeige (während des Ziehens), geschnitten wird beim Loslassen.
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

    /// Springt auf eine zufällige, nicht zu leise Stelle.
    func randomizeLoop() {
        guard let a = analysis, let c = clip else { return }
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
        guard let c = clip, analysis != nil, bpm > 0 else { return }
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
        loop = AudioClip(l: oL, r: oR, sampleRate: c.sampleRate)
        exportURL = nil
        if isPlaying, let l = loop { try? player.play(l) }   // Tausch an der Loopgrenze
    }

    // MARK: Wiedergabe

    func togglePlay() {
        if isPlaying {
            player.stop()
            isPlaying = false
        } else if let l = loop {
            do { try player.play(l); isPlaying = true }
            catch { status = "Audio-Ausgabe fehlgeschlagen: \(error.localizedDescription)" }
        }
    }

    // MARK: Export

    var exportFileName: String {
        Exporter.fileName(bpm: bpm, key: keyName, bars: bars, source: sourceName)
    }

    /// Schreibt den Loop in den Drag-Ordner und liefert die Datei (für Drag & Drop).
    func prepareExport() -> URL? {
        if let u = exportURL, FileManager.default.fileExists(atPath: u.path) { return u }
        guard let l = loop else { return nil }
        let url = Exporter.dragFolder.appendingPathComponent(exportFileName)
        do {
            try Exporter.writeWAV(l, to: url)
            exportURL = url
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
}
