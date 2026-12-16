import AVFoundation
import Foundation

/// Ein gespeicherter Loop.
struct LibraryItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var file: String
    var name: String
    var source: String
    var bpm: Double
    var key: String
    var bars: Int
    var stem: String
    var tags: [String]
    var created: Date
}

/// Loop-Bibliothek in ~/Music/L00P TH13F – WAV-Dateien + index.json.
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [LibraryItem] = []
    @Published var query = ""
    @Published private(set) var playingID: UUID?

    let folder: URL
    private var preview: AVAudioPlayer?

    init() {
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music")
        folder = music.appendingPathComponent("L00P TH13F", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        load()
    }

    var filtered: [LibraryItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { i in
            [i.name, i.source, i.key, i.stem, String(Int(i.bpm.rounded()))].contains { $0.lowercased().contains(q) }
                || i.tags.contains { $0.lowercased().contains(q) }
        }
    }

    func url(_ item: LibraryItem) -> URL { folder.appendingPathComponent(item.file) }

    /// Speichert einen fertigen Loop (bereits gerendert).
    @discardableResult
    func add(_ clip: AudioClip, name: String, source: String, bpm: Double, key: String, bars: Int, stem: String) throws -> LibraryItem {
        var file = name + ".wav"
        var k = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path) {
            file = "\(name)_\(k).wav"; k += 1
        }
        try Exporter.writeWAV(clip, to: folder.appendingPathComponent(file))
        let item = LibraryItem(file: file, name: (file as NSString).deletingPathExtension, source: source, bpm: bpm,
                               key: key, bars: bars, stem: stem, tags: [], created: Date())
        items.insert(item, at: 0)
        save()
        return item
    }

    func setTags(_ id: UUID, _ text: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].tags = text.split(whereSeparator: { $0 == "," || $0 == " " }).map { String($0) }.filter { !$0.isEmpty }
        save()
    }

    func remove(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        if playingID == id { stopPreview() }
        try? FileManager.default.trashItem(at: url(items[i]), resultingItemURL: nil)   // in den Papierkorb, nicht endgültig
        items.remove(at: i)
        save()
    }

    func togglePreview(_ item: LibraryItem) {
        if playingID == item.id { stopPreview(); return }
        stopPreview()
        guard let p = try? AVAudioPlayer(contentsOf: url(item)) else { return }
        p.numberOfLoops = -1
        p.play()
        preview = p
        playingID = item.id
    }

    func stopPreview() {
        preview?.stop()
        preview = nil
        playingID = nil
    }

    private var indexURL: URL { folder.appendingPathComponent("index.json") }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let list = try? dec.decode([LibraryItem].self, from: data) {
            items = list.filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.file).path) }
        }
    }

    private func save() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
        if let data = try? enc.encode(items) { try? data.write(to: indexURL, options: .atomic) }
    }
}
