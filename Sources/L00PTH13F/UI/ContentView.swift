import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var s = Session()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HazardStripes()
            header
                .padding(.horizontal, 24).padding(.vertical, 14)
            HLine()
            if s.needsPermission {
                permissionBanner.padding(.horizontal, 24).padding(.top, 12)
            }
            RetroPanel(s: s, meters: s.meters)
                .padding(.horizontal, 24).padding(.vertical, 16)
            HLine()
            WaveformDeck(s: s)
                .padding(.horizontal, 24).padding(.top, 18)
            TransportRow(s: s)
                .padding(.horizontal, 24).padding(.vertical, 16)
            TabBar(s: s)
            Group {
                switch s.tab {
                case .loop: LoopTab(s: s)
                case .slicer: SlicerTab(s: s)
                case .sampler: SamplerTab(s: s)
                case .fx: FXTab(s: s)
                case .library: LibraryTab(s: s, lib: s.library)
                case .midi: MIDITab(midi: s.midi)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 210, alignment: .top)
            .padding(.horizontal, 24).padding(.vertical, 16)
            Spacer(minLength: 0)
            HLine()
            footer.padding(.horizontal, 24).padding(.vertical, 10)
            HazardStripes()
        }
        .frame(minWidth: 1180, minHeight: 900)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .tint(Theme.yellow)
        .task { await s.refreshApps() }
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first else { return false }
            s.importFile(u)
            return true
        }
        .background(shortcuts)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        // Stutter: Zifferntasten 1–4 gedrückt halten
        .onKeyPress(characters: CharacterSet(charactersIn: "1234"), phases: [.down, .up]) { press in
            let divs: [Character: Int] = ["1": 4, "2": 8, "3": 16, "4": 32]
            guard let ch = press.characters.first, let d = divs[ch] else { return .ignored }
            if press.phase == .down { if s.stutterDiv != d { s.stutter(d) } } else if s.stutterDiv == d { s.stutter(nil) }
            return .handled
        }
    }

    // MARK: Kopfzeile

    private var header: some View {
        HStack(spacing: 12) {
            Logo(size: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text("CAPTURE UNIT · SN 0413-F")
                Text("SAMPLE ANYTHING YOU HEAR")
            }
            .font(Theme.mono(10)).tracking(2).foregroundStyle(Theme.dim)
            .padding(.leading, 8)
            Spacer()
            LinkBadge(s: s)
            sourceMenu
            MeterView(meters: s.meters).padding(.horizontal, 6)
            ActiveSwitch(isOn: Binding(get: { s.isCapturing }, set: { s.setActive($0) }))
            NewSessionButton(s: s)
        }
    }

    private var sourceMenu: some View {
        Menu {
            Button("Alle Apps (Systemaudio)") { s.selectApp(nil) }
            Divider()
            ForEach(s.apps) { app in
                Button(app.name) { s.selectApp(app.id) }
            }
            Divider()
            Button("Liste aktualisieren") { Task { await s.refreshApps() } }
        } label: {
            HStack(spacing: 8) {
                Text("QUELLE").font(Theme.mono(11, .bold)).tracking(1.5).foregroundStyle(Theme.dim)
                Text(s.currentSourceName.uppercased()).font(Theme.mono(11, .bold)).tracking(1).foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .padding(.horizontal, 12).frame(height: 32)
        .overlay(Rectangle().strokeBorder(Theme.line))
    }

    private var permissionBanner: some View {
        HStack {
            Rectangle().fill(Color.black).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text("L00P//TH13F braucht die Erlaubnis für Bildschirm- & Systemaudioaufnahme, um den Ton anderer Apps abzugreifen.")
                    .font(Theme.mono(11, .bold)).foregroundStyle(.black)
                Text("Schalter für L00PTH13F einschalten (alte Einträge mit „−“ entfernen) – danach muss die App neu starten.")
                    .font(Theme.mono(10)).foregroundStyle(.black.opacity(0.7))
            }
            Spacer()
            Button { s.openPrivacySettings() } label: { bannerButton("EINSTELLUNGEN") }
                .buttonStyle(.plain)
            Button { relaunch() } label: { bannerButton("NEU STARTEN") }
                .buttonStyle(.plain)
        }
        .padding(12)
        .background(Rectangle().fill(Theme.yellow))
    }

    private func bannerButton(_ t: String) -> some View {
        Text(t).font(Theme.mono(11, .heavy)).tracking(1.5).foregroundStyle(Theme.yellow)
            .padding(.horizontal, 12).frame(height: 30)
            .background(Rectangle().fill(Color.black))
    }

    /// App neu starten (macOS übernimmt die Aufnahme-Erlaubnis erst nach einem Neustart).
    private func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.7; /usr/bin/open \"\(path)\""]
        try? p.run()
        NSApp.terminate(nil)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Rectangle().fill(s.isCapturing ? Theme.red : Theme.dim).frame(width: 7, height: 7)
            Text(s.status.uppercased()).font(Theme.mono(10)).tracking(1.2).foregroundStyle(Theme.dim).lineLimit(1)
            Spacer()
            Text("SPACE PLAY · R WÜRFELN · G GRAB · 1–4 STUTTER · ←→ TAKT · ⌘S MERKEN · ⌘Z ZURÜCK · ⇧⌘N NEU")
                .font(Theme.mono(9)).tracking(1).foregroundStyle(Theme.dim.opacity(0.8)).lineLimit(1)
        }
    }

    // Unsichtbare Tasten für Tastaturkürzel
    private var shortcuts: some View {
        ZStack {
            Button("") { s.togglePlay() }.keyboardShortcut(.space, modifiers: [])
            Button("") { s.resetSession() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("") { s.randomizeLoop() }.keyboardShortcut("r", modifiers: [])
            Button("") { s.grab() }.keyboardShortcut("g", modifiers: [])
            Button("") { s.moveLoop(byBars: -1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { s.moveLoop(byBars: 1) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { s.saveToLibrary() }.keyboardShortcut("s", modifiers: [.command])
            Button("") { s.undoClear() }.keyboardShortcut("z", modifiers: [.command])
        }
        .opacity(0)
        .allowsHitTesting(false)
    }
}

/// 1-px-Trennlinie über die ganze Breite
struct HLine: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

// MARK: - Retro-Buffer

struct RetroPanel: View {
    @ObservedObject var s: Session
    @ObservedObject var meters: Meters

    var body: some View {
        HStack(alignment: .center, spacing: 22) {
            RecordCounter(meters: meters, grabSeconds: s.grabSeconds, capturing: s.isCapturing)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    FieldLabel(title: "Retro-Buffer · hört immer mit")
                    Spacer()
                    Text("\(fmt2(meters.bufferSeconds)) / \(fmt2(s.retro.capacitySeconds))")
                        .font(Theme.mono(10)).tracking(2).foregroundStyle(Theme.dim)
                }
                GeometryReader { g in
                    let cap = s.retro.capacitySeconds
                    let fillW = g.size.width * CGFloat(meters.bufferSeconds / cap)
                    let grabW = g.size.width * CGFloat(min(s.grabSeconds, meters.bufferSeconds) / cap)
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0x141414))
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Theme.yellow.opacity(s.isCapturing ? 1 : 0.4))
                            .frame(width: fillW)
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(Theme.mint, lineWidth: 2)
                            .frame(width: max(0, grabW))
                            .offset(x: max(0, fillW - grabW))
                    }
                }
                .frame(height: 16)
                Text("\(fmt(meters.bufferSeconds)) / \(fmt(s.retro.capacitySeconds)) im Puffer · grün = wird geholt")
                    .font(Theme.mono(10)).foregroundStyle(Theme.dim)
            }
            SegmentRow(items: [(15.0, "15S"), (30.0, "30S"), (60.0, "60S"), (120.0, "2M")],
                       selected: s.grabSeconds, height: 44, width: 50) { s.grabSeconds = $0 }
            Button { s.grab() } label: {
                HStack(spacing: 10) { Text("GRAB"); Image(systemName: "arrow.counterclockwise") }
            }
            .buttonStyle(SlabButtonStyle(face: Theme.yellow, height: 52))
            .frame(width: 156)
            .disabled(meters.bufferSeconds < 4)
            VStack(spacing: 6) {
                IconSquare(system: "trash", help: "Retro-Buffer leeren – Zähler und Puffer beginnen bei 0:00") { s.clearBuffer() }
                IconSquare(system: "folder", help: "Audiodatei laden (oder einfach ins Fenster ziehen)") { openFile() }
            }
        }
    }

    private func fmt2(_ sec: Double) -> String {
        let t = Int(sec.rounded())
        return String(format: "%02d:%02d", t / 60, t % 60)
    }

    private func openFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { s.importFile(u) }
    }
}

/// Kleine quadratische Rahmen-Taste mit Symbol
struct IconSquare: View {
    let system: String
    var help: String = ""
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text.opacity(0.75))
                .frame(width: 26, height: 23)
                .overlay(Rectangle().strokeBorder(Theme.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Große Sekundenanzeige: wie lange schon aufgenommen wird (seit ACTIVE bzw. seit dem
/// Leeren) – mit Restzeit bis zur gewählten Grab-Länge.
struct RecordCounter: View {
    @ObservedObject var meters: Meters
    let grabSeconds: Double
    let capturing: Bool

    var body: some View {
        let sec = meters.recordedSeconds
        let full = sec >= grabSeconds
        VStack(alignment: .leading, spacing: 4) {
            FieldLabel(index: "01", title: capturing ? "Rec seit Active" : "Aufnahme aus")
            Text(fmtTenths(sec))
                .font(Theme.mono(40, .heavy))
                .foregroundStyle(capturing ? Theme.yellow : Theme.dim)
                .monospacedDigit()
            Text(full ? "\(Int(grabSeconds)) S BEREIT ✓"
                      : String(format: "ZIEL %d S · NOCH %.1f S", Int(grabSeconds), max(0, grabSeconds - sec)))
                .font(Theme.mono(10, full ? .bold : .regular)).tracking(2)
                .foregroundStyle(full ? Theme.mint : Theme.dim)
        }
        .frame(width: 236, alignment: .leading)
    }

    private func fmtTenths(_ s: Double) -> String {
        let t = max(0, s)
        let m = Int(t) / 60, sec = Int(t) % 60, d = Int((t * 10).truncatingRemainder(dividingBy: 10))
        return String(format: "%02d:%02d.%d", m, sec, d)
    }
}

struct MeterView: View {
    @ObservedObject var meters: Meters
    var body: some View { LevelMeter(level: meters.level) }
}

/// Kompletter Neustart der Session (mit Sicherheitsabfrage)
struct NewSessionButton: View {
    @ObservedObject var s: Session
    @State private var ask = false
    var body: some View {
        Button { ask = true } label: {
            Text("NEU")
                .font(Theme.mono(12, .heavy)).tracking(2)
                .foregroundStyle(Theme.yellow)
                .padding(.horizontal, 14).frame(height: 32)
                .overlay(Rectangle().strokeBorder(Theme.yellow, lineWidth: 1.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Session komplett neu starten (⇧⌘N)")
        .confirmationDialog("Session komplett neu starten?", isPresented: $ask) {
            Button("Neu starten", role: .destructive) { s.resetSession() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Clip, Loop, Retro-Buffer, Slicer, Sampler, FX und Warp werden zurückgesetzt. Aufnahme und Bibliothek bleiben.")
        }
    }
}

func fmt(_ sec: Double) -> String {
    let t = Int(sec.rounded())
    return String(format: "%d:%02d", t / 60, t % 60)
}

// MARK: - Wellenform-Feld mit Schnittmarken

struct WaveformDeck: View {
    @ObservedObject var s: Session

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(Theme.bg)
            Rectangle().strokeBorder(Theme.line, lineWidth: 1)
            CropMarks().padding(-4)
            WaveformView(s: s)
                .padding(.horizontal, 16).padding(.top, 40).padding(.bottom, 8)
            HStack {
                FieldLabel(index: "02", title: signalLabel)
                Spacer()
                StemPicker(s: s)
            }
            .padding(.horizontal, 16).padding(.top, 12)
            if s.isAnalyzing {
                ProgressView().controlSize(.small).tint(Theme.yellow).frame(maxHeight: .infinity)
            }
        }
        .frame(height: 250)
    }

    private var signalLabel: String {
        guard let c = s.clip else { return "Signal · leer" }
        return String(format: "Signal · %.1f S · %d kHz", Double(c.count) / c.sampleRate, Int(c.sampleRate / 1000))
    }
}

struct StemPicker: View {
    @ObservedObject var s: Session
    var body: some View {
        HStack(spacing: 8) {
            if let p = s.stemProgress {
                ProgressView(value: p).frame(width: 60).tint(Theme.yellow)
            }
            HStack(spacing: 0) {
                ForEach(Session.Stem.allCases) { st in
                    Button { s.stem = st } label: {
                        Text(st.title)
                            .font(Theme.mono(9, .heavy)).tracking(0.5)
                            .foregroundStyle(s.stem == st ? Color.black : Theme.text.opacity(0.75))
                            .padding(.horizontal, 9).frame(height: 22)
                            .background(Rectangle().fill(s.stem == st ? Theme.yellow : Theme.bg))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(s.clip == nil)
                }
            }
            .overlay(Rectangle().strokeBorder(Theme.line))
            AIStemBadge(s: s, model: s.demucs)
        }
        .help("Drums, Bass, Vocals, Other – der Loop wird aus dem gewählten Stem geschnitten")
    }
}

/// KI-Stems: an/aus, Modell laden, Status
struct AIStemBadge: View {
    @ObservedObject var s: Session
    @ObservedObject var model: DemucsModel

    var body: some View {
        HStack(spacing: 4) {
            Button { s.aiStems.toggle() } label: {
                Text(s.aiStems ? "KI" : "LIGHT")
                    .font(Theme.mono(9, .heavy))
                    .foregroundStyle(s.aiStems && model.isReady ? Color.black : Theme.text)
                    .padding(.horizontal, 6).frame(height: 22)
                    .background(Rectangle().fill(s.aiStems && model.isReady ? Theme.neon : Theme.panelHi.opacity(0.9)))
                    .overlay(Rectangle().strokeBorder(s.aiStems ? Theme.neon : Theme.line))
            }
            .buttonStyle(.plain)
            .help(s.aiStems ? "KI-Stems (HTDemucs v4, lokal) – klicken für Stems light (DSP, sofort)" : "Stems light (DSP) – klicken für KI-Stems")
            if s.aiStems {
                switch model.state {
                case .missing:
                    Button { model.download() } label: {
                        Label("KI-MODELL LADEN · \(DemucsModel.approxMB) MB", systemImage: "arrow.down.circle.fill")
                            .font(Theme.mono(9, .heavy)).foregroundStyle(Color.black)
                            .padding(.horizontal, 6).frame(height: 22)
                            .background(Rectangle().fill(Theme.yellow))
                    }
                    .buttonStyle(.plain)
                case .downloading(let p):
                    ProgressView(value: p).frame(width: 70).tint(Theme.neon)
                    Text("\(Int(p * 100)) %").font(Theme.mono(9, .bold)).foregroundStyle(Theme.text)
                case .verifying:
                    Text("PRÜFE …").font(Theme.mono(9, .bold)).foregroundStyle(Theme.text)
                case .failed(let msg):
                    Button { model.download() } label: {
                        Label("NOCHMAL", systemImage: "exclamationmark.triangle.fill")
                            .font(Theme.mono(9, .heavy)).foregroundStyle(.white)
                            .padding(.horizontal, 6).frame(height: 22)
                            .background(Rectangle().fill(Theme.red))
                    }
                    .buttonStyle(.plain)
                    .help(msg)
                case .ready:
                    EmptyView()
                }
            }
        }
    }
}

// MARK: - Transport: Play, Würfeln, Stutter, Clear

struct TransportRow: View {
    @ObservedObject var s: Session

    var body: some View {
        HStack(spacing: 12) {
            Button { s.togglePlay() } label: {
                HStack(spacing: 10) {
                    Image(systemName: s.isPlaying ? "stop.fill" : "play.fill")
                    Text(s.isPlaying ? "STOP" : "PLAY")
                }
            }
            .buttonStyle(SlabButtonStyle(face: s.isPlaying ? Theme.yellow : Theme.text, height: 48))
            .frame(width: 140)
            .disabled(s.loop == nil)
            Button { s.randomizeLoop() } label: {
                HStack(spacing: 10) { Image(systemName: "dice"); Text("RANDOMIZE") }
            }
            .buttonStyle(SlabButtonStyle(face: Theme.yellow, height: 48, outline: true))
            .frame(width: 178)
            .disabled(s.analysis == nil)
            Spacer(minLength: 8)
            Text("STUTTER").font(Theme.mono(10, .medium)).tracking(3).foregroundStyle(Theme.dim)
            HStack(spacing: -1) {
                ForEach([(4, "1/4"), (8, "1/8"), (16, "1/16"), (32, "1/32")], id: \.0) { d, t in
                    HoldButton(label: t, active: s.stutterDiv == d, onPress: { s.stutter(d) }, onRelease: { s.stutter(nil) })
                }
            }
            ToggleChip(label: "RAMP", isOn: $s.stutterRamp)
            ToggleChip(label: "DROP", isOn: $s.stutterDrop)
            Spacer(minLength: 8)
            if s.canUndoClear {
                IconSquare(system: "arrow.uturn.backward", help: "Letzten Clip zurückholen (⌘Z)") { s.undoClear() }
            }
            Button { s.clearLoop() } label: {
                HStack(spacing: 8) { Text("CLEAR"); Image(systemName: "xmark") }
            }
            .buttonStyle(SlabButtonStyle(face: Theme.red, height: 48, outline: true))
            .frame(width: 130)
            .disabled(s.clip == nil)
            .help("Loop und Clip verwerfen (⌘Z holt ihn zurück)")
        }
    }
}

// MARK: - Tabs

struct TabBar: View {
    @ObservedObject var s: Session
    var body: some View {
        VStack(spacing: 0) {
            HLine()
            HStack(spacing: 0) {
                ForEach(Session.Tab.allCases) { t in
                    Button { s.tab = t } label: {
                        Text(t.rawValue)
                            .font(Theme.mono(12, .bold)).tracking(3)
                            .foregroundStyle(s.tab == t ? Color.black : Theme.dim)
                            .padding(.horizontal, 22).frame(height: 44)
                            .background(Rectangle().fill(s.tab == t ? Theme.yellow : Color.clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                ExportButtons(s: s)
            }
            .padding(.horizontal, 24)
            HLine()
        }
    }
}

struct ExportButtons: View {
    @ObservedObject var s: Session
    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Theme.line).frame(width: 1, height: 44)
            Button { s.saveToLibrary() } label: {
                HStack(spacing: 8) { Image(systemName: "star.fill"); Text("MERKEN") }
                    .font(Theme.mono(11, .bold)).tracking(2)
                    .foregroundStyle(Theme.yellow)
                    .padding(.horizontal, 18).frame(height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(s.loop == nil)
            .help("Loop mit allen Effekten in der Bibliothek speichern (⌘S)")
            Button { s.saveAs() } label: {
                HStack(spacing: 8) { Image(systemName: "arrow.down"); Text("WAV ZIEHEN") }
                    .font(Theme.mono(11, .bold)).tracking(2)
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 18).frame(height: 44)
                    .background(Rectangle().fill(Theme.text))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(s.loop == nil)
            .onDrag {
                if let u = s.prepareExport() { return NSItemProvider(object: u as NSURL) }
                return NSItemProvider()
            }
            .help("Klicken = speichern · ziehen = direkt in Ableton, Logic oder den Finder – mit Slicer, Sampler, FX, Warp und Key-Lock")
        }
    }
}

struct LinkBadge: View {
    @ObservedObject var s: Session
    var body: some View {
        Button { s.linkOn.toggle() } label: {
            HStack(spacing: 8) {
                Text("LINK").font(Theme.mono(11, .bold)).tracking(2)
                    .foregroundStyle(s.linkOn ? Theme.text : Theme.dim)
                Rectangle().fill(s.linkOn ? (s.linkPeers > 0 ? Theme.mint : Theme.yellow) : Theme.line)
                    .frame(width: 7, height: 7)
                Text("\(s.linkOn ? s.linkPeers : 0)").font(Theme.mono(11, .bold))
                    .foregroundStyle(s.linkOn ? Theme.text : Theme.dim)
            }
            .padding(.horizontal, 12).frame(height: 32)
            .overlay(Rectangle().strokeBorder(s.linkOn ? Theme.yellow : Theme.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Ableton Link: Tempo und Takt mit Live & Co. teilen (Zahl = verbundene Apps)")
    }
}
