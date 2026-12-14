import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VoiceMIDICore

enum InputMode: String, CaseIterable, Identifiable {
    case hum, say
    var id: String { rawValue }
    var title: String { self == .hum ? "Hum it" : "Say it" }
}

enum NoteLength: Double, CaseIterable, Identifiable {
    case half = 2, quarter = 1, eighth = 0.5, sixteenth = 0.25
    var id: Double { rawValue }
    var title: String {
        switch self {
        case .half: return "1/2"
        case .quarter: return "1/4"
        case .eighth: return "1/8"
        case .sixteenth: return "1/16"
        }
    }
}

struct Instrument: Identifiable, Hashable {
    let name: String
    let program: Int
    var id: Int { program }

    static let all = [
        Instrument(name: "Piano", program: 0),
        Instrument(name: "Electric piano", program: 4),
        Instrument(name: "Vibraphone", program: 11),
        Instrument(name: "Organ", program: 16),
        Instrument(name: "Bass", program: 33),
        Instrument(name: "Strings", program: 48),
        Instrument(name: "Synth lead", program: 80),
        Instrument(name: "Synth pad", program: 88),
    ]
}

@MainActor
final class AppModel: ObservableObject {
    @Published var mode: InputMode = .hum
    @Published private(set) var isRecording = false
    @Published private(set) var isAnalysing = false
    @Published private(set) var level: Float = 0
    @Published private(set) var transcript = ""
    @Published var errorMessage: String?

    // Takes (kept per mode, so you can flip between them)
    @Published private(set) var pitchTrack: PitchTrack?
    @Published private(set) var spokenEvents: [TimedSpokenEvent] = []
    @Published private(set) var takeNumber = 0

    // Settings
    @Published var bpm: Double = 120
    @Published var keyRoot = 0
    @Published var scale: Scale = .chromatic
    @Published var quantize: Quantize = .sixteenth
    @Published var octaveShift = 0
    @Published var sensitivity = 0.5
    @Published var sayTiming: SpeechTiming = .even
    @Published var sayLength: NoteLength = .quarter
    @Published var instrument = 0

    let player = MIDIPlayer()
    private let recorder = Recorder()
    private var speech: SpeechListener?

    var notes: [MIDINote] {
        switch mode {
        case .hum:
            guard let track = pitchTrack else { return [] }
            var s = HumSettings()
            s.bpm = bpm
            s.key = MusicalKey(root: keyRoot, scale: scale)
            s.quantize = quantize
            s.octaveShift = octaveShift
            s.sensitivity = sensitivity
            return NoteBuilder.notes(from: track, settings: s)
        case .say:
            var s = SaySettings()
            s.bpm = bpm
            s.timing = sayTiming
            s.stepBeats = sayLength.rawValue
            s.quantize = quantize
            s.octaveShift = octaveShift
            return SpeechNoteBuilder.notes(from: spokenEvents, settings: s)
        }
    }

    func midiData(for notes: [MIDINote]) -> Data {
        MIDIFileWriter.data(for: notes, bpm: bpm, program: instrument, trackName: "Voice to MIDI \(mode == .hum ? "hum" : "spoken")")
    }

    var fileName: String {
        "\(mode == .hum ? "Hum" : "Spoken") take \(max(takeNumber, 1)) \(Int(bpm.rounded())) bpm.mid"
    }

    // MARK: Recording

    func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            Task { await startRecording() }
        }
    }

    private func startRecording() async {
        player.stop()
        errorMessage = nil
        guard await Permissions.microphone() else {
            errorMessage = "Microphone access is off. Turn it on in System Settings → Privacy & Security → Microphone."
            return
        }
        if mode == .say {
            guard await Permissions.speech() else {
                errorMessage = "Speech recognition is off. Turn it on in System Settings → Privacy & Security → Speech Recognition."
                return
            }
        }
        transcript = ""
        do {
            if mode == .say {
                let listener = SpeechListener()
                listener.onText = { [weak self] text in self?.transcript = text }
                try listener.start()
                speech = listener
                recorder.speechListener = listener
            } else {
                speech = nil
                recorder.speechListener = nil
            }
            recorder.onLevel = { [weak self] value in self?.level = value }
            try recorder.start()
            isRecording = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func stopRecording() {
        let samples = recorder.stop()
        let sampleRate = recorder.sampleRate
        isRecording = false
        level = 0
        takeNumber += 1
        isAnalysing = true

        if mode == .say, let listener = speech {
            Task {
                await listener.stop()
                self.spokenEvents = NoteNameParser.parse(listener.words)
                self.isAnalysing = false
                self.speech = nil
                if self.spokenEvents.isEmpty {
                    self.errorMessage = "I didn't catch any note names. Try saying them clearly with a little gap, like “C… E… G”."
                }
            }
        } else {
            Task.detached(priority: .userInitiated) {
                let track = PitchDetector().analyze(samples: samples, sampleRate: sampleRate)
                await MainActor.run {
                    self.pitchTrack = track
                    self.isAnalysing = false
                    if self.notes.isEmpty {
                        self.errorMessage = "No clear notes found. Try humming a bit louder, or turn Sensitivity up."
                    }
                }
            }
        }
    }

    func clear() {
        player.stop()
        if mode == .hum { pitchTrack = nil } else { spokenEvents = []; transcript = "" }
        errorMessage = nil
    }

    // MARK: Output

    func togglePlayback() {
        if player.isPlaying {
            player.stop()
        } else {
            let n = notes
            guard !n.isEmpty else { return }
            player.play(data: midiData(for: n), program: instrument)
        }
    }

    func save() {
        let n = notes
        guard !n.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.midi]
        panel.nameFieldStringValue = fileName
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try midiData(for: n).write(to: url)
            } catch {
                errorMessage = "Couldn't save: \(error.localizedDescription)"
            }
        }
    }

    /// Writes the current clip to a temporary file so it can be dragged into a DAW.
    func writeTempFile() -> URL? {
        let n = notes
        guard !n.isEmpty else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceToMIDI", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName)
        do {
            try midiData(for: n).write(to: url)
            return url
        } catch {
            return nil
        }
    }
}
