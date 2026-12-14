import AppKit
import SwiftUI
import VoiceMIDICore

@main
struct VoiceToMIDIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Voice to MIDI") {
            ContentView(player: model.player)
                .environmentObject(model)
                .frame(minWidth: 820, minHeight: 620)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var player: MIDIPlayer

    var body: some View {
        let notes = model.notes
        VStack(alignment: .leading, spacing: 16) {
            Picker("Mode", selection: $model.mode) {
                ForEach(InputMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
            .disabled(model.isRecording || model.isAnalysing)

            HStack(alignment: .center, spacing: 20) {
                RecordButton(isRecording: model.isRecording, level: model.level) {
                    model.toggleRecording()
                }
                .disabled(model.isAnalysing)

                VStack(alignment: .leading, spacing: 6) {
                    Text(headline).font(.title3.weight(.semibold))
                    Text(hint).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.mode == .say && !model.transcript.isEmpty {
                        Text("Heard: \(model.transcript)").font(.callout.monospaced())
                            .lineLimit(2)
                    }
                    if let error = model.errorMessage {
                        Text(error).font(.callout).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .textBackgroundColor))
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.secondary.opacity(0.25))
                PianoRollView(notes: notes)
                    .padding(8)
                if notes.isEmpty {
                    Text(model.isAnalysing ? "Working out the notes…" : "Your notes will appear here")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 240)

            SettingsPanel()

            HStack(spacing: 12) {
                Button {
                    model.togglePlayback()
                } label: {
                    Label(player.isPlaying ? "Stop" : "Play", systemImage: player.isPlaying ? "stop.fill" : "play.fill")
                        .frame(minWidth: 60)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(notes.isEmpty)

                Text(notes.isEmpty ? "" : "\(notes.count) note\(notes.count == 1 ? "" : "s")")
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Clear") { model.clear() }
                    .disabled(notes.isEmpty || model.isRecording)

                Button("Save MIDI…") { model.save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(notes.isEmpty)

                DragTile(enabled: !notes.isEmpty)
            }
        }
        .padding(20)
    }

    private var headline: String {
        if model.isRecording { return model.mode == .hum ? "Listening… hum your tune" : "Listening… say your notes" }
        if model.isAnalysing { return "Working out the notes…" }
        return model.mode == .hum ? "Press record and hum or sing" : "Press record and say note names"
    }

    private var hint: String {
        switch model.mode {
        case .hum:
            return "One note at a time works best. Singing “da da da” gives cleaner note starts than a smooth hum. Press ⌘R or the button to start and stop."
        case .say:
            return "Say “C, E flat, G sharp”, or “do re mi”. Add a number for the octave (“C 5”), “up”/“down” to change octave, “rest” for a gap and “hold” to make the last note longer."
        }
    }
}

struct RecordButton: View {
    let isRecording: Bool
    let level: Float
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .stroke(Color.red.opacity(0.35), lineWidth: 6)
                    .scaleEffect(isRecording ? 1 + CGFloat(min(level * 6, 0.45)) : 1)
                    .animation(.easeOut(duration: 0.08), value: level)
                Circle().fill(Color.red)
                    .padding(6)
                Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 84, height: 84)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("r", modifiers: .command)
        .help(isRecording ? "Stop recording (⌘R)" : "Start recording (⌘R)")
    }
}

struct SettingsPanel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 22) {
                HStack(spacing: 6) {
                    Text("Tempo")
                    TextField("BPM", value: $model.bpm, format: .number.precision(.fractionLength(0)))
                        .frame(width: 52)
                        .multilineTextAlignment(.trailing)
                    Stepper("", value: $model.bpm, in: 40...240, step: 1).labelsHidden()
                    Text("BPM").foregroundStyle(.secondary)
                }

                Stepper(value: $model.octaveShift, in: -3...3) {
                    Text("Octave \(model.octaveShift > 0 ? "+" : "")\(model.octaveShift)")
                        .monospacedDigit()
                }

                Picker("Sound", selection: $model.instrument) {
                    ForEach(Instrument.all) { Text($0.name).tag($0.program) }
                }
                .frame(width: 200)
            }

            HStack(spacing: 22) {
                if model.mode == .hum {
                    Picker("Key", selection: $model.keyRoot) {
                        ForEach(0..<12, id: \.self) { Text(Music.pitchClassNames[$0]).tag($0) }
                    }
                    .frame(width: 100)
                    .disabled(model.scale == .chromatic)

                    Picker("Scale", selection: $model.scale) {
                        ForEach(Scale.allCases) { Text($0.displayName).tag($0) }
                    }
                    .frame(width: 250)

                    quantisePicker

                    HStack(spacing: 6) {
                        Text("Sensitivity")
                        Slider(value: $model.sensitivity, in: 0...1).frame(width: 110)
                    }
                } else {
                    Picker("Timing", selection: $model.sayTiming) {
                        ForEach(SpeechTiming.allCases) { Text($0.displayName).tag($0) }
                    }
                    .frame(width: 190)

                    if model.sayTiming == .even {
                        Picker("Each note", selection: $model.sayLength) {
                            ForEach(NoteLength.allCases) { Text($0.title).tag($0) }
                        }
                        .frame(width: 150)
                    } else {
                        quantisePicker
                    }
                }
            }
        }
        .controlSize(.regular)
    }

    private var quantisePicker: some View {
        Picker("Quantise", selection: $model.quantize) {
            ForEach(Quantize.allCases) { Text($0.displayName).tag($0) }
        }
        .frame(width: 150)
    }
}

struct DragTile: View {
    @EnvironmentObject private var model: AppModel
    let enabled: Bool

    var body: some View {
        Label("Drag into your DAW", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Color.accentColor)
            )
            .opacity(enabled ? 1 : 0.4)
            .help("Drag this straight onto a track in Logic, GarageBand, Ableton, FL Studio and so on")
            .onDrag {
                guard enabled, let url = model.writeTempFile() else { return NSItemProvider() }
                return NSItemProvider(object: url as NSURL)
            }
    }
}

struct PianoRollView: View {
    let notes: [MIDINote]

    var body: some View {
        Canvas { ctx, size in
            guard !notes.isEmpty else { return }
            let pitches = notes.map(\.pitch)
            var low = pitches.min()! - 2
            var high = pitches.max()! + 2
            while high - low + 1 < 13 { low -= 1; high += 1 }
            let rows = high - low + 1

            let labelWidth: CGFloat = 38
            let lastBeat = notes.map(\.endBeat).max() ?? 4
            let totalBeats = max(4, (lastBeat / 4).rounded(.up) * 4)
            let rowHeight = size.height / CGFloat(rows)
            let beatWidth = (size.width - labelWidth) / CGFloat(totalBeats)
            let blackKeys: Set<Int> = [1, 3, 6, 8, 10]

            for r in 0..<rows {
                let pitch = high - r
                let y = CGFloat(r) * rowHeight
                let rowRect = CGRect(x: labelWidth, y: y, width: size.width - labelWidth, height: rowHeight)
                if blackKeys.contains(((pitch % 12) + 12) % 12) {
                    ctx.fill(Path(rowRect), with: .color(.secondary.opacity(0.08)))
                }
                if pitch % 12 == 0 || rowHeight >= 14 {
                    ctx.draw(Text(Music.noteName(pitch)).font(.system(size: min(10, rowHeight * 0.8)))
                                .foregroundColor(pitch % 12 == 0 ? .primary : .secondary),
                             at: CGPoint(x: 4, y: y + rowHeight / 2), anchor: .leading)
                }
            }

            var beat = 0.0
            while beat <= totalBeats {
                let x = labelWidth + CGFloat(beat) * beatWidth
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                let isBar = Int(beat) % 4 == 0
                ctx.stroke(line, with: .color(.secondary.opacity(isBar ? 0.45 : 0.18)), lineWidth: isBar ? 1 : 0.5)
                beat += 1
            }

            for n in notes {
                let x = labelWidth + CGFloat(n.startBeat) * beatWidth
                let y = CGFloat(high - n.pitch) * rowHeight
                let rect = CGRect(x: x + 0.5, y: y + 1, width: max(3, CGFloat(n.lengthBeats) * beatWidth - 1), height: max(2, rowHeight - 2))
                let shape = Path(roundedRect: rect, cornerRadius: 3)
                ctx.fill(shape, with: .color(.accentColor.opacity(0.45 + 0.55 * Double(n.velocity) / 127)))
                ctx.stroke(shape, with: .color(.accentColor), lineWidth: 1)
            }
        }
    }
}
