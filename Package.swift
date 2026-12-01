// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SoriDAW",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DAWCore", targets: ["DAWCore"]),
        .library(name: "DAWAudio", targets: ["DAWAudio"]),
        .library(name: "DAWUI", targets: ["DAWUI"]),
        .executable(name: "SoriDAW", targets: ["SoriDAW"]),
    ],
    targets: [
        // Pure Swift models + contracts. No AVFoundation, no SwiftUI.
        .target(name: "DAWCore"),
        // AVAudioEngine implementation of the contracts in DAWCore.
        .target(name: "DAWAudio", dependencies: ["DAWCore"]),
        // SwiftUI views. Talks to audio ONLY through DAWCore protocols.
        .target(name: "DAWUI", dependencies: ["DAWCore"]),
        // App entry point: wires DAWAudio into DAWUI.
        .executableTarget(name: "SoriDAW", dependencies: ["DAWCore", "DAWAudio", "DAWUI"]),
        .testTarget(name: "DAWCoreTests", dependencies: ["DAWCore"]),
        .testTarget(name: "DAWAudioTests", dependencies: ["DAWAudio"]),
        .testTarget(name: "DAWUITests", dependencies: ["DAWUI", "DAWCore"]),
        .testTarget(name: "SoriDAWTests", dependencies: ["SoriDAW", "DAWCore", "DAWAudio"]),
    ]
)
