import AVFoundation
import Foundation

enum Exporter {
    /// Schreibt den Loop als 24-bit-WAV.
    static func writeWAV(_ clip: AudioClip, to url: URL) throws {
        guard let buf = clip.pcmBuffer() else { throw ExportError.empty }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: clip.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        try? FileManager.default.removeItem(at: url)
        // Datei wird beim Verlassen des Scopes geschlossen
        let file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buf)
    }

    /// Dateiname mit allem, was das DAW braucht: z. B. "L00PTH13F_121bpm_Amin_2bars_Chrome.wav"
    static func fileName(bpm: Double, key: String, bars: Int, source: String) -> String {
        let b = bpm.rounded() == bpm ? String(Int(bpm)) : String(format: "%.1f", bpm)
        let k = key.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "#", with: "s")
        let s = source.components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        return "L00PTH13F_\(b)bpm_\(k)_\(bars)bars\(s.isEmpty ? "" : "_" + s).wav"
    }

    /// Ablageort für Drag & Drop (bleibt bis zum Neustart erhalten).
    static var dragFolder: URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("L00PTH13F", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    enum ExportError: LocalizedError {
        case empty
        var errorDescription: String? { "Kein Loop zum Exportieren." }
    }
}
