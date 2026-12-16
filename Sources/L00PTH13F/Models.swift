import Foundation
import TLCore

// MARK: - Sampler (Swift-Modell, wird in TLSamplerParams übersetzt)

struct SamplerModel: Equatable {
    enum Mode: Int, CaseIterable, Identifiable {
        case rhythm = 0, melody, chords
        var id: Int { rawValue }
        var title: String { ["RHYTHM", "MELODY", "CHORDS"][rawValue] }
    }

    var enabled = false
    var mode: Mode = .rhythm
    var pads = [Int](repeating: -1, count: 16)        // Pad pro Step, -1 = Pause
    var pitch = [Float](repeating: 0, count: 16)      // Halbtöne
    var vel = [Float](repeating: 0.9, count: 16)
    var chords = [[Int]](repeating: [0, 4, 7], count: 16)
    var swing: Float = 0
    var level: Float = 1
    var loopLevel: Float = 0
    var decay: Float = 1

    func cParams() -> TLSamplerParams {
        var p = TLSamplerParams()
        tl_sampler_default(&p)
        p.enabled = enabled ? 1 : 0
        p.mode = Int32(mode.rawValue)
        p.swing = swing; p.level = level; p.loop_level = loopLevel; p.decay = decay
        withUnsafeMutablePointer(to: &p.pad) { t in
            t.withMemoryRebound(to: Int32.self, capacity: 16) { for i in 0..<16 { $0[i] = Int32(pads[i]) } }
        }
        withUnsafeMutablePointer(to: &p.pitch) { t in
            t.withMemoryRebound(to: Float.self, capacity: 16) { for i in 0..<16 { $0[i] = pitch[i] } }
        }
        withUnsafeMutablePointer(to: &p.vel) { t in
            t.withMemoryRebound(to: Float.self, capacity: 16) { for i in 0..<16 { $0[i] = vel[i] } }
        }
        withUnsafeMutablePointer(to: &p.chord) { t in
            t.withMemoryRebound(to: Int32.self, capacity: 48) { c in
                for i in 0..<16 { for k in 0..<3 { c[i * 3 + k] = Int32(chords[i][k]) } }
            }
        }
        return p
    }

    /// Würfelt ein Pattern. amount 0 = sparsam, 1 = dicht und wild.
    /// scale = Stufen der erkannten Tonart (Halbtöne), für Melody/Chords.
    mutating func randomize(amount: Double, scale: [Int], minor: Bool) {
        var rng = SystemRandomNumberGenerator()
        let density = 0.3 + 0.6 * amount
        for i in 0..<16 {
            let strong = i % 4 == 0
            let hit = strong ? Double.random(in: 0...1, using: &rng) < 0.85 : Double.random(in: 0...1, using: &rng) < density * 0.6
            pads[i] = hit ? Int.random(in: 0..<16, using: &rng) : -1
            vel[i] = strong ? Float.random(in: 0.8...1, using: &rng) : Float.random(in: 0.45...0.9, using: &rng)
            switch mode {
            case .rhythm:
                pitch[i] = Double.random(in: 0...1, using: &rng) < amount * 0.2 ? Float([-12, -5, 7, 12].randomElement()!) : 0
            case .melody:
                let deg = Int.random(in: 0..<7, using: &rng)
                let oct = Double.random(in: 0...1, using: &rng) < amount * 0.3 ? 12 : 0
                pitch[i] = Float(scale[deg] + oct - 12)
            case .chords:
                let deg = [0, 3, 4, 5, 0, 5, 3, 4][Int.random(in: 0..<8, using: &rng)]
                pitch[i] = Float(scale[deg] - 12)
                chords[i] = SamplerModel.triad(degree: deg, scale: scale)
                if i % 4 != 0 { pads[i] = Double.random(in: 0...1, using: &rng) < 0.25 ? pads[i] : -1 }
            }
        }
        if pads[0] < 0 { pads[0] = 0 }
    }

    /// Diatonischer Dreiklang auf einer Stufe, als Intervalle über dem Grundton.
    static func triad(degree: Int, scale: [Int]) -> [Int] {
        let root = scale[degree % 7]
        func at(_ k: Int) -> Int { scale[(degree + k) % 7] + ((degree + k) >= 7 ? 12 : 0) }
        return [0, at(2) - root, at(4) - root]
    }

    static let majorScale = [0, 2, 4, 5, 7, 9, 11]
    static let minorScale = [0, 2, 3, 5, 7, 8, 10]
}

// MARK: - Tonarten

enum KeyMath {
    static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    static func name(root: Int, minor: Bool) -> String { "\(names[((root % 12) + 12) % 12]) \(minor ? "min" : "maj")" }

    /// Kleinste Transposition (−6…+5 Halbtöne), um von einer Tonart in eine andere zu kommen.
    /// Bei unterschiedlichem Tongeschlecht wird die Parallele genommen (A min ↔ C maj).
    static func shift(fromRoot: Int, fromMinor: Bool, toRoot: Int, toMinor: Bool) -> Int {
        var target = toRoot
        if fromMinor != toMinor { target = fromMinor ? toRoot + 9 : toRoot + 3 }
        var d = ((target - fromRoot) % 12 + 12) % 12
        if d > 6 { d -= 12 }
        return d
    }
}

// MARK: - FX-Namen (Reihenfolge = tl_fx_randomize-Index)

enum FXSlot: Int, CaseIterable, Identifiable {
    case filter = 0, drive, chorus, phaser, delay, reverb
    var id: Int { rawValue }
    var title: String { ["FILTER", "DRIVE", "CHORUS", "PHASER", "DELAY", "REVERB"][rawValue] }
    var icon: String { ["line.3.horizontal.decrease", "flame.fill", "water.waves", "circle.dotted", "repeat", "sparkles"][rawValue] }
}
