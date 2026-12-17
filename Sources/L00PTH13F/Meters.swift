import Foundation

/// Schnell wechselnde Anzeigewerte, getrennt von der Session: so zeichnen 30-mal
/// pro Sekunde nur die kleinen Anzeigen neu, nicht das ganze Fenster.
@MainActor
final class Meters: ObservableObject {
    @Published var level: Float = 0
    @Published var bufferSeconds: Double = 0
    @Published var recordedSeconds: Double = 0     // seit ACTIVE bzw. seit dem Leeren
}

@MainActor
final class PlayheadState: ObservableObject {
    @Published var position: Double = 0            // 0…1 im Loop
}

@MainActor
final class StepState: ObservableObject {
    @Published var slice = -1
    @Published var step = -1
}
