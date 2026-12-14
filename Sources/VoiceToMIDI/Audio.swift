import AVFoundation
import Speech
import VoiceMIDICore

enum AppError: LocalizedError {
    case noInput
    case speechUnavailable

    var errorDescription: String? {
        switch self {
        case .noInput:
            return "No microphone found. Check System Settings → Sound → Input."
        case .speechUnavailable:
            return "Speech recognition isn't available right now. Check System Settings → Keyboard → Dictation, then try again."
        }
    }
}

enum Permissions {
    static func microphone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    static func speech() async -> Bool {
        await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { status in
                c.resume(returning: status == .authorized)
            }
        }
    }
}

/// Records the microphone into memory and reports the input level.
final class Recorder {
    private let engine = AVAudioEngine()
    private var samples: [Float] = []
    private let lock = NSLock()
    private(set) var sampleRate: Double = 44_100

    /// Called on the main thread.
    var onLevel: ((Float) -> Void)?
    /// Receives the live audio when in "Say it" mode.
    var speechListener: SpeechListener?

    func start() throws {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        lock.unlock()

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AppError.noInput }
        sampleRate = format.sampleRate

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self, let channel = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            let ptr = UnsafeBufferPointer(start: channel, count: n)
            var sum: Float = 0
            for v in ptr { sum += v * v }
            let level = (sum / Float(max(n, 1))).squareRoot()

            self.lock.lock()
            self.samples.append(contentsOf: ptr)
            self.lock.unlock()

            self.speechListener?.append(buffer)
            DispatchQueue.main.async { self.onLevel?(level) }
        }
        engine.prepare()
        try engine.start()
    }

    func stop() -> [Float] {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.lock()
        defer { lock.unlock() }
        return samples
    }
}

/// Live speech recognition of spoken note names, with word timings.
final class SpeechListener {
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var finished = false
    private var continuation: CheckedContinuation<Void, Never>?

    private(set) var words: [SpokenWord] = []
    /// Called on the main thread with the text heard so far.
    var onText: ((String) -> Void)?

    func start() throws {
        guard let recognizer = SFSpeechRecognizer() ?? SFSpeechRecognizer(locale: Locale(identifier: "en-GB")),
              recognizer.isAvailable else {
            throw AppError.speechUnavailable
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        req.addsPunctuation = false
        req.contextualStrings = [
            "C", "D", "E", "F", "G", "A", "B", "sharp", "flat", "rest", "hold", "up", "down", "high", "low",
            "C sharp", "D flat", "E flat", "F sharp", "G sharp", "A flat", "B flat",
            "do", "re", "mi", "fa", "sol", "la", "ti",
        ]
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }
        request = req
        words = []
        finished = false

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let segments = result?.bestTranscription.segments.map { SpokenWord(text: $0.substring, time: $0.timestamp) }
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            DispatchQueue.main.async {
                guard let self else { return }
                if let segments { self.words = segments }
                if let text { self.onText?(text) }
                if isFinal || error != nil { self.finish() }
            }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request?.append(buffer)
    }

    /// Ends the audio and waits (up to 4 s) for the final transcript with accurate timings.
    @MainActor
    func stop() async {
        request?.endAudio()
        if !finished {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                continuation = c
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.finish() }
            }
        }
        task?.cancel()
        task = nil
        request = nil
    }

    private func finish() {
        finished = true
        continuation?.resume()
        continuation = nil
    }
}

/// Plays the MIDI clip through Apple's built-in General MIDI sounds.
final class MIDIPlayer: ObservableObject {
    @Published private(set) var isPlaying = false

    private let engine = AVAudioEngine()
    private let sampler = AVAudioUnitSampler()
    private var sequencer: AVAudioSequencer?
    private var timer: Timer?
    private var loadedProgram = -1

    init() {
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
    }

    func play(data: Data, program: Int) {
        stop()
        do {
            if !engine.isRunning { try engine.start() }
            if program != loadedProgram { loadInstrument(program) }
            let seq = AVAudioSequencer(audioEngine: engine)
            try seq.load(from: data, options: [])
            for track in seq.tracks { track.destinationAudioUnit = sampler }
            seq.currentPositionInBeats = 0
            seq.prepareToPlay()
            try seq.start()
            sequencer = seq
            isPlaying = true
            let length = seq.tracks.map(\.lengthInBeats).max() ?? 0
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self, let s = self.sequencer else { return }
                if !s.isPlaying || s.currentPositionInBeats >= length + 0.25 { self.stop() }
            }
        } catch {
            NSLog("Playback failed: \(error)")
            isPlaying = false
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        sequencer?.stop()
        sequencer = nil
        for note in 0..<128 { sampler.stopNote(UInt8(note), onChannel: 0) }
        isPlaying = false
    }

    private func loadInstrument(_ program: Int) {
        let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
        do {
            try sampler.loadSoundBankInstrument(at: bank, program: UInt8(program), bankMSB: 0x79, bankLSB: 0)
        } catch {
            NSLog("Couldn't load instrument \(program), using default sound: \(error)")
        }
        loadedProgram = program
    }
}
