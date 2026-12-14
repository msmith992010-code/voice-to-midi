import Foundation

public struct SpokenWord: Equatable {
    public var text: String
    /// Seconds from the start of the recording.
    public var time: Double

    public init(text: String, time: Double) {
        self.text = text
        self.time = time
    }
}

public enum SpokenEvent: Equatable {
    case note(Int)
    case rest
}

public struct TimedSpokenEvent: Equatable {
    public var event: SpokenEvent
    public var time: Double
    /// Extra steps added by saying "hold" / "long" after the note.
    public var holds: Int

    public init(event: SpokenEvent, time: Double, holds: Int = 0) {
        self.event = event
        self.time = time
        self.holds = holds
    }
}

/// Understands spoken note names: "C sharp", "E flat", "G 5", "do re mi", "rest", "hold", "up", "down", "high", "low".
public enum NoteNameParser {
    // Letter names plus the ways speech recognition tends to spell them, and fixed-do solfège.
    static let names: [String: Int] = [
        "c": 0, "see": 0, "sea": 0, "cee": 0,
        "d": 2, "dee": 2, "de": 2,
        "e": 4, "ee": 4,
        "f": 5, "eff": 5, "ef": 5,
        "g": 7, "gee": 7, "jee": 7,
        "a": 9, "ay": 9, "eh": 9,
        "b": 11, "be": 11, "bee": 11,
        "do": 0, "doh": 0, "doe": 0, "dough": 0,
        "re": 2, "ray": 2,
        "mi": 4, "me": 4, "mee": 4,
        "fa": 5, "far": 5, "fah": 5,
        "sol": 7, "so": 7, "soh": 7, "sew": 7, "sow": 7,
        "la": 9, "lah": 9,
        "ti": 11, "te": 11, "tea": 11, "tee": 11, "si": 11,
    ]

    static let letterValues: [Character: Int] = ["c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11]
    static let numberWords: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
    ]

    public static func parse(_ words: [SpokenWord], defaultOctave: Int = 4) -> [TimedSpokenEvent] {
        let tokens = words.flatMap { w in tokenize(w.text).map { SpokenWord(text: $0, time: w.time) } }
        var out: [TimedSpokenEvent] = []
        var octave = defaultOctave
        var pendingShift = 0
        var i = 0

        while i < tokens.count {
            let t = tokens[i].text
            let time = tokens[i].time

            switch t {
            case "rest", "pause", "gap", "space", "silence":
                out.append(TimedSpokenEvent(event: .rest, time: time))
                i += 1
                continue
            case "hold", "long", "longer", "extend":
                if !out.isEmpty { out[out.count - 1].holds += 1 }
                i += 1
                continue
            case "up", "higher":
                octave = min(8, octave + 1)
                i += 1
                continue
            case "down", "lower":
                octave = max(0, octave - 1)
                i += 1
                continue
            case "high":
                pendingShift = 1
                i += 1
                continue
            case "low":
                pendingShift = -1
                i += 1
                continue
            default:
                break
            }

            var pitchClass: Int?
            var explicitOctave: Int?
            if let compact = parseCompact(t) {
                pitchClass = compact.pitchClass
                explicitOctave = compact.octave
            } else if let v = names[t] {
                pitchClass = v
            }
            guard var pc = pitchClass else {
                i += 1
                continue
            }

            var j = i + 1
            if j < tokens.count {
                switch tokens[j].text {
                case "sharp", "sharps", "#", "♯":
                    pc += 1
                    j += 1
                case "flat", "flats", "♭":
                    pc -= 1
                    j += 1
                case "natural":
                    j += 1
                default:
                    break
                }
            }
            if explicitOctave == nil, j < tokens.count, let o = number(tokens[j].text) {
                explicitOctave = o
                j += 1
            }
            if let o = explicitOctave { octave = o }

            let midi = (octave + 1 + pendingShift) * 12 + pc
            pendingShift = 0
            if (0...127).contains(midi) {
                out.append(TimedSpokenEvent(event: .note(midi), time: time))
            }
            i = j
        }
        return out
    }

    static func tokenize(_ s: String) -> [String] {
        var cleaned = ""
        for ch in s.lowercased() {
            if ch.isLetter || ch.isNumber || ch == "#" || ch == "♯" || ch == "♭" {
                cleaned.append(ch)
            } else {
                cleaned.append(" ")
            }
        }
        return cleaned.split(separator: " ").map(String.init)
    }

    /// "c#4", "eb", "bb3", "f♯" → pitch class and optional octave.
    static func parseCompact(_ w: String) -> (pitchClass: Int, octave: Int?)? {
        let chars = Array(w)
        guard let first = chars.first, let base = letterValues[first] else { return nil }
        var pc = base
        var i = 1
        if i < chars.count {
            if chars[i] == "#" || chars[i] == "♯" {
                pc += 1
                i += 1
            } else if chars[i] == "b" || chars[i] == "♭" {
                pc -= 1
                i += 1
            }
        }
        var octave: Int?
        if i < chars.count {
            guard let o = Int(String(chars[i...])), (0...9).contains(o) else { return nil }
            octave = o
            i = chars.count
        }
        guard i == chars.count else { return nil }
        return (pc, octave)
    }

    static func number(_ t: String) -> Int? {
        if let n = Int(t), (0...8).contains(n) { return n }
        return numberWords[t]
    }
}

public enum SpeechTiming: String, CaseIterable, Identifiable {
    case even, asSpoken

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .even: return "Even steps"
        case .asSpoken: return "As spoken"
        }
    }
}

public struct SaySettings {
    public var bpm: Double = 120
    public var timing: SpeechTiming = .even
    /// Length of each note in "even steps" mode, in beats.
    public var stepBeats: Double = 1
    public var quantize: Quantize = .eighth
    public var octaveShift: Int = 0

    public init() {}
}

public enum SpeechNoteBuilder {
    public static func notes(from events: [TimedSpokenEvent], settings: SaySettings) -> [MIDINote] {
        guard !events.isEmpty else { return [] }
        var result: [MIDINote] = []

        switch settings.timing {
        case .even:
            var position = 0.0
            for e in events {
                let length = settings.stepBeats * Double(1 + e.holds)
                if case .note(let m) = e.event {
                    result.append(MIDINote(pitch: m + 12 * settings.octaveShift, startBeat: position, lengthBeats: length))
                }
                position += length
            }
            return result

        case .asSpoken:
            let t0 = events[0].time
            let bps = settings.bpm / 60
            let starts = events.map { ($0.time - t0) * bps }
            for (k, e) in events.enumerated() {
                guard case .note(let m) = e.event else { continue }
                let end = k + 1 < events.count ? starts[k + 1] : starts[k] + Double(1 + e.holds)
                result.append(MIDINote(pitch: m + 12 * settings.octaveShift,
                                       startBeat: starts[k],
                                       lengthBeats: max(0.05, end - starts[k])))
            }
            return NoteBuilder.quantizeAndClean(result, grid: settings.quantize.gridBeats)
        }
    }
}
