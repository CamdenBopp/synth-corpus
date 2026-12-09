// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Synth",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "SynthDSP", targets: ["SynthDSP"]),
        .library(name: "SynthText", targets: ["SynthText"]),
        .library(name: "SynthAlign", targets: ["SynthAlign"]),
        .library(name: "SynthVoice", targets: ["SynthVoice"]),
    ],
    targets: [
        .target(name: "SynthDSP"),
        .target(name: "SynthText"),
        .target(name: "SynthAlign", dependencies: ["SynthDSP", "SynthText"]),
        .target(name: "SynthVoice", dependencies: ["SynthDSP", "SynthText"]),
        .executableTarget(name: "voicebuild", dependencies: ["SynthDSP", "SynthText", "SynthAlign", "SynthVoice"]),
        .testTarget(name: "SynthDSPTests", dependencies: ["SynthDSP"]),
        .testTarget(name: "SynthTextTests", dependencies: ["SynthText"]),
        .testTarget(name: "SynthAlignTests", dependencies: ["SynthAlign", "SynthDSP", "SynthText"]),
        .testTarget(name: "SynthVoiceTests", dependencies: ["SynthVoice", "SynthDSP", "SynthText"]),
    ]
)
