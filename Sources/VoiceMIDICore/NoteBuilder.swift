import Foundation

public struct HumSettings {
    public var bpm: Double = 120
    public var key = MusicalKey()
    public var quantize: Quantize = .sixteenth
    public var octaveShift: Int = 0
    /// 0...1. Higher picks up quieter humming (and more background noise).
    public var sensitivity: Double = 0.5
    /// Blips shorter than this are merged into their neighbours or dropped.
    public var minNoteSeconds: Double = 0.07

    public init() {}
}

/// Turns a pitch track from humming/singing into clean, monophonic MIDI notes.
public enum NoteBuilder {
    struct Run {
        var pitch: Int?
        var start: Int
        var count: Int
    }

    public static func notes(from track: PitchTrack, settings: HumSettings) -> [MIDINote] {
        let frames = track.frames
        let hop = track.hopSeconds
        guard !frames.isEmpty, hop > 0 else { return [] }
        let maxRMS = frames.map(\.rms).max() ?? 0
        guard maxRMS > 0.0005 else { return [] }

        // Noise gate relative to the loudest moment: sensitivity 1 → 2% of peak, 0 → 30%.
        let gateFraction = 0.30 - 0.28 * min(max(settings.sensitivity, 0), 1)
        let gate = max(Float(gateFraction) * maxRMS, 0.0008)

        let raw: [Double?] = frames.map { f in
            guard let hz = f.frequency, f.rms >= gate else { return nil }
            return Music.midi(fromFrequency: hz)
        }

        // Median filter over nearby voiced frames to kill octave glitches.
        var smoothed = raw
        for i in raw.indices where raw[i] != nil {
            var vals: [Double] = []
            for k in max(0, i - 2)...min(raw.count - 1, i + 2) {
                if let v = raw[k] { vals.append(v) }
            }
            vals.sort()
            smoothed[i] = vals[vals.count / 2]
        }

        let pitches: [Int?] = smoothed.map { $0.map { settings.key.snap($0) } }

        let minFrames = max(1, Int((settings.minNoteSeconds / hop).rounded()))
        let maxGapFrames = max(1, Int((0.03 / hop).rounded()))

        var runs = makeRuns(pitches)

        // Absorb short blips into the longer pitched neighbour, or drop them.
        var passes = 0
        var changed = true
        while changed && passes < 10 {
            changed = false
            passes += 1
            for i in runs.indices where runs[i].pitch != nil && runs[i].count < minFrames {
                var candidates: [Run] = []
                if i > 0, runs[i - 1].pitch != nil { candidates.append(runs[i - 1]) }
                if i < runs.count - 1, runs[i + 1].pitch != nil { candidates.append(runs[i + 1]) }
                if let best = candidates.max(by: { $0.count < $1.count }) {
                    runs[i].pitch = best.pitch
                } else {
                    runs[i].pitch = nil
                }
                changed = true
            }
            runs = merge(runs)
        }

        // Fill tiny dropouts inside a held note.
        if runs.count >= 3 {
            for i in 1..<(runs.count - 1) where runs[i].pitch == nil && runs[i].count <= maxGapFrames {
                if let p = runs[i - 1].pitch, runs[i + 1].pitch == p {
                    runs[i].pitch = p
                }
            }
            runs = merge(runs)
        }

        let voiced = runs.filter { $0.pitch != nil && $0.count >= minFrames }
        guard let first = voiced.first else { return [] }

        // Start the clip at the first note.
        let t0 = frames[first.start].time - hop / 2
        let bps = settings.bpm / 60
        let notes: [MIDINote] = voiced.map { r in
            let startSec = frames[r.start].time - hop / 2 - t0
            let lengthSec = Double(r.count) * hop
            let slice = frames[r.start..<(r.start + r.count)]
            let meanRMS = slice.map(\.rms).reduce(0, +) / Float(r.count)
            let velocity = Int(40 + 87 * Double(meanRMS / maxRMS))
            return MIDINote(pitch: r.pitch! + 12 * settings.octaveShift,
                            startBeat: startSec * bps,
                            lengthBeats: lengthSec * bps,
                            velocity: min(127, max(1, velocity)))
        }
        return quantizeAndClean(notes, grid: settings.quantize.gridBeats)
    }

    /// Snaps notes to the grid (if any) and makes the line monophonic (no overlaps).
    public static func quantizeAndClean(_ input: [MIDINote], grid: Double?) -> [MIDINote] {
        var notes = input.sorted { $0.startBeat < $1.startBeat }
        if let g = grid {
            notes = notes.map { n in
                let s = (n.startBeat / g).rounded() * g
                var e = (n.endBeat / g).rounded() * g
                if e <= s { e = s + g }
                var q = n
                q.startBeat = s
                q.lengthBeats = e - s
                return q
            }
            var dedup: [MIDINote] = []
            for n in notes {
                if let last = dedup.last, abs(last.startBeat - n.startBeat) < 1e-9 {
                    if n.lengthBeats > last.lengthBeats { dedup[dedup.count - 1] = n }
                } else {
                    dedup.append(n)
                }
            }
            notes = dedup
        }
        if notes.count > 1 {
            for i in 0..<(notes.count - 1) where notes[i].endBeat > notes[i + 1].startBeat {
                notes[i].lengthBeats = max(0.01, notes[i + 1].startBeat - notes[i].startBeat)
            }
        }
        return notes
    }

    static func makeRuns(_ p: [Int?]) -> [Run] {
        var runs: [Run] = []
        for (i, v) in p.enumerated() {
            if let last = runs.last, last.pitch == v {
                runs[runs.count - 1].count += 1
            } else {
                runs.append(Run(pitch: v, start: i, count: 1))
            }
        }
        return runs
    }

    static func merge(_ runs: [Run]) -> [Run] {
        var out: [Run] = []
        for r in runs {
            if let last = out.last, last.pitch == r.pitch {
                out[out.count - 1].count += r.count
            } else {
                out.append(r)
            }
        }
        return out
    }
}
