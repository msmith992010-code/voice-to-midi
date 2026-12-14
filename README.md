# Voice to MIDI

A Mac app that turns your voice into MIDI you can drop into any DAW (Logic, GarageBand, Ableton, FL Studio, Reaper…).

- **Hum it**: hum or sing a melody, and the app works out the pitches and timing.
- **Say it**: say note names ("C, E flat, G sharp" or "do re mi") and the app writes them out.

## Features

- Piano-roll preview of the notes
- Tempo (BPM) and quantise (1/4, 1/8, 1/16, or off)
- Snap to key: pick a key and scale, and off-key humming is pulled onto the nearest right note
- Octave shift, useful if you hum lower or higher than you want the part
- Plays the clip back through Apple's built-in sounds (piano, synth, strings and so on)
- **Drag into your DAW** straight from the app, or **Save MIDI…** to a `.mid` file

Shortcuts: **⌘R** starts and stops recording, **⌘↩** plays, **⌘S** saves.

## Getting the app

1. Open the **Releases** section of this repo, go to **latest**, and download `Voice-to-MIDI.zip`.
2. Unzip it and drag **Voice to MIDI** into Applications.
3. **First launch:** the app isn't signed with a paid Apple developer account, so macOS will block it the first time. Try to open it once, then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. On macOS 14 or earlier you can instead right-click the app and choose **Open**.
4. Allow microphone access when asked. "Say it" mode also asks for Speech Recognition.

Each push to `main` makes GitHub build a fresh copy automatically. The build runs on both Apple Silicon and Intel Macs, on macOS 13 Ventura or later.

## Tips

**Humming**
- Sing one note at a time. "da da da" or "doo doo doo" gives cleaner note starts than a smooth "mmm".
- If notes are missing, turn **Sensitivity** up. If you get stray notes from background noise, turn it down.
- Use **Scale** to clean up wobbly pitches. **Chromatic** keeps exactly what you sang.

**Saying note names**
- `C`, `C sharp`, `E flat`, `F#`, `Bb`, or solfège `do re mi fa sol la ti`
- Add a number for the octave: `C 5`, `A 3` (middle C is C4)
- `up` / `down` changes the octave for the notes that follow, and `high` / `low` changes it for the next note only
- `rest` leaves a gap, and `hold` makes the last note one step longer
- **Even steps** gives every note the same length. **As spoken** keeps the rhythm you spoke in.

## Building it yourself

Requires a Mac with Xcode or the Command Line Tools installed.

```bash
swift test                 # tests the note engine
bash scripts/build_app.sh  # makes build/Voice to MIDI.app
```

## How it works

- `Sources/VoiceMIDICore`: the engine, written in plain Swift. It contains YIN pitch detection, turning the pitch track into notes (noise gate, median smoothing, key snapping, quantise), the note-name parser, and a Standard MIDI File writer.
- `Sources/VoiceToMIDI`: the SwiftUI app. It handles microphone recording (AVAudioEngine), Apple speech recognition, playback (AVAudioSequencer), save and drag.
