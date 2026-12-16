import CoreMIDI
import Foundation

/// Ziele, die per MIDI-Learn belegt werden können.
enum MIDITarget: String, CaseIterable, Codable, Identifiable {
    case grab, play, randomize, clear, stutter4, stutter8, stutter16, stutter32
    case slicerDice, fxDice, samplerToggle, loopLeft, loopRight
    case filterCutoff, filterMix, drive, chorusMix, phaserMix, delayMix, reverbMix, samplerLevel, loopLevel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grab: return "Grab"
        case .play: return "Play / Stop"
        case .randomize: return "Loop würfeln"
        case .clear: return "Clear"
        case .stutter4: return "Stutter 1/4 (halten)"
        case .stutter8: return "Stutter 1/8 (halten)"
        case .stutter16: return "Stutter 1/16 (halten)"
        case .stutter32: return "Stutter 1/32 (halten)"
        case .slicerDice: return "Slicer würfeln"
        case .fxDice: return "FX würfeln"
        case .samplerToggle: return "Sampler an/aus"
        case .loopLeft: return "Loop ◀ Takt"
        case .loopRight: return "Loop ▶ Takt"
        case .filterCutoff: return "Filter Cutoff"
        case .filterMix: return "Filter Mix"
        case .drive: return "Drive"
        case .chorusMix: return "Chorus Mix"
        case .phaserMix: return "Phaser Mix"
        case .delayMix: return "Delay Mix"
        case .reverbMix: return "Reverb Mix"
        case .samplerLevel: return "Sampler Level"
        case .loopLevel: return "Loop Level (Sampler)"
        }
    }

    /// Stufenlose Ziele (CC 0…127) vs. Tasten (Note an/aus oder CC ≥ 64)
    var isContinuous: Bool {
        switch self {
        case .filterCutoff, .filterMix, .drive, .chorusMix, .phaserMix, .delayMix, .reverbMix, .samplerLevel, .loopLevel: return true
        default: return false
        }
    }
}

struct MIDIBinding: Codable, Equatable {
    enum Kind: String, Codable { case cc, note }
    var kind: Kind
    var channel: Int
    var number: Int
    var label: String { "\(kind == .cc ? "CC" : "Note") \(number) · Kanal \(channel + 1)" }
}

/// CoreMIDI-Eingang von allen Quellen. Meldet Ereignisse im Main-Thread.
final class MIDIController: ObservableObject {
    @Published private(set) var bindings: [MIDITarget: MIDIBinding] = [:]
    @Published var learning: MIDITarget?
    @Published private(set) var lastMessage: String = "–"
    @Published private(set) var sourceNames: [String] = []

    /// value: 0…1 (stufenlos) bzw. 1 = gedrückt, 0 = losgelassen
    var onTarget: ((MIDITarget, Double) -> Void)?

    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private let storeKey = "midiBindings"

    init() {
        load()
        setup()
    }

    private func setup() {
        let status = MIDIClientCreateWithBlock("L00PTH13F" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.connectAll() }
        }
        guard status == noErr else { return }
        MIDIInputPortCreateWithProtocol(client, "in" as CFString, ._1_0, &port) { [weak self] list, _ in
            self?.handle(list)
        }
        connectAll()
    }

    private func connectAll() {
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let src = MIDIGetSource(i)
            MIDIPortConnectSource(port, src, nil)
            var name: Unmanaged<CFString>?
            if MIDIObjectGetStringProperty(src, kMIDIPropertyDisplayName, &name) == noErr, let n = name?.takeRetainedValue() {
                names.append(n as String)
            }
        }
        sourceNames = names
    }

    private func handle(_ list: UnsafePointer<MIDIEventList>) {
        for packet in list.unsafeSequence() {
            let count = Int(packet.pointee.wordCount)
            guard count > 0 else { continue }
            let word: UInt32 = withUnsafeBytes(of: packet.pointee.words) { $0.load(as: UInt32.self) }
            let type = (word >> 28) & 0xF
            guard type == 0x2 else { continue }           // MIDI-1.0-Kanalnachricht
            let status = Int((word >> 16) & 0xFF)
            let d1 = Int((word >> 8) & 0x7F), d2 = Int(word & 0x7F)
            let kind = status & 0xF0, ch = status & 0x0F
            DispatchQueue.main.async { [weak self] in self?.dispatch(kind: kind, channel: ch, d1: d1, d2: d2) }
        }
    }

    private func dispatch(kind: Int, channel: Int, d1: Int, d2: Int) {
        let binding: MIDIBinding
        var value: Double
        switch kind {
        case 0xB0: binding = MIDIBinding(kind: .cc, channel: channel, number: d1); value = Double(d2) / 127
        case 0x90: binding = MIDIBinding(kind: .note, channel: channel, number: d1); value = d2 > 0 ? 1 : 0
        case 0x80: binding = MIDIBinding(kind: .note, channel: channel, number: d1); value = 0
        default: return
        }
        lastMessage = binding.label + " = \(d2)"
        if let t = learning {
            bindings = bindings.filter { $0.value != binding }   // eine Taste = ein Ziel
            bindings[t] = binding
            learning = nil
            save()
            return
        }
        for (t, b) in bindings where b == binding {
            if !t.isContinuous && binding.kind == .cc { value = value >= 0.5 ? 1 : 0 }
            onTarget?(t, value)
        }
    }

    func clear(_ t: MIDITarget) { bindings[t] = nil; save() }

    private func save() {
        let dict = Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(dict) { UserDefaults.standard.set(data, forKey: storeKey) }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let dict = try? JSONDecoder().decode([String: MIDIBinding].self, from: data) else { return }
        var b: [MIDITarget: MIDIBinding] = [:]
        for (k, v) in dict { if let t = MIDITarget(rawValue: k) { b[t] = v } }
        bindings = b
    }
}
