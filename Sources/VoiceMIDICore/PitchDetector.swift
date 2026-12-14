import Foundation

public struct PitchFrame: Equatable {
    /// Centre of the analysis window, in seconds from the start of the recording.
    public var time: Double
    /// Detected fundamental in Hz, or nil when there is no clear pitch.
    public var frequency: Double?
    /// Loudness of the window.
    public var rms: Float

    public init(time: Double, frequency: Double?, rms: Float) {
        self.time = time
        self.frequency = frequency
        self.rms = rms
    }
}

public struct PitchTrack: Equatable {
    public var frames: [PitchFrame]
    public var hopSeconds: Double

    public init(frames: [PitchFrame], hopSeconds: Double) {
        self.frames = frames
        self.hopSeconds = hopSeconds
    }
}

/// Monophonic pitch tracker using the YIN algorithm (de Cheveigné & Kawahara, 2002).
/// Tuned for the human voice: roughly C2 (65 Hz) up to C6 (1100 Hz).
public struct PitchDetector {
    public var minFrequency: Double = 65
    public var maxFrequency: Double = 1100
    /// Lower = stricter about what counts as a clear pitch.
    public var threshold: Double = 0.15

    public init() {}

    public func analyze(samples input: [Float], sampleRate inputRate: Double) -> PitchTrack {
        // Voice doesn't need more than ~24 kHz sample rate; halving makes analysis 4x cheaper.
        var samples = input
        var sr = inputRate
        while sr > 30_000 {
            samples = Self.halve(samples)
            sr /= 2
        }

        let tauMax = Int(sr / minFrequency)
        let window = tauMax
        let frameSize = window + tauMax + 1
        let hop = max(1, Int(sr * 0.01)) // 10 ms
        let hopSeconds = Double(hop) / sr
        guard samples.count >= frameSize else { return PitchTrack(frames: [], hopSeconds: hopSeconds) }

        var frames: [PitchFrame] = []
        frames.reserveCapacity(samples.count / hop + 1)
        var diff = [Double](repeating: 0, count: tauMax + 2)

        samples.withUnsafeBufferPointer { buf in
            var start = 0
            while start + frameSize <= buf.count {
                var sumSq: Float = 0
                for j in 0..<window {
                    let v = buf[start + j]
                    sumSq += v * v
                }
                let rms = (sumSq / Float(window)).squareRoot()
                let f = rms > 1e-5 ? yin(buf, start: start, window: window, tauMax: tauMax, sampleRate: sr, d: &diff) : nil
                frames.append(PitchFrame(time: Double(start + window / 2) / sr, frequency: f, rms: rms))
                start += hop
            }
        }
        return PitchTrack(frames: frames, hopSeconds: hopSeconds)
    }

    private func yin(_ buf: UnsafeBufferPointer<Float>, start: Int, window: Int, tauMax: Int,
                     sampleRate sr: Double, d: inout [Double]) -> Double? {
        let tauMin = max(2, Int(sr / maxFrequency))

        // Difference function.
        for tau in 1...tauMax {
            var s: Float = 0
            for j in 0..<window {
                let delta = buf[start + j] - buf[start + j + tau]
                s += delta * delta
            }
            d[tau] = Double(s)
        }

        // Cumulative mean normalised difference.
        d[0] = 1
        var running = 0.0
        for tau in 1...tauMax {
            running += d[tau]
            d[tau] = running > 0 ? d[tau] * Double(tau) / running : 1
        }

        // First dip below the threshold, then walk to its bottom.
        var found = -1
        var tau = tauMin
        while tau <= tauMax {
            if d[tau] < threshold {
                while tau + 1 <= tauMax && d[tau + 1] < d[tau] { tau += 1 }
                found = tau
                break
            }
            tau += 1
        }
        guard found > 0 else { return nil }

        // Parabolic interpolation for sub-sample accuracy.
        var better = Double(found)
        if found > 1 && found < tauMax {
            let s0 = d[found - 1], s1 = d[found], s2 = d[found + 1]
            let denom = s0 + s2 - 2 * s1
            if abs(denom) > 1e-12 {
                better = Double(found) + 0.5 * (s0 - s2) / denom
            }
        }
        let f = sr / better
        guard f >= minFrequency * 0.9, f <= maxFrequency * 1.1 else { return nil }
        return f
    }

    static func halve(_ x: [Float]) -> [Float] {
        let n = x.count / 2
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            out[i] = 0.5 * (x[2 * i] + x[2 * i + 1])
        }
        return out
    }
}
