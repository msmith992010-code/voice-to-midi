import Foundation

/// Writes a Standard MIDI File (format 0, one track) that any DAW can import.
public enum MIDIFileWriter {
    public static func data(for notes: [MIDINote], bpm: Double, ticksPerQuarter tpq: Int = 480,
                            program: Int = 0, trackName: String = "Voice to MIDI") -> Data {
        struct Event {
            var tick: Int
            var order: Int // note-offs before note-ons on the same tick
            var seq: Int
            var bytes: [UInt8]
        }
        var events: [Event] = []
        func add(_ tick: Int, _ order: Int, _ bytes: [UInt8]) {
            events.append(Event(tick: tick, order: order, seq: events.count, bytes: bytes))
        }

        let name = Array(trackName.utf8)
        add(0, 0, [0xFF, 0x03] + vlq(name.count) + name)
        let mpq = Int((60_000_000 / max(bpm, 1)).rounded())
        add(0, 0, [0xFF, 0x51, 0x03, UInt8((mpq >> 16) & 0xFF), UInt8((mpq >> 8) & 0xFF), UInt8(mpq & 0xFF)])
        add(0, 0, [0xFF, 0x58, 0x04, 0x04, 0x02, 0x18, 0x08]) // 4/4
        add(0, 0, [0xC0, UInt8(program & 0x7F)])

        for n in notes {
            let pitch = UInt8(min(127, max(0, n.pitch)))
            let velocity = UInt8(min(127, max(1, n.velocity)))
            let on = max(0, Int((n.startBeat * Double(tpq)).rounded()))
            var off = Int((n.endBeat * Double(tpq)).rounded())
            if off <= on { off = on + 1 }
            add(on, 2, [0x90, pitch, velocity])
            add(off, 1, [0x80, pitch, 0x40])
        }
        events.sort { ($0.tick, $0.order, $0.seq) < ($1.tick, $1.order, $1.seq) }

        var track: [UInt8] = []
        var last = 0
        for e in events {
            track += vlq(e.tick - last)
            track += e.bytes
            last = e.tick
        }
        track += [0x00, 0xFF, 0x2F, 0x00]

        var out: [UInt8] = []
        out.append(contentsOf: Array("MThd".utf8))
        out.append(contentsOf: be32(6))
        out.append(contentsOf: be16(0))
        out.append(contentsOf: be16(1))
        out.append(contentsOf: be16(tpq))
        out.append(contentsOf: Array("MTrk".utf8))
        out.append(contentsOf: be32(track.count))
        out.append(contentsOf: track)
        return Data(out)
    }

    static func vlq(_ value: Int) -> [UInt8] {
        var v = max(0, value)
        var bytes: [UInt8] = [UInt8(v & 0x7F)]
        v >>= 7
        while v > 0 {
            bytes.insert(UInt8((v & 0x7F) | 0x80), at: 0)
            v >>= 7
        }
        return bytes
    }

    static func be32(_ v: Int) -> [UInt8] {
        [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
    }

    static func be16(_ v: Int) -> [UInt8] {
        [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
    }
}
