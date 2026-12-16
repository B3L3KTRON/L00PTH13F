import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var s = Session()

    var body: some View {
        VStack(spacing: 14) {
            header
            if s.needsPermission { permissionBanner }
            retroPanel
            waveformDeck
            infoRow
            actionRow
            footer
        }
        .padding(20)
        .frame(minWidth: 860, minHeight: 640)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .task { await s.refreshApps() }
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first else { return false }
            s.importFile(u)
            return true
        }
        .background(shortcuts)
    }

    // MARK: Kopfzeile

    private var header: some View {
        HStack(spacing: 16) {
            Logo()
            Text("sample anything you hear")
                .font(Theme.mono(11))
                .foregroundStyle(Theme.dim)
            Spacer()
            sourceMenu
            LevelMeter(level: s.level)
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
            Text("L00P//TH13F braucht die Erlaubnis für Bildschirm- & Systemaudioaufnahme, um den Ton anderer Apps abzugreifen.")
                .font(Theme.mono(11, .semibold)).foregroundStyle(.black)
            Spacer()
            Button("Einstellungen öffnen") { s.openPrivacySettings() }
                .buttonStyle(.borderedProminent).tint(.black)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.yellow))
    }

    // MARK: Retro-Buffer

    private var retroPanel: some View {
        Panel(title: "Retro-Buffer · hört immer mit") {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4).fill(Theme.bg)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Theme.yellow.opacity(s.isCapturing ? 1 : 0.4))
                                .frame(width: g.size.width * CGFloat(s.bufferSeconds / s.retro.capacitySeconds))
                                .shadow(color: s.isCapturing ? Theme.neon.opacity(0.6) : .clear, radius: 6)
                            // Markierung: was GRAB gerade holen würde
                            let grabW = g.size.width * CGFloat(min(s.grabSeconds, s.bufferSeconds) / s.retro.capacitySeconds)
                            let fillW = g.size.width * CGFloat(s.bufferSeconds / s.retro.capacitySeconds)
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Theme.mint, lineWidth: 2)
                                .frame(width: max(0, grabW))
                                .offset(x: max(0, fillW - grabW))
                        }
                    }
                    .frame(height: 16)
                    Text("\(fmt(s.bufferSeconds)) / \(fmt(s.retro.capacitySeconds)) im Puffer · grün = wird geholt")
                        .font(Theme.mono(10)).foregroundStyle(Theme.dim)
                }
                Picker("", selection: $s.grabSeconds) {
                    Text("15 s").tag(15.0)
                    Text("30 s").tag(30.0)
                    Text("60 s").tag(60.0)
                    Text("2 min").tag(120.0)
                }
                .pickerStyle(.segmented)
                .frame(width: 230)
                Button { s.grab() } label: { Label("GRAB", systemImage: "arrow.uturn.backward.circle.fill") }
                    .buttonStyle(SlabButtonStyle(face: Theme.yellow, side: Theme.yellowDeep, glow: s.isCapturing))
                    .frame(width: 130)
                    .disabled(s.bufferSeconds < 4)
                Button { openFile() } label: { Image(systemName: "folder") }
                    .buttonStyle(SlabButtonStyle(face: Theme.panelHi, side: .black, textColor: Theme.text))
                    .frame(width: 50)
                    .help("Audiodatei laden (oder einfach ins Fenster ziehen)")
            }
        }
    }

    // MARK: Wellenform als 3D-Deck

    private var waveformDeck: some View {
        ZStack {
            // Seiten- und Unterkante des Decks
            RoundedRectangle(cornerRadius: 12).fill(Color.black).offset(y: 8)
            RoundedRectangle(cornerRadius: 12).fill(Theme.yellowDeep.opacity(0.25)).offset(y: 6)
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [Color(hex: 0x17171A), Color(hex: 0x0E0E10)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line)
            WaveformView(s: s).padding(10)
            if s.isAnalyzing {
                ProgressView().controlSize(.small).tint(Theme.yellow)
            }
        }
        .frame(height: 230)
        .padding(.bottom, 8)
    }

    // MARK: BPM / Tonart / Loop

    private var infoRow: some View {
        HStack(spacing: 12) {
            Panel(title: "Tempo") {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(s.analysis == nil ? "–" : String(format: "%.1f", s.bpm))
                        .font(Theme.mono(34, .heavy)).foregroundStyle(Theme.text)
                    Text("BPM").font(Theme.mono(11, .bold)).foregroundStyle(Theme.dim)
                    Spacer()
                }
                HStack(spacing: 4) {
                    ChipButton(label: "−1") { s.nudgeBPM(-1) }
                    ChipButton(label: "−.1") { s.nudgeBPM(-0.1) }
                    ChipButton(label: "+.1") { s.nudgeBPM(0.1) }
                    ChipButton(label: "+1") { s.nudgeBPM(1) }
                    ChipButton(label: "½") { s.halveBPM() }
                    ChipButton(label: "×2") { s.doubleBPM() }
                }
                .disabled(s.analysis == nil)
                confidence(s.tempoConfidence)
            }
            Panel(title: "Tonart") {
                Text(s.keyName)
                    .font(Theme.mono(34, .heavy)).foregroundStyle(Theme.yellow)
                    .shadow(color: Theme.neon.opacity(s.analysis == nil ? 0 : 0.45), radius: 10)
                Text(s.analysis == nil ? "nach dem Grab" : "für Key-Lock & Harmonie")
                    .font(Theme.mono(10)).foregroundStyle(Theme.dim)
                confidence(s.keyConfidence)
            }
            Panel(title: "Loop") {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(s.bars)").font(Theme.mono(34, .heavy)).foregroundStyle(Theme.text)
                    Text(s.bars == 1 ? "TAKT" : "TAKTE").font(Theme.mono(11, .bold)).foregroundStyle(Theme.dim)
                    Spacer()
                    if s.loopLength > 0 {
                        Text(String(format: "%.2f s", Double(s.loopLength) / AudioClip.workingRate))
                            .font(Theme.mono(11)).foregroundStyle(Theme.dim)
                    }
                }
                HStack(spacing: 4) {
                    ForEach(Session.barChoices, id: \.self) { b in
                        Button { s.bars = b } label: {
                            Text("\(b)")
                                .font(Theme.mono(12, .bold))
                                .foregroundStyle(s.bars == b ? Color.black : Theme.text)
                                .frame(width: 30, height: 24)
                                .background(RoundedRectangle(cornerRadius: 5).fill(s.bars == b ? Theme.yellow : Theme.panelHi))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    ChipButton(label: "◀") { s.moveLoop(byBars: -1) }
                    ChipButton(label: "▶") { s.moveLoop(byBars: 1) }
                }
                .disabled(s.analysis == nil)
                Text("ziehen = Takte · ⌥ ziehen = Schläge")
                    .font(Theme.mono(10)).foregroundStyle(Theme.dim)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func confidence(_ v: Double) -> some View {
        HStack(spacing: 6) {
            Text("SICHER").font(Theme.mono(9, .semibold)).foregroundStyle(Theme.dim)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.line)
                    Capsule().fill(v > 0.5 ? Theme.mint : Theme.yellow).frame(width: g.size.width * CGFloat(v))
                }
            }
            .frame(height: 4)
        }
    }

    // MARK: Aktionen

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button { s.randomizeLoop() } label: { Label("RANDOMIZE LOOP", systemImage: "dice.fill") }
                .buttonStyle(SlabButtonStyle(face: Theme.yellow, side: Theme.yellowDeep, glow: true))
                .disabled(s.analysis == nil)
            Button { s.togglePlay() } label: {
                Label(s.isPlaying ? "STOP" : "PLAY", systemImage: s.isPlaying ? "stop.fill" : "play.fill")
            }
            .buttonStyle(SlabButtonStyle(face: Theme.mint, side: Theme.mintDeep, glow: s.isPlaying))
            .disabled(s.loop == nil)
            Button { s.saveAs() } label: {
                Label("WAV ZIEHEN ODER SPEICHERN", systemImage: "arrow.down.to.line")
            }
            .buttonStyle(SlabButtonStyle(face: Color(hex: 0xF2F2F2), side: Color(hex: 0x8A8A8A)))
            .disabled(s.loop == nil)
            .onDrag {
                if let u = s.prepareExport() { return NSItemProvider(object: u as NSURL) }
                return NSItemProvider()
            }
            .help("Direkt in Ableton, Logic oder den Finder ziehen")
        }
    }

    private var footer: some View {
        HStack {
            Circle().fill(s.isCapturing ? Theme.neon : Theme.dim).frame(width: 6, height: 6)
                .shadow(color: s.isCapturing ? Theme.neon : .clear, radius: 4)
            Text(s.status).font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(2)
            Spacer()
            Text("SPACE play · R würfeln · G grab · ←→ Takt").font(Theme.mono(10)).foregroundStyle(Theme.line)
        }
    }

    // Unsichtbare Tasten für Tastaturkürzel
    private var shortcuts: some View {
        ZStack {
            Button("") { s.togglePlay() }.keyboardShortcut(.space, modifiers: [])
            Button("") { s.randomizeLoop() }.keyboardShortcut("r", modifiers: [])
            Button("") { s.grab() }.keyboardShortcut("g", modifiers: [])
            Button("") { s.moveLoop(byBars: -1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { s.moveLoop(byBars: 1) }.keyboardShortcut(.rightArrow, modifiers: [])
        }
        .opacity(0)
        .allowsHitTesting(false)
    }

    private func openFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { s.importFile(u) }
    }

    private func fmt(_ sec: Double) -> String {
        let t = Int(sec.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
