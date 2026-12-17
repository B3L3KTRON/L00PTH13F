import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var s = Session()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 12) {
            header
            if s.needsPermission { permissionBanner }
            RetroPanel(s: s, meters: s.meters)
            WaveformDeck(s: s)
            TransportRow(s: s)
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
            footer
        }
        .padding(18)
        .frame(minWidth: 1040, minHeight: 860)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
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
        HStack(spacing: 14) {
            Logo()
            Text("sample anything you hear")
                .font(Theme.mono(11))
                .foregroundStyle(Theme.dim)
            Spacer()
            LinkBadge(s: s)
            sourceMenu
            MeterView(meters: s.meters)
            NewSessionButton(s: s)
            ActiveSwitch(isOn: Binding(get: { s.isCapturing }, set: { s.setActive($0) }))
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
            HStack(spacing: 6) {
                Image(systemName: "waveform.circle.fill").foregroundStyle(Theme.yellow)
                Text(s.currentSourceName).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.text)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.panelHi))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line))
    }

    private var permissionBanner: some View {
        HStack {
            Image(systemName: "lock.fill").foregroundStyle(.black)
            VStack(alignment: .leading, spacing: 2) {
                Text("L00P//TH13F braucht die Erlaubnis für Bildschirm- & Systemaudioaufnahme, um den Ton anderer Apps abzugreifen.")
                    .font(Theme.mono(11, .semibold)).foregroundStyle(.black)
                Text("Schalter für L00PTH13F einschalten (alte Einträge mit „−“ entfernen) – danach muss die App neu starten.")
                    .font(Theme.mono(10)).foregroundStyle(.black.opacity(0.7))
            }
            Spacer()
            Button { s.openPrivacySettings() } label: {
                Text("EINSTELLUNGEN").font(Theme.mono(11, .heavy)).foregroundStyle(Theme.yellow)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.black))
            }
            .buttonStyle(.plain)
            Button { relaunch() } label: {
                Text("NEU STARTEN").font(Theme.mono(11, .heavy)).foregroundStyle(Theme.yellow)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.black))
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.yellow))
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
        HStack {
            Circle().fill(s.isCapturing ? Theme.neon : Theme.dim).frame(width: 6, height: 6)
                .shadow(color: s.isCapturing ? Theme.neon : .clear, radius: 4)
            Text(s.status).font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(2)
            Spacer()
            Text("SPACE play · R würfeln · G grab · 1–4 halten = Stutter · ←→ Takt · ⌘S merken · ⌘Z zurück · ⇧⌘N neu")
                .font(Theme.mono(10)).foregroundStyle(Theme.line)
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

// MARK: - Retro-Buffer

struct RetroPanel: View {
    @ObservedObject var s: Session
    @ObservedObject var meters: Meters

    var body: some View {
        Panel(title: "Retro-Buffer · hört immer mit") {
            HStack(spacing: 12) {
                RecordCounter(meters: meters, grabSeconds: s.grabSeconds, capturing: s.isCapturing)
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { g in
                        let cap = s.retro.capacitySeconds
                        let fillW = g.size.width * CGFloat(meters.bufferSeconds / cap)
                        let grabW = g.size.width * CGFloat(min(s.grabSeconds, meters.bufferSeconds) / cap)
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4).fill(Theme.bg)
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
                Picker("", selection: $s.grabSeconds) {
                    Text("15 s").tag(15.0)
                    Text("30 s").tag(30.0)
                    Text("60 s").tag(60.0)
                    Text("2 min").tag(120.0)
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
                Button { s.grab() } label: { Label("GRAB", systemImage: "arrow.uturn.backward.circle.fill") }
                    .buttonStyle(SlabButtonStyle(face: Theme.yellow, side: Theme.yellowDeep, glow: s.isCapturing))
                    .frame(width: 120)
                    .disabled(meters.bufferSeconds < 4)
                Button { s.clearBuffer() } label: { Image(systemName: "trash") }
                    .buttonStyle(SlabButtonStyle(face: Theme.panelHi, side: .black, textColor: Theme.text))
                    .frame(width: 46)
                    .help("Retro-Buffer leeren – Zähler und Puffer beginnen bei 0:00")
                Button { openFile() } label: { Image(systemName: "folder") }
                    .buttonStyle(SlabButtonStyle(face: Theme.panelHi, side: .black, textColor: Theme.text))
                    .frame(width: 46)
                    .help("Audiodatei laden (oder einfach ins Fenster ziehen)")
            }
        }
    }

    private func openFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { s.importFile(u) }
    }
}

/// Große Sekundenanzeige: wie lange schon aufgenommen wird (seit ACTIVE bzw. seit dem
/// Leeren) – mit Ring, der sich bis zur gewählten Grab-Länge füllt.
struct RecordCounter: View {
    @ObservedObject var meters: Meters
    let grabSeconds: Double
    let capturing: Bool

    var body: some View {
        let sec = meters.recordedSeconds
        let full = sec >= grabSeconds
        let frac = min(1, sec / max(1, grabSeconds))
        HStack(spacing: 10) {
            ZStack {
                Circle().stroke(Theme.line, lineWidth: 4)
                Circle().trim(from: 0, to: frac)
                    .stroke(full ? Theme.mint : Theme.yellow, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Circle().fill(capturing ? Theme.red : Theme.line).frame(width: 10, height: 10)
                    .shadow(color: capturing ? Theme.red : .clear, radius: 5)
            }
            .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 0) {
                Text(fmtTenths(sec))
                    .font(Theme.mono(26, .heavy))
                    .foregroundStyle(capturing ? Theme.text : Theme.dim)
                    .monospacedDigit()
                Text(full ? "\(Int(grabSeconds)) S BEREIT ✓" : (capturing ? "REC · bis \(Int(grabSeconds)) s" : "AUFNAHME AUS"))
                    .font(Theme.mono(9, .heavy))
                    .foregroundStyle(full ? Theme.mint : Theme.dim)
            }
            .frame(width: 128, alignment: .leading)
        }
    }

    private func fmtTenths(_ s: Double) -> String {
        let t = max(0, s)
        let m = Int(t) / 60, sec = Int(t) % 60, d = Int((t * 10).truncatingRemainder(dividingBy: 10))
        return String(format: "%d:%02d.%d", m, sec, d)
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
            Label("NEU", systemImage: "arrow.counterclockwise.circle.fill")
                .font(Theme.mono(11, .heavy))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 10).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panelHi))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line))
        }
        .buttonStyle(.plain)
        .help("Session komplett neu starten")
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

// MARK: - Wellenform als 3D-Deck

struct WaveformDeck: View {
    @ObservedObject var s: Session

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color.black).offset(y: 8)
            RoundedRectangle(cornerRadius: 12).fill(Theme.yellowDeep.opacity(0.25)).offset(y: 6)
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [Color(hex: 0x17171A), Color(hex: 0x0E0E10)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line)
            WaveformView(s: s).padding(10)
            VStack {
                HStack {
                    Spacer()
                    StemPicker(s: s)
                }
                Spacer()
            }
            .padding(12)
            if s.isAnalyzing {
                ProgressView().controlSize(.small).tint(Theme.yellow)
            }
        }
        .frame(height: 200)
        .padding(.bottom, 8)
    }
}

struct StemPicker: View {
    @ObservedObject var s: Session
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Session.Stem.allCases) { st in
                Button { s.stem = st } label: {
                    Text(st.title)
                        .font(Theme.mono(9, .heavy))
                        .foregroundStyle(s.stem == st ? Color.black : Theme.text)
                        .padding(.horizontal, 6).frame(height: 18)
                        .background(RoundedRectangle(cornerRadius: 4).fill(s.stem == st ? Theme.mint : Theme.panelHi.opacity(0.9)))
                }
                .buttonStyle(.plain)
                .disabled(s.clip == nil)
            }
            if let p = s.stemProgress {
                ProgressView(value: p).frame(width: 60).tint(Theme.mint)
            }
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
                    .padding(.horizontal, 6).frame(height: 18)
                    .background(RoundedRectangle(cornerRadius: 4).fill(s.aiStems && model.isReady ? Theme.neon : Theme.panelHi.opacity(0.9)))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(s.aiStems ? Theme.neon : Theme.line))
            }
            .buttonStyle(.plain)
            .help(s.aiStems ? "KI-Stems (HTDemucs v4, lokal) – klicken für Stems light (DSP, sofort)" : "Stems light (DSP) – klicken für KI-Stems")
            if s.aiStems {
                switch model.state {
                case .missing:
                    Button { model.download() } label: {
                        Label("KI-MODELL LADEN · \(DemucsModel.approxMB) MB", systemImage: "arrow.down.circle.fill")
                            .font(Theme.mono(9, .heavy)).foregroundStyle(Color.black)
                            .padding(.horizontal, 6).frame(height: 18)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.yellow))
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
                            .padding(.horizontal, 6).frame(height: 18)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.red))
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
        HStack(spacing: 10) {
            Button { s.togglePlay() } label: {
                Label(s.isPlaying ? "STOP" : "PLAY", systemImage: s.isPlaying ? "stop.fill" : "play.fill")
            }
            .buttonStyle(SlabButtonStyle(face: Theme.mint, side: Theme.mintDeep, glow: s.isPlaying))
            .frame(width: 120)
            .disabled(s.loop == nil)
            Button { s.randomizeLoop() } label: { Label("RANDOMIZE LOOP", systemImage: "dice.fill") }
                .buttonStyle(SlabButtonStyle(face: Theme.yellow, side: Theme.yellowDeep, glow: true))
                .frame(width: 190)
                .disabled(s.analysis == nil)
            Spacer(minLength: 8)
            Text("STUTTER").font(Theme.mono(10, .bold)).foregroundStyle(Theme.dim)
            ForEach([(4, "1/4"), (8, "1/8"), (16, "1/16"), (32, "1/32")], id: \.0) { d, t in
                HoldButton(label: t, active: s.stutterDiv == d, onPress: { s.stutter(d) }, onRelease: { s.stutter(nil) })
            }
            ToggleChip(label: "RAMP", isOn: $s.stutterRamp, color: Theme.lilac)
            ToggleChip(label: "DROP", isOn: $s.stutterDrop, color: Theme.lilac)
            Spacer(minLength: 8)
            Button { s.clearLoop() } label: { Label("CLEAR", systemImage: "xmark.circle.fill") }
                .buttonStyle(SlabButtonStyle(face: Theme.red, side: Color(hex: 0x8A1F2B), textColor: .white))
                .frame(width: 110)
                .disabled(s.clip == nil)
                .help("Loop und Clip verwerfen (⌘Z holt ihn zurück)")
            if s.canUndoClear {
                Button { s.undoClear() } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(SlabButtonStyle(face: Theme.panelHi, side: .black, textColor: Theme.text))
                    .frame(width: 46)
                    .help("Letzten Clip zurückholen")
            }
        }
    }
}

// MARK: - Tabs

struct TabBar: View {
    @ObservedObject var s: Session
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Session.Tab.allCases) { t in
                Button { s.tab = t } label: {
                    Text(t.rawValue)
                        .font(Theme.mono(12, .heavy))
                        .foregroundStyle(s.tab == t ? Color.black : Theme.dim)
                        .padding(.horizontal, 14).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(s.tab == t ? Theme.yellow : Theme.panel))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(s.tab == t ? Theme.yellow : Theme.line))
                        .shadow(color: s.tab == t ? Theme.neon.opacity(0.4) : .clear, radius: 6)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            ExportButtons(s: s)
        }
    }
}

struct ExportButtons: View {
    @ObservedObject var s: Session
    var body: some View {
        HStack(spacing: 6) {
            Button { s.saveToLibrary() } label: {
                Label("MERKEN", systemImage: "star.fill").font(Theme.mono(11, .bold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.yellow))
            }
            .buttonStyle(.plain)
            .disabled(s.loop == nil)
            .help("Loop mit allen Effekten in der Bibliothek speichern (⌘S)")
            Button { s.saveAs() } label: {
                Label("WAV ZIEHEN / SPEICHERN", systemImage: "arrow.down.to.line").font(Theme.mono(11, .bold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0xF2F2F2)))
            }
            .buttonStyle(.plain)
            .disabled(s.loop == nil)
            .onDrag {
                if let u = s.prepareExport() { return NSItemProvider(object: u as NSURL) }
                return NSItemProvider()
            }
            .help("Direkt in Ableton, Logic oder den Finder ziehen – mit Slicer, Sampler, FX, Warp und Key-Lock")
        }
    }
}

struct LinkBadge: View {
    @ObservedObject var s: Session
    var body: some View {
        Button { s.linkOn.toggle() } label: {
            HStack(spacing: 6) {
                Circle().fill(s.linkOn ? (s.linkPeers > 0 ? Theme.mint : Theme.yellow) : Theme.line).frame(width: 8, height: 8)
                    .shadow(color: s.linkOn ? Theme.mint : .clear, radius: 4)
                Text(s.linkOn ? "LINK · \(s.linkPeers)" : "LINK").font(Theme.mono(11, .bold))
                    .foregroundStyle(s.linkOn ? Theme.text : Theme.dim)
            }
            .padding(.horizontal, 10).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panelHi))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(s.linkOn ? Theme.mint : Theme.line))
        }
        .buttonStyle(.plain)
        .help("Ableton Link: Tempo und Takt mit Live & Co. teilen (Zahl = verbundene Apps)")
    }
}
