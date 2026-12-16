import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

/// Eine Quelle, deren Ton abgegriffen werden kann.
struct SourceApp: Identifiable, Hashable {
    let id: String          // Bundle-ID
    let name: String
}

/// Greift Systemaudio pro App über ScreenCaptureKit ab (macOS 13+, läuft auf 14.1)
/// und schreibt es in den Retro-Buffer.
final class CaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let buffer: RetroBuffer
    var onStop: ((Error?) -> Void)?

    private var stream: SCStream?
    private let queue = DispatchQueue(label: "l00pth13f.capture", qos: .userInteractive)
    private var scratchL = [Float]()
    private var scratchR = [Float]()

    init(buffer: RetroBuffer) {
        self.buffer = buffer
    }

    var isRunning: Bool { stream != nil }

    /// Laufende Apps (fragt beim ersten Mal nach der Aufnahme-Erlaubnis).
    func availableApps() async throws -> [SourceApp] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let me = Bundle.main.bundleIdentifier ?? ""
        let apps = content.applications
            .filter { !$0.bundleIdentifier.isEmpty && $0.bundleIdentifier != me && !$0.applicationName.isEmpty }
            .map { SourceApp(id: $0.bundleIdentifier, name: $0.applicationName) }
        // Duplikate entfernen, Audio-typische Apps nach oben
        var seen = Set<String>()
        let unique = apps.filter { seen.insert($0.id).inserted }
        let favorites = ["com.google.Chrome", "com.apple.Safari", "org.mozilla.firefox", "com.spotify.client",
                         "com.apple.Music", "org.videolan.vlc", "com.brave.Browser", "company.thebrowser.Browser",
                         "com.microsoft.edgemac", "com.apple.QuickTimePlayerX", "com.soundcloud.desktop"]
        return unique.sorted { a, b in
            let fa = favorites.firstIndex(of: a.id) ?? Int.max
            let fb = favorites.firstIndex(of: b.id) ?? Int.max
            if fa != fb { return fa < fb }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// Startet die Aufnahme. `bundleID == nil` = alle Apps außer dieser.
    func start(bundleID: String?) async throws {
        await stop()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else { throw CaptureError.noDisplay }

        let filter: SCContentFilter
        if let id = bundleID {
            let match = content.applications.filter { $0.bundleIdentifier == id }
            guard !match.isEmpty else { throw CaptureError.appGone }
            filter = SCContentFilter(display: display, including: match, exceptingWindows: [])
        } else {
            let me = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
            filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
        }

        let cfg = SCStreamConfiguration()
        cfg.capturesAudio = true
        cfg.sampleRate = Int(buffer.sampleRate)
        cfg.channelCount = 2
        cfg.excludesCurrentProcessAudio = true
        // Video wird nicht gebraucht: winzig und selten
        cfg.width = 2
        cfg.height = 2
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 2)
        cfg.queueDepth = 3

        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        // Ohne Screen-Output loggt ScreenCaptureKit ständig "dropping frame"
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
    }

    func stop() async {
        guard let s = stream else { return }
        stream = nil
        try? await s.stopCapture()
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sb.isValid else { return }
        guard let fd = CMSampleBufferGetFormatDescription(sb),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else { return }
        let asbd = asbdPtr.pointee
        guard asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0, asbd.mBitsPerChannel == 32 else { return }

        var needed = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard needed > 0 else { return }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let ablPtr = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb, bufferListSizeNeededOut: nil, bufferListOut: ablPtr, bufferListSize: needed,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block)
        guard status == noErr else { return }

        let list = UnsafeMutableAudioBufferListPointer(ablPtr)
        let frames = CMSampleBufferGetNumSamples(sb)
        guard frames > 0, list.count > 0, let d0 = list[0].mData else { return }

        let nonInterleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        if nonInterleaved {
            let left = d0.assumingMemoryBound(to: Float.self)
            let right = (list.count > 1 ? list[1].mData : nil)?.assumingMemoryBound(to: Float.self) ?? left
            buffer.write(left: left, right: right, count: frames)
        } else {
            let ch = max(1, Int(asbd.mChannelsPerFrame))
            let src = d0.assumingMemoryBound(to: Float.self)
            if scratchL.count < frames {
                scratchL = [Float](repeating: 0, count: frames)
                scratchR = [Float](repeating: 0, count: frames)
            }
            for i in 0..<frames {
                scratchL[i] = src[i * ch]
                scratchR[i] = src[i * ch + (ch > 1 ? 1 : 0)]
            }
            scratchL.withUnsafeBufferPointer { lp in
                scratchR.withUnsafeBufferPointer { rp in
                    buffer.write(left: lp.baseAddress!, right: rp.baseAddress!, count: frames)
                }
            }
        }
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        self.stream = nil
        onStop?(error)
    }

    enum CaptureError: LocalizedError {
        case noDisplay, appGone
        var errorDescription: String? {
            switch self {
            case .noDisplay: return "Kein Bildschirm gefunden – ScreenCaptureKit braucht einen Display-Kontext."
            case .appGone: return "Die gewählte App läuft nicht mehr."
            }
        }
    }
}
