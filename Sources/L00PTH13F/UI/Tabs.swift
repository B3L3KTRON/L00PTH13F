import AppKit
import SwiftUI
import TLCore
import UniformTypeIdentifiers

// MARK: - LOOP: Tempo, Tonart, Länge, Warp & Key-Lock

struct LoopTab: View {
    @ObservedObject var s: Session

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Panel(title: "Tempo") {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(s.analysis == nil ? "–" : String(format: "%.1f", s.bpm))
                        .font(Theme.mono(32, .heavy)).foregroundStyle(Theme.text)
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
                Confidence(v: s.tempoConfidence)
            }
            Panel(title: "Tonart") {
                Text(s.keyName)
                    .font(Theme.mono(32, .heavy)).foregroundStyle(Theme.yellow)
                    .shadow(color: Theme.neon.opacity(s.analysis == nil ? 0 : 0.45), radius: 10)
                Text(s.analysis == nil ? "nach dem Grab" : "erkannt")
                    .font(Theme.mono(10)).foregroundStyle(Theme.dim)
                Confidence(v: s.keyConfidence)
            }
            Panel(title: "Loop") {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(s.bars)").font(Theme.mono(32, .heavy)).foregroundStyle(Theme.text)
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
                                .frame(width: 28, height: 24)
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
                Text("ziehen = Takte · ⌥ ziehen = Schläge").font(Theme.mono(10)).foregroundStyle(Theme.dim)
            }
            WarpPanel(s: s)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct Confidence: View {
    let v: Double
    var body: some View {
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
}

struct WarpPanel: View {
    @ObservedObject var s: Session

    var body: some View {
        Panel(title: "Warp · Key-Lock") {
            HStack(spacing: 8) {
                ToggleChip(label: "WARP", isOn: $s.warpOn, color: Theme.mint)
                ChipButton(label: "−") { s.targetBPM = max(40, (s.targetBPM - 1).rounded()); s.pushTempoToLink() }
                Text(String(format: "%.1f", s.targetBPM))
                    .font(Theme.mono(20, .heavy)).foregroundStyle(s.warpOn ? Theme.mint : Theme.dim)
                    .frame(width: 74)
                ChipButton(label: "+") { s.targetBPM = min(300, (s.targetBPM + 1).rounded()); s.pushTempoToLink() }
                Text("BPM").font(Theme.mono(10, .bold)).foregroundStyle(Theme.dim)
            }
            HStack(spacing: 8) {
                ToggleChip(label: "KEY", isOn: $s.keyLockOn, color: Theme.mint)
                Menu {
                    ForEach([false, true], id: \.self) { minor in
                        Section(minor ? "Moll" : "Dur") {
                            ForEach(0..<12, id: \.self) { r in
                                Button(KeyMath.name(root: r, minor: minor)) { s.targetKeyRoot = r; s.targetKeyMinor = minor }
                            }
                        }
                    }
                } label: {
                    Text(KeyMath.name(root: s.targetKeyRoot, minor: s.targetKeyMinor))
                        .font(Theme.mono(14, .heavy)).foregroundStyle(s.keyLockOn ? Theme.mint : Theme.dim)
                }
                .menuStyle(.borderlessButton).fixedSize()
                if s.keyLockOn && s.analysis != nil {
                    Text(String(format: "%+d HT", s.keyShift)).font(Theme.mono(11, .bold)).foregroundStyle(Theme.text)
                }
            }
            Text(s.linkOn ? "Tempo folgt Ableton Link" : "Tempo und Tonart des Projekts – unabhängig voneinander")
                .font(Theme.mono(10)).foregroundStyle(Theme.dim)
        }
    }
}

// MARK: - SLICER

struct SlicerTab: View {
    @ObservedObject var s: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ToggleChip(label: s.slicerOn ? "SLICER AN" : "SLICER AUS", isOn: $s.slicerOn)
                Picker("", selection: $s.sliceCount) {
                    Text("8 Slices").tag(8)
                    Text("16 Slices").tag(16)
                }
                .pickerStyle(.segmented).frame(width: 180)
                Spacer()
                Text("MILD").font(Theme.mono(10, .bold)).foregroundStyle(Theme.dim)
                Slider(value: $s.slicerAmount, in: 0...1).frame(width: 140).tint(Theme.yellow)
                Text("WILD").font(Theme.mono(10, .bold)).foregroundStyle(Theme.dim)
                DiceButton(label: "WÜRFELN") { s.randomizeSlicer() }
                ChipButton(label: "RESET") { s.resetSlicer() }
            }
            HStack(spacing: 6) {
                ForEach(0..<s.sliceCount, id: \.self) { i in
                    SliceCell(s: s, steps: s.steps, index: i)
                }
            }
            .frame(height: 112)
            Text("Klick = anderer Slice · ⌥ Klick = rückwärts · ⇧ Klick = Ratchet ×2/×4 · ⌘ Klick = Gate · Rechtsklick = Menü")
                .font(Theme.mono(10)).foregroundStyle(Theme.dim)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
    }
}

struct SliceCell: View {
    @ObservedObject var s: Session
    @ObservedObject var steps: StepState
    let index: Int

    var body: some View {
        let st = s.sliceSteps[index]
        let active = steps.slice == index && s.slicerOn
        let muted = st.gain < 0.5
        let moved = Int(st.src) != index || st.reverse != 0 || st.repeats != 1 || st.gate < 0.99 || muted
        VStack(spacing: 4) {
            Text("\(Int(st.src) + 1)")
                .font(Theme.mono(s.sliceCount > 8 ? 16 : 22, .heavy))
                .foregroundStyle(muted ? Theme.dim : (moved ? Color.black : Theme.text))
            HStack(spacing: 2) {
                if st.reverse != 0 { Image(systemName: "arrow.uturn.left") }
                if st.repeats > 1 { Text("×\(st.repeats)") }
                if st.gate < 0.99 { Text("\(Int(st.gate * 100))%") }
                if muted { Image(systemName: "speaker.slash.fill") }
            }
            .font(Theme.mono(9, .bold))
            .foregroundStyle(moved && !muted ? Color.black : Theme.dim)
            // Gate als Balken
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.black.opacity(0.3))
                    Capsule().fill(moved && !muted ? Color.black.opacity(0.6) : Theme.yellow.opacity(0.7))
                        .frame(width: g.size.width * CGFloat(st.gate))
                }
            }
            .frame(height: 3)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 7).fill(Color.black).offset(y: 4)
                RoundedRectangle(cornerRadius: 7).fill(muted ? Theme.panel : (moved ? Theme.yellow : Theme.panelHi))
                RoundedRectangle(cornerRadius: 7).strokeBorder(active ? Theme.mint : Theme.line, lineWidth: active ? 2 : 1)
            })
        .shadow(color: active ? Theme.mint.opacity(0.8) : .clear, radius: 8)
        .contentShape(Rectangle())
        .onTapGesture {
            let m = NSEvent.modifierFlags
            if m.contains(.option) { s.toggleSliceReverse(index) }
            else if m.contains(.shift) { s.cycleSliceRepeat(index) }
            else if m.contains(.command) { s.cycleSliceGate(index) }
            else { s.cycleSliceSource(index) }
        }
        .contextMenu {
            Button("Rückwärts an/aus") { s.toggleSliceReverse(index) }
            Button("Ratchet ×1 / ×2 / ×4") { s.cycleSliceRepeat(index) }
            Button("Gate 100 / 50 / 25 %") { s.cycleSliceGate(index) }
            Button(muted ? "Stummschaltung aufheben" : "Stumm") { s.toggleSliceMute(index) }
            Divider()
            Menu("Spielt Slice …") {
                ForEach(0..<s.sliceCount, id: \.self) { k in
                    Button("\(k + 1)") { s.sliceSteps[index].src = Int32(k); if !s.slicerOn { s.slicerOn = true } }
                }
            }
        }
    }
}

// MARK: - SAMPLER

struct SamplerTab: View {
    @ObservedObject var s: Session

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            // 16 Pads (Slices des Loops)
            VStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { col in
                            PadView(s: s, pad: row * 4 + col)
                        }
                    }
                }
            }
            .frame(width: 236)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ToggleChip(label: s.sampler.enabled ? "SEQUENCER AN" : "SEQUENCER AUS", isOn: $s.sampler.enabled)
                    Picker("", selection: $s.sampler.mode) {
                        ForEach(SamplerModel.Mode.allCases) { m in Text(m.title).tag(m) }
                    }
                    .pickerStyle(.segmented).frame(width: 260)
                    Spacer()
                    Text("MILD").font(Theme.mono(10, .bold)).foregroundStyle(Theme.dim)
                    Slider(value: $s.samplerAmount, in: 0...1).frame(width: 100).tint(Theme.yellow)
                    Text("WILD").font(Theme.mono(10, .bold)).foregroundStyle(Theme.dim)
                    DiceButton(label: "WÜRFELN") { s.randomizeSampler() }
                    ChipButton(label: "LEEREN") { s.clearSampler() }
                }
                HStack(spacing: 4) {
                    ForEach(0..<16, id: \.self) { i in StepCell(s: s, steps: s.steps, index: i) }
                }
                .frame(height: 64)
                HStack(spacing: 14) {
                    Knob(value: Binding(get: { Double(s.sampler.swing) / 0.6 }, set: { s.sampler.swing = Float($0 * 0.6) }),
                         label: "SWING", display: { "\(Int(($0 * 60).rounded()))%" })
                    Knob(value: Binding(get: { Double(s.sampler.decay) }, set: { s.sampler.decay = Float(max(0.05, $0)) }),
                         label: "LÄNGE")
                    Knob(value: Binding(get: { Double(s.sampler.level) }, set: { s.sampler.level = Float($0) }),
                         label: "PADS", color: Theme.mint)
                    Knob(value: Binding(get: { Double(s.sampler.loopLevel) }, set: { s.sampler.loopLevel = Float($0) }),
                         label: "LOOP", color: Theme.mint)
                    Spacer()
                    MIDIExportButton(s: s)
                }
                Text("Pad wählen, dann Steps setzen · Rechtsklick auf Step = Tonhöhe & Velocity · Pads = 16 Slices des Loops · Chords = Dreiklänge der erkannten Tonart")
                    .font(Theme.mono(10)).foregroundStyle(Theme.dim)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
    }
}

struct PadView: View {
    @ObservedObject var s: Session
    let pad: Int
    @State private var down = false

    var body: some View {
        let sel = s.selectedPad == pad
        let used = s.sampler.pads.contains(pad)
        Text("\(pad + 1)")
            .font(Theme.mono(14, .heavy))
            .foregroundStyle(sel ? Color.black : (used ? Theme.yellow : Theme.text))
            .frame(width: 52, height: 40)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 7).fill(Color.black).offset(y: down ? 1 : 4)
                    RoundedRectangle(cornerRadius: 7).fill(sel ? Theme.yellow : Theme.panelHi)
                    RoundedRectangle(cornerRadius: 7).strokeBorder(used && !sel ? Theme.yellow.opacity(0.6) : Theme.line)
                })
            .offset(y: down ? 3 : 0)
            .shadow(color: sel ? Theme.neon.opacity(0.5) : .clear, radius: 8)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !down { down = true; s.triggerPad(pad) } }
                .onEnded { _ in down = false })
            .disabled(s.loop == nil)
            .padding(.bottom, 4)
    }
}

struct StepCell: View {
    @ObservedObject var s: Session
    @ObservedObject var steps: StepState
    let index: Int

    var body: some View {
        let pad = s.sampler.pads[index]
        let on = pad >= 0
        let now = steps.step == index && s.sampler.enabled && s.isPlaying
        let beat = index % 4 == 0
        VStack(spacing: 2) {
            Text(on ? "\(pad + 1)" : "·").font(Theme.mono(13, .heavy))
            if on && s.sampler.mode != .rhythm || (on && s.sampler.pitch[index] != 0) {
                Text(String(format: "%+d", Int(s.sampler.pitch[index]))).font(Theme.mono(9, .bold))
            }
        }
        .foregroundStyle(on ? Color.black : Theme.dim)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 5).fill(Color.black).offset(y: 3)
                RoundedRectangle(cornerRadius: 5)
                    .fill(on ? Theme.yellow.opacity(0.55 + 0.45 * Double(s.sampler.vel[index])) : (beat ? Theme.panelHi : Theme.panel))
                RoundedRectangle(cornerRadius: 5).strokeBorder(now ? Theme.mint : Theme.line, lineWidth: now ? 2 : 1)
            })
        .shadow(color: now ? Theme.mint.opacity(0.8) : .clear, radius: 6)
        .contentShape(Rectangle())
        .onTapGesture { s.toggleStep(index) }
        .contextMenu {
            Button("Tonhöhe +1") { s.nudgeStepPitch(index, 1) }
            Button("Tonhöhe −1") { s.nudgeStepPitch(index, -1) }
            Button("Oktave hoch") { s.nudgeStepPitch(index, 12) }
            Button("Oktave runter") { s.nudgeStepPitch(index, -12) }
            Button("Tonhöhe 0") { s.sampler.pitch[index] = 0 }
            Divider()
            ForEach([0.4, 0.7, 1.0], id: \.self) { v in
                Button("Velocity \(Int(v * 100)) %") { s.sampler.vel[index] = Float(v) }
            }
        }
    }
}

struct MIDIExportButton: View {
    @ObservedObject var s: Session
    var body: some View {
        Button { s.saveMIDI() } label: {
            Label("MIDI ZIEHEN / SPEICHERN", systemImage: "pianokeys").font(Theme.mono(11, .bold))
                .foregroundStyle(Color.black)
                .padding(.horizontal, 10).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.lilac))
        }
        .buttonStyle(.plain)
        .onDrag {
            if let u = s.prepareMIDI() { return NSItemProvider(object: u as NSURL) }
            return NSItemProvider()
        }
        .help("Pattern als MIDI-Clip ins DAW ziehen (Rhythm: Drum-Rack ab C1, Melody/Chords ab C3)")
    }
}

// MARK: - FX

struct FXTab: View {
    @ObservedObject var s: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("SIGNALWEG: FILTER → DRIVE → CHORUS → PHASER → DELAY → REVERB")
                    .font(Theme.mono(10, .bold)).foregroundStyle(Theme.dim)
                Spacer()
                Text("MILD").font(Theme.mono(10, .bold)).foregroundStyle(Theme.dim)
                Slider(value: $s.fxAmount, in: 0...1).frame(width: 120).tint(Theme.yellow)
                Text("WILD").font(Theme.mono(10, .bold)).foregroundStyle(Theme.dim)
                DiceButton(label: "ROLL THE DICE") { s.randomizeFX(nil) }
                ChipButton(label: "ALLES AUS") { s.resetFX(nil) }
            }
            HStack(alignment: .top, spacing: 8) {
                FXModule(s: s, slot: .filter) {
                    Picker("", selection: $s.fx.filter_mode) {
                        Text("LP").tag(Int32(0)); Text("BP").tag(Int32(1)); Text("HP").tag(Int32(2))
                    }
                    .pickerStyle(.segmented).frame(width: 110)
                    HStack {
                        Knob(value: Binding(get: { log(Double(s.fx.filter_cutoff) / 20) / log(1000) },
                                            set: { s.fx.filter_cutoff = Float(20 * pow(1000, $0)) }),
                             label: "CUTOFF", display: { v in let f = 20 * pow(1000, v); return f >= 1000 ? String(format: "%.1fk", f / 1000) : "\(Int(f))" })
                        Knob(value: fb(\.filter_res), label: "RESO")
                    }
                }
                FXModule(s: s, slot: .drive) {
                    Knob(value: fb(\.drive), label: "DRIVE", color: Theme.red)
                }
                FXModule(s: s, slot: .chorus) {
                    HStack {
                        Knob(value: Binding(get: { Double(s.fx.chorus_rate) / 3 }, set: { s.fx.chorus_rate = Float(max(0.05, $0 * 3)) }),
                             label: "RATE", display: { String(format: "%.1fHz", $0 * 3) })
                        Knob(value: fb(\.chorus_depth), label: "DEPTH")
                    }
                }
                FXModule(s: s, slot: .phaser) {
                    HStack {
                        Knob(value: Binding(get: { Double(s.fx.phaser_rate) / 2 }, set: { s.fx.phaser_rate = Float(max(0.02, $0 * 2)) }),
                             label: "RATE", display: { String(format: "%.2fHz", $0 * 2) })
                        Knob(value: Binding(get: { Double(s.fx.phaser_fb) / 0.9 }, set: { s.fx.phaser_fb = Float($0 * 0.9) }), label: "FB")
                    }
                }
                FXModule(s: s, slot: .delay) {
                    HStack(spacing: 4) {
                        Picker("", selection: $s.fx.delay_div) {
                            Text("1/4").tag(Int32(4)); Text("1/8.").tag(Int32(6)); Text("1/8").tag(Int32(8)); Text("1/16").tag(Int32(16))
                        }
                        .pickerStyle(.menu).frame(width: 70)
                        ToggleChip(label: "PING", isOn: Binding(get: { s.fx.delay_pingpong != 0 }, set: { s.fx.delay_pingpong = $0 ? 1 : 0 }))
                    }
                    HStack {
                        Knob(value: Binding(get: { Double(s.fx.delay_fb) / 0.95 }, set: { s.fx.delay_fb = Float($0 * 0.95) }), label: "FB")
                        Knob(value: fb(\.delay_damp), label: "DAMP")
                    }
                }
                FXModule(s: s, slot: .reverb) {
                    HStack {
                        Knob(value: fb(\.reverb_size), label: "SIZE")
                        Knob(value: fb(\.reverb_damp), label: "DAMP")
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
    }

    /// Binding auf ein Float-Feld 0…1 der FX-Parameter
    private func fb(_ kp: WritableKeyPath<TLFXParams, Float>) -> Binding<Double> {
        Binding(get: { Double(s.fx[keyPath: kp]) }, set: { s.fx[keyPath: kp] = Float($0) })
    }
}

struct FXModule<Content: View>: View {
    @ObservedObject var s: Session
    let slot: FXSlot
    @ViewBuilder var content: Content

    private var mix: Binding<Double> {
        switch slot {
        case .filter: return Binding(get: { Double(s.fx.filter_mix) }, set: { s.fx.filter_mix = Float($0) })
        case .drive: return Binding(get: { Double(s.fx.drive) }, set: { s.fx.drive = Float($0) })
        case .chorus: return Binding(get: { Double(s.fx.chorus_mix) }, set: { s.fx.chorus_mix = Float($0) })
        case .phaser: return Binding(get: { Double(s.fx.phaser_mix) }, set: { s.fx.phaser_mix = Float($0) })
        case .delay: return Binding(get: { Double(s.fx.delay_mix) }, set: { s.fx.delay_mix = Float($0) })
        case .reverb: return Binding(get: { Double(s.fx.reverb_mix) }, set: { s.fx.reverb_mix = Float($0) })
        }
    }

    var body: some View {
        let on = s.isFXOn(slot)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    if on { s.resetFX(slot) } else { mix.wrappedValue = slot == .drive ? 0.4 : (slot == .filter ? 1 : 0.35) }
                } label: {
                    Image(systemName: "power").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(on ? Color.black : Theme.dim)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(on ? Theme.yellow : Theme.panelHi))
                        .shadow(color: on ? Theme.neon.opacity(0.7) : .clear, radius: 5)
                }
                .buttonStyle(.plain)
                Image(systemName: slot.icon).font(.system(size: 11)).foregroundStyle(on ? Theme.lilac : Theme.dim)
                Text(slot.title).font(Theme.mono(11, .heavy)).foregroundStyle(on ? Theme.text : Theme.dim)
                Spacer()
                Button { s.randomizeFX(slot) } label: { Image(systemName: "dice").foregroundStyle(Theme.yellow) }
                    .buttonStyle(.plain)
            }
            if slot != .drive {
                Knob(value: mix, label: slot == .filter ? "MIX" : "MIX", color: Theme.lilac)
            }
            content
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Theme.panelHi : Theme.bg))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Theme.lilac.opacity(0.6) : Theme.line))
        .opacity(on ? 1 : 0.75)
    }
}

// MARK: - LIBRARY

struct LibraryTab: View {
    @ObservedObject var s: Session
    @ObservedObject var lib: LibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim)
                TextField("Suchen: Name, Quelle, BPM, Tonart, Tag …", text: $lib.query)
                    .textFieldStyle(.plain).font(Theme.mono(12))
                    .padding(6).background(RoundedRectangle(cornerRadius: 6).fill(Theme.bg))
                Text("\(lib.filtered.count) Loops").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                ChipButton(label: "ORDNER") { NSWorkspace.shared.open(lib.folder) }
            }
            if lib.items.isEmpty {
                Text("Noch leer. Mit MERKEN (⌘S) landet der aktuelle Loop – mit allen Effekten – hier.")
                    .font(Theme.mono(11)).foregroundStyle(Theme.dim).padding(.top, 20)
                    .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(lib.filtered) { item in LibraryRow(s: s, lib: lib, item: item) }
                    }
                }
                .frame(maxHeight: 190)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
    }
}

struct LibraryRow: View {
    @ObservedObject var s: Session
    @ObservedObject var lib: LibraryStore
    let item: LibraryItem
    @State private var tags = ""

    var body: some View {
        let playing = lib.playingID == item.id
        HStack(spacing: 10) {
            Button { lib.togglePreview(item) } label: {
                Image(systemName: playing ? "stop.fill" : "play.fill")
                    .foregroundStyle(playing ? Color.black : Theme.mint)
                    .frame(width: 26, height: 22)
                    .background(RoundedRectangle(cornerRadius: 5).fill(playing ? Theme.mint : Theme.panelHi))
            }
            .buttonStyle(.plain)
            Image(systemName: "line.3.horizontal").foregroundStyle(Theme.dim)
                .help("Ziehen = Datei ins DAW")
            Text(item.name).font(Theme.mono(11, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(String(format: "%.1f", item.bpm)).font(Theme.mono(11)).foregroundStyle(Theme.yellow).frame(width: 46)
            Text(item.key).font(Theme.mono(11)).foregroundStyle(Theme.text).frame(width: 56)
            Text("\(item.bars) T").font(Theme.mono(11)).foregroundStyle(Theme.dim).frame(width: 34)
            Text(item.stem).font(Theme.mono(10, .bold)).foregroundStyle(Theme.mint).frame(width: 52)
            TextField("Tags", text: $tags, onCommit: { lib.setTags(item.id, tags) })
                .textFieldStyle(.plain).font(Theme.mono(11)).frame(width: 140)
                .padding(3).background(RoundedRectangle(cornerRadius: 4).fill(Theme.bg))
            Button { s.importFile(lib.url(item)) } label: { Image(systemName: "square.and.arrow.down").foregroundStyle(Theme.text) }
                .buttonStyle(.plain).help("In L00P//TH13F laden")
            Button { lib.remove(item.id) } label: { Image(systemName: "trash").foregroundStyle(Theme.red) }
                .buttonStyle(.plain).help("In den Papierkorb")
        }
        .padding(.horizontal, 8).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(playing ? Theme.panelHi : Theme.bg))
        .onAppear { tags = item.tags.joined(separator: ", ") }
        .onDrag { NSItemProvider(object: lib.url(item) as NSURL) }
    }
}

// MARK: - MIDI

struct MIDITab: View {
    @ObservedObject var midi: MIDIController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("MIDI-LEARN: LEARN drücken, dann Regler/Taste am Controller bewegen")
                    .font(Theme.mono(11, .bold)).foregroundStyle(Theme.text)
                Spacer()
                Text("Zuletzt: \(midi.lastMessage)").font(Theme.mono(10)).foregroundStyle(Theme.dim)
                Text(midi.sourceNames.isEmpty ? "kein Gerät" : midi.sourceNames.joined(separator: ", "))
                    .font(Theme.mono(10)).foregroundStyle(Theme.mint).lineLimit(1)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 4) {
                    ForEach(MIDITarget.allCases) { t in
                        HStack(spacing: 6) {
                            Image(systemName: t.isContinuous ? "dial.medium" : "button.programmable")
                                .foregroundStyle(Theme.dim).frame(width: 16)
                            Text(t.title).font(Theme.mono(11)).foregroundStyle(Theme.text).lineLimit(1)
                            Spacer()
                            Text(midi.bindings[t]?.label ?? "–").font(Theme.mono(10)).foregroundStyle(Theme.yellow).lineLimit(1)
                            Button { midi.learning = midi.learning == t ? nil : t } label: {
                                Text(midi.learning == t ? "…" : "LEARN").font(Theme.mono(10, .bold))
                                    .foregroundStyle(midi.learning == t ? Color.black : Theme.text)
                                    .padding(.horizontal, 6).frame(height: 20)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(midi.learning == t ? Theme.neon : Theme.panelHi))
                            }
                            .buttonStyle(.plain)
                            if midi.bindings[t] != nil {
                                Button { midi.clear(t) } label: { Image(systemName: "xmark").foregroundStyle(Theme.dim) }
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 6).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 5).fill(midi.learning == t ? Theme.panelHi : Theme.bg))
                    }
                }
            }
            .frame(maxHeight: 190)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
    }
}
