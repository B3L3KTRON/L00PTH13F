// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "L00PTH13F",
    platforms: [.macOS(.v14)],
    targets: [
        // DSP-Kern in C: Tempo, Beat-Raster, Downbeat, Tonart, Loop-Schnitt
        .target(
            name: "TLCore",
            path: "Sources/TLCore"
        ),
        // Die Mac-App (SwiftUI + ScreenCaptureKit + AVAudioEngine)
        .executableTarget(
            name: "L00PTH13F",
            dependencies: ["TLCore"],
            path: "Sources/L00PTH13F"
        ),
    ]
)
