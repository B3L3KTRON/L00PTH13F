import Foundation
import LinkC

/// Ableton Link: Tempo und Takt mit anderen Apps im Netzwerk teilen.
final class LinkSession: @unchecked Sendable {
    private let ptr: OpaquePointer
    /// Länge des Loops in Schlägen (wird vom Audio-Thread gelesen)
    var loopBeats: Double = 8
    /// Tempo des Loop-Materials vor dem Warp
    var sourceBPM: Double = 120

    init() { ptr = tl_link_new(120)! }
    deinit { tl_link_free(ptr) }

    func setEnabled(_ on: Bool) { tl_link_enable(ptr, on ? 1 : 0) }
    var peers: Int { Int(tl_link_peers(ptr)) }
    var tempo: Double { tl_link_tempo(ptr) }
    func setTempo(_ bpm: Double) { tl_link_set_tempo(ptr, bpm) }

    /// Audio-Thread: Soll-Position im Loop (Samples) oder -1.
    func loopPosition(hostTime: UInt64, loopLength: Int, loopBeats _: Double) -> Int {
        Int(tl_link_loop_position(ptr, hostTime, loopLength, loopBeats, sourceBPM, AudioClip.workingRate))
    }
}
