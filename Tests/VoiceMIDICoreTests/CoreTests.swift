import XCTest
@testable import VoiceMIDICore

final class CoreTests: XCTestCase {
    func sine(_ f: Double, _ seconds: Double, sr: Double = 48_000, amp: Float = 0.5) -> [Float] {
        (0..<Int(seconds * sr)).map { amp * Float(sin(2 * Double.pi * f * Double($0) / sr)) }
    }

    func silence(_ seconds: Double, sr: Double = 48_000) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * sr))
    }

    // MARK: Pitch detection

    func testYINFindsPitch() {
        for f in [110.0, 220.0, 261.63, 440.0, 660.0] {
            let track = PitchDetector().analyze(samples: sine(f, 0.3), sampleRate: 48_000)
            let voiced = track.frames.compactMap(\.frequency)
            XCTAssertFalse(voiced.isEmpty, "no pitch found for \(f)")
            let median = voiced.sorted()[voiced.count / 2]
            XCTAssertEqual(median, f, accuracy: f * 0.01, "wrong pitch for \(f)")
        }
    }

    func testSilenceHasNoPitch() {
        let track = PitchDetector().analyze(samples: silence(0.3), sampleRate: 44_100)
        XCTAssertTrue(track.frames.allSatisfy { $0.frequency == nil })
    }

    // MARK: Humming → notes

    func testHummedMelodyBecomesNotes() {
        var s: [Float] = []
        s += silence(0.2)
        s += sine(261.63, 0.4) // C4
        s += silence(0.1)
        s += sine(329.63, 0.4) // E4
        s += sine(392.00, 0.4) // G4
        s += silence(0.2)
        let track = PitchDetector().analyze(samples: s, sampleRate: 48_000)
        var settings = HumSettings()
        settings.quantize = .eighth
        let notes = NoteBuilder.notes(from: track, settings: settings)
        XCTAssertEqual(notes.map(\.pitch), [60, 64, 67])
        XCTAssertEqual(notes.first?.startBeat, 0)
        for (a, b) in zip(notes, notes.dropFirst()) {
            XCTAssertLessThanOrEqual(a.endBeat, b.startBeat + 1e-9)
        }
    }

    func testOctaveShift() {
        let track = PitchDetector().analyze(samples: sine(220, 0.5), sampleRate: 48_000)
        var settings = HumSettings()
        settings.octaveShift = 1
        XCTAssertEqual(NoteBuilder.notes(from: track, settings: settings).map(\.pitch), [69])
    }

    func testKeySnap() {
        XCTAssertEqual(MusicalKey(root: 0, scale: .major).snap(61.4), 62)
        XCTAssertEqual(MusicalKey(root: 0, scale: .major).snap(60.2), 60)
        XCTAssertEqual(MusicalKey().snap(61.4), 61)
        XCTAssertEqual(MusicalKey(root: 9, scale: .minorPentatonic).snap(70.9), 72)
    }

    func testQuantize() {
        let notes = [MIDINote(pitch: 60, startBeat: 0.1, lengthBeats: 0.8), MIDINote(pitch: 62, startBeat: 1.05, lengthBeats: 0.3)]
        let q = NoteBuilder.quantizeAndClean(notes, grid: 0.5)
        XCTAssertEqual(q.map(\.startBeat), [0, 1])
        XCTAssertEqual(q.map(\.lengthBeats), [1, 0.5])
    }

    // MARK: Spoken note names

    func words(_ s: String) -> [SpokenWord] {
        s.split(separator: " ").enumerated().map { SpokenWord(text: String($1), time: Double($0)) }
    }

    func testParserBasics() {
        let ev = NoteNameParser.parse(words("see sharp E flat g rest do re mi")).map(\.event)
        XCTAssertEqual(ev, [.note(61), .note(63), .note(67), .rest, .note(60), .note(62), .note(64)])
    }

    func testParserOctaves() {
        let ev = NoteNameParser.parse(words("C#5 bb a 3 up c high d")).map(\.event)
        XCTAssertEqual(ev, [.note(73), .note(82), .note(57), .note(60), .note(74)])
    }

    func testParserPunctuationAndSymbols() {
        let ev = NoteNameParser.parse(words("C, D. E-flat F♯")).map(\.event)
        XCTAssertEqual(ev, [.note(60), .note(62), .note(63), .note(66)])
    }

    func testEvenSteps() {
        let ev = NoteNameParser.parse(words("c d hold rest e"))
        var s = SaySettings()
        s.stepBeats = 1
        let notes = SpeechNoteBuilder.notes(from: ev, settings: s)
        XCTAssertEqual(notes.map(\.pitch), [60, 62, 64])
        XCTAssertEqual(notes.map(\.startBeat), [0, 1, 4])
        XCTAssertEqual(notes.map(\.lengthBeats), [1, 2, 1])
    }

    func testAsSpokenTiming() {
        // one word per second at 60 bpm = one beat each
        let ev = NoteNameParser.parse(words("c d e"))
        var s = SaySettings()
        s.timing = .asSpoken
        s.bpm = 60
        s.quantize = .quarter
        let notes = SpeechNoteBuilder.notes(from: ev, settings: s)
        XCTAssertEqual(notes.map(\.startBeat), [0, 1, 2])
    }

    // MARK: MIDI file

    func testVLQ() {
        XCTAssertEqual(MIDIFileWriter.vlq(0), [0x00])
        XCTAssertEqual(MIDIFileWriter.vlq(127), [0x7F])
        XCTAssertEqual(MIDIFileWriter.vlq(128), [0x81, 0x00])
        XCTAssertEqual(MIDIFileWriter.vlq(480), [0x83, 0x60])
        XCTAssertEqual(MIDIFileWriter.vlq(0x0FFFFFFF), [0xFF, 0xFF, 0xFF, 0x7F])
    }

    func testMIDIFileRoundTrip() {
        let notes = [
            MIDINote(pitch: 60, startBeat: 0, lengthBeats: 1, velocity: 90),
            MIDINote(pitch: 64, startBeat: 1, lengthBeats: 0.5),
            MIDINote(pitch: 67, startBeat: 1.5, lengthBeats: 2),
        ]
        let bytes = [UInt8](MIDIFileWriter.data(for: notes, bpm: 100))
        XCTAssertEqual(Array(bytes[0..<4]), Array("MThd".utf8))
        XCTAssertEqual(Array(bytes[8..<14]), [0, 0, 0, 1, 0x01, 0xE0])
        XCTAssertEqual(Array(bytes[14..<18]), Array("MTrk".utf8))
        let length = Int(bytes[18]) << 24 | Int(bytes[19]) << 16 | Int(bytes[20]) << 8 | Int(bytes[21])
        XCTAssertEqual(length, bytes.count - 22)

        // Walk the track and collect note-ons with their absolute tick.
        var i = 22
        var tick = 0
        var ons: [(tick: Int, pitch: Int)] = []
        var tempo = 0
        var sawEnd = false
        while i < bytes.count {
            var delta = 0
            while true {
                let b = bytes[i]; i += 1
                delta = (delta << 7) | Int(b & 0x7F)
                if b & 0x80 == 0 { break }
            }
            tick += delta
            let status = bytes[i]; i += 1
            if status == 0xFF {
                let type = bytes[i]; i += 1
                let len = Int(bytes[i]); i += 1
                if type == 0x51 { tempo = Int(bytes[i]) << 16 | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) }
                if type == 0x2F { sawEnd = true }
                i += len
            } else if status & 0xF0 == 0xC0 {
                i += 1
            } else {
                if status & 0xF0 == 0x90 { ons.append((tick, Int(bytes[i]))) }
                i += 2
            }
        }
        XCTAssertTrue(sawEnd)
        XCTAssertEqual(tempo, 600_000)
        XCTAssertEqual(ons.map(\.pitch), [60, 64, 67])
        XCTAssertEqual(ons.map(\.tick), [0, 480, 720])
    }
}
