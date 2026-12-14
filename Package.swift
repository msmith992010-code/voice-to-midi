// swift-tools-version:5.9
import PackageDescription

var targets: [Target] = [
    // Pure Swift engine: pitch detection, note building, note-name parsing, MIDI file writing.
    .target(name: "VoiceMIDICore"),
    .testTarget(name: "VoiceMIDICoreTests", dependencies: ["VoiceMIDICore"]),
]

#if os(macOS)
// The Mac app (SwiftUI + AVFoundation + Speech). Only built on a Mac.
targets.append(.executableTarget(name: "VoiceToMIDI", dependencies: ["VoiceMIDICore"]))
#endif

let package = Package(
    name: "VoiceToMIDI",
    platforms: [.macOS(.v13)],
    targets: targets
)
