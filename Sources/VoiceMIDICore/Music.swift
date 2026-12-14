import Foundation

/// One note in the finished MIDI clip. Times are in beats (quarter notes).
public struct MIDINote: Equatable, Hashable {
    public var pitch: Int
    public var startBeat: Double
    public var lengthBeats: Double
    public var velocity: Int

    public init(pitch: Int, startBeat: Double, lengthBeats: Double, velocity: Int = 100) {
        self.pitch = pitch
        self.startBeat = startBeat
        self.lengthBeats = lengthBeats
        self.velocity = velocity
    }

    public var endBeat: Double { startBeat + lengthBeats }
}

public enum Music {
    public static func midi(fromFrequency hz: Double) -> Double {
        69 + 12 * log2(hz / 440)
    }

    public static let pitchClassNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    /// "C4" for 60, using the common convention where middle C is C4.
    public static func noteName(_ midi: Int) -> String {
        let pc = ((midi % 12) + 12) % 12
        let octave = Int(floor(Double(midi) / 12.0)) - 1
        return "\(pitchClassNames[pc])\(octave)"
    }
}

public enum Scale: String, CaseIterable, Identifiable {
    case chromatic, major, naturalMinor, majorPentatonic, minorPentatonic, blues

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chromatic: return "Chromatic (no snapping)"
        case .major: return "Major"
        case .naturalMinor: return "Minor"
        case .majorPentatonic: return "Major pentatonic"
        case .minorPentatonic: return "Minor pentatonic"
        case .blues: return "Blues"
        }
    }

    public var intervals: [Int] {
        switch self {
        case .chromatic: return Array(0..<12)
        case .major: return [0, 2, 4, 5, 7, 9, 11]
        case .naturalMinor: return [0, 2, 3, 5, 7, 8, 10]
        case .majorPentatonic: return [0, 2, 4, 7, 9]
        case .minorPentatonic: return [0, 3, 5, 7, 10]
        case .blues: return [0, 3, 5, 6, 7, 10]
        }
    }
}

public struct MusicalKey: Equatable {
    public var root: Int
    public var scale: Scale

    public init(root: Int = 0, scale: Scale = .chromatic) {
        self.root = root
        self.scale = scale
    }

    public func contains(_ pitch: Int) -> Bool {
        let rel = (((pitch - root) % 12) + 12) % 12
        return scale.intervals.contains(rel)
    }

    /// Nearest MIDI note that belongs to this key.
    public func snap(_ midi: Double) -> Int {
        let base = Int(midi.rounded())
        var best = base
        var bestDistance = Double.infinity
        for p in (base - 3)...(base + 3) where contains(p) {
            let d = abs(Double(p) - midi)
            if d < bestDistance {
                best = p
                bestDistance = d
            }
        }
        return best
    }
}

public enum Quantize: String, CaseIterable, Identifiable {
    case off, quarter, eighth, sixteenth

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .quarter: return "1/4"
        case .eighth: return "1/8"
        case .sixteenth: return "1/16"
        }
    }

    public var gridBeats: Double? {
        switch self {
        case .off: return nil
        case .quarter: return 1
        case .eighth: return 0.5
        case .sixteenth: return 0.25
        }
    }
}
