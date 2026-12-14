// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VoiceToMIDI",
    platforms: [.macOS(.v13)],
    targets: [
        // Pure Swift engine: pitch detection, note building, note-name parsing, MIDI file writing.
        .target(name: "VoiceMIDICore"),
        // The Mac app (SwiftUI + AVFoundation + Speech).
        .executableTarget(name: "VoiceToMIDI", dependencies: ["VoiceMIDICore"]),
        .testTarget(name: "VoiceMIDICoreTests", dependencies: ["VoiceMIDICore"]),
    ]
)
