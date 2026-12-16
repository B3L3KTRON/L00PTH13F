import CryptoKit
import DemucsC
import Foundation

/// KI-Stems mit HTDemucs v4 (demucs.cpp): Modell-Download, Prüfung, Laden, Trennen.
@MainActor
final class DemucsModel: ObservableObject {
    enum State: Equatable {
        case missing
        case downloading(Double)
        case verifying
        case ready
        case failed(String)
    }

    static let fileName = "ggml-model-htdemucs-4s-f16.bin"
    static let base = "https://github.com/B3L3KTRON/L00PTH13F/releases/download/models/"
    static let approxMB = 84

    @Published private(set) var state: State = .missing
    var onReady: (() -> Void)?

    let folder: URL
    var modelURL: URL { folder.appendingPathComponent(Self.fileName) }
    private var downloader: Downloader?
    private var session: URLSession?

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        folder = support.appendingPathComponent("L00PTH13F", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: modelURL.path) { state = .ready }
    }

    var isReady: Bool { state == .ready }

    /// Lädt Modell + Prüfsumme aus dem Release "models" und prüft SHA-256.
    func download() {
        if case .downloading = state { return }
        state = .downloading(0)
        Task {
            do {
                // 1) Prüfsumme (klein)
                let shaURL = URL(string: Self.base + Self.fileName + ".sha256")!
                let (shaData, shaResp) = try await URLSession.shared.data(from: shaURL)
                guard (shaResp as? HTTPURLResponse)?.statusCode == 200,
                      let expected = String(data: shaData, encoding: .utf8)?.split(separator: " ").first.map(String.init),
                      expected.count == 64 else { throw DLError.noChecksum }
                // 2) Modell mit Fortschritt
                let tmp = try await downloadModel()
                state = .verifying
                let actual = try await Task.detached(priority: .userInitiated) { try Self.sha256(of: tmp) }.value
                guard actual == expected.lowercased() else {
                    try? FileManager.default.removeItem(at: tmp)
                    throw DLError.checksum
                }
                try? FileManager.default.removeItem(at: modelURL)
                try FileManager.default.moveItem(at: tmp, to: modelURL)
                state = .ready
                onReady?()
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    private func downloadModel() async throws -> URL {
        let dest = folder.appendingPathComponent(Self.fileName + ".part")
        return try await withCheckedThrowingContinuation { cont in
            let d = Downloader(dest: dest,
                               onProgress: { @Sendable [weak self] p in Task { @MainActor in self?.state = .downloading(p) } },
                               onDone: { @Sendable result in cont.resume(with: result) })
            let s = URLSession(configuration: .default, delegate: d, delegateQueue: nil)
            downloader = d
            session = s
            s.downloadTask(with: URL(string: Self.base + Self.fileName)!).resume()
        }
    }

    nonisolated static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func remove() {
        try? FileManager.default.removeItem(at: modelURL)
        DemucsEngine.shared.unload()
        state = .missing
    }

    enum DLError: LocalizedError {
        case noChecksum, checksum, http(Int)
        var errorDescription: String? {
            switch self {
            case .noChecksum: return "Prüfsumme nicht erreichbar – ist das Modell schon im Release?"
            case .checksum: return "Prüfsumme stimmt nicht – Download verworfen."
            case .http(let c): return "Download fehlgeschlagen (HTTP \(c))."
            }
        }
    }
}

/// URLSession-Delegate mit Fortschritt; verschiebt die Datei, bevor sie gelöscht wird.
private final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let dest: URL
    let onProgress: (Double) -> Void
    let onDone: (Result<URL, Error>) -> Void
    private var finished = false

    init(dest: URL, onProgress: @escaping (Double) -> Void, onDone: @escaping (Result<URL, Error>) -> Void) {
        self.dest = dest; self.onProgress = onProgress; self.onDone = onDone
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard !finished else { return }
        finished = true
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { onDone(.failure(DemucsModel.DLError.http(code))); return }
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            onDone(.success(dest))
        } catch { onDone(.failure(error)) }
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, !finished else { return }
        finished = true
        onDone(.failure(error))
        session.finishTasksAndInvalidate()
    }
}

/// Hält das geladene Modell (thread-sicher, einmal laden).
final class DemucsEngine: @unchecked Sendable {
    static let shared = DemucsEngine()
    private var handle: OpaquePointer?
    private var loadedPath: String?
    private let lock = NSLock()

    func model(at url: URL) -> OpaquePointer? {
        lock.lock(); defer { lock.unlock() }
        if let h = handle, loadedPath == url.path { return h }
        if let h = handle { tl_demucs_free(h); handle = nil }
        handle = url.path.withCString { tl_demucs_load($0) }
        loadedPath = handle == nil ? nil : url.path
        return handle
    }

    func unload() {
        lock.lock(); defer { lock.unlock() }
        if let h = handle { tl_demucs_free(h) }
        handle = nil; loadedPath = nil
    }

    private final class ProgressBox { let f: (Double) -> Void; init(_ f: @escaping (Double) -> Void) { self.f = f } }

    /// Trennt einen Clip in [Drums, Bass, Vocals, Other] (gleiche Länge und Rate wie der Clip).
    func split(_ clip: AudioClip, modelURL: URL, progress: @escaping (Double) -> Void) -> [AudioClip]? {
        guard let m = model(at: modelURL) else { return nil }
        progress(0.01)
        guard let c44 = clip.resampled(to: Double(TL_DEMUCS_SAMPLE_RATE)) else { return nil }
        let n = c44.count
        guard n > 0 else { return nil }
        let bufs = (0..<8).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: n) }
        defer { bufs.forEach { $0.deallocate() } }
        let ptrs: [UnsafeMutablePointer<Float>?] = bufs
        let box = Unmanaged.passRetained(ProgressBox { progress(0.03 + 0.92 * $0) })
        defer { box.release() }
        let threads = Int32(min(12, max(1, ProcessInfo.processInfo.activeProcessorCount - 2)))
        // Mehrere Trennungen gleichzeitig vermeiden (Speicher/CPU)
        lock.lock()
        let rc = c44.l.withUnsafeBufferPointer { lp in
            c44.r.withUnsafeBufferPointer { rp in
                ptrs.withUnsafeBufferPointer { pp in
                    tl_demucs_separate(m, lp.baseAddress, rp.baseAddress, Int32(n), threads, pp.baseAddress,
                                       { f, ctx in
                                           guard let ctx else { return }
                                           Unmanaged<ProgressBox>.fromOpaque(ctx).takeUnretainedValue().f(f)
                                       }, box.toOpaque())
                }
            }
        }
        lock.unlock()
        guard rc == 0 else { return nil }
        // Demucs: 0 Drums, 1 Bass, 2 Other, 3 Vocals  ->  App: Drums, Bass, Vocals, Other
        let order = [0, 1, 3, 2]
        var result: [AudioClip] = []
        for s in order {
            let st = AudioClip(l: Array(UnsafeBufferPointer(start: bufs[2 * s], count: n)),
                               r: Array(UnsafeBufferPointer(start: bufs[2 * s + 1], count: n)),
                               sampleRate: Double(TL_DEMUCS_SAMPLE_RATE))
            guard let back = st.resampled(to: clip.sampleRate) else { return nil }
            result.append(back.fitted(to: clip.count))
        }
        progress(1)
        return result
    }
}
