// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "L00PTH13F",
    platforms: [.macOS(.v14)],
    targets: [
        // DSP-Kern in C: Analyse, Loop-Schnitt, Echtzeit-Engine (Slicer/Stutter/Sampler/FX),
        // MIDI-Export, Stem-Trennung
        .target(
            name: "TLCore",
            path: "Sources/TLCore"
        ),
        // Ableton Link 4.1.1 (GPLv2+) mit schmaler C-Schnittstelle
        .target(
            name: "LinkC",
            path: "Sources/LinkC",
            exclude: ["vendor/link/LICENSE.md", "vendor/asio/LICENSE_1_0.txt", "vendor/README.md"],
            cxxSettings: [
                .headerSearchPath("vendor/link/include"),
                .headerSearchPath("vendor/asio/include"),
                .headerSearchPath("vendor/abl_link"),
                .define("LINK_PLATFORM_MACOSX", to: "1"),
                .define("LINK_PLATFORM_UNIX", to: "1"),
                .define("ASIO_STANDALONE", to: "1"),
                .define("ASIO_NO_TYPEID", to: "1"),
                .define("ASIO_VERSION_NAMESPACE", to: "link_asio_1_38_2"),
            ]
        ),
        // KI-Stems: demucs.cpp (HTDemucs v4, MIT) + Eigen 3.4 (MPL2), BLAS über Accelerate
        .target(
            name: "DemucsC",
            path: "Sources/DemucsC",
            exclude: ["vendor", "demucs/LICENSE.txt"],
            cxxSettings: [
                .headerSearchPath("vendor/eigen"),
                .headerSearchPath("demucs"),
                .define("NDEBUG"),
                .define("EIGEN_USE_BLAS"),
                .unsafeFlags(["-O3"]),
            ],
            linkerSettings: [.linkedFramework("Accelerate")]
        ),
        // Die Mac-App (SwiftUI + ScreenCaptureKit + AVAudioEngine + CoreMIDI)
        .executableTarget(
            name: "L00PTH13F",
            dependencies: ["TLCore", "LinkC", "DemucsC"],
            path: "Sources/L00PTH13F"
        ),
    ],
    cxxLanguageStandard: .cxx17
)
