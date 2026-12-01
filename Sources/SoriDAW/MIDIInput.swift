import CoreMIDI
import DAWCore
import Foundation
import os

/// Listens to every connected MIDI source and plays notes on the target instrument track.
///
/// The engine already records instrument tracks from `noteOn/noteOff`, so recording a MIDI
/// keyboard needs nothing more than forwarding notes here.
@MainActor
final class MIDIInput {
    private static let log = Logger(subsystem: "SoriDAW", category: "MIDI")

    private let engine: any AudioEngineControlling
    private let currentStore: () -> ProjectStore
    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    /// Track each sounding pitch started on, so note-off reaches it even if the target changed.
    private var soundingNotes: [UInt8: UUID] = [:]

    init(engine: any AudioEngineControlling, currentStore: @escaping () -> ProjectStore) {
        self.engine = engine
        self.currentStore = currentStore
    }

    func start() {
        guard client == 0 else { return }
        let status = MIDIClientCreateWithBlock("SoriDAW" as CFString, &client) { [weak self] notification in
            guard notification.pointee.messageID == .msgSetupChanged else { return }
            Task { @MainActor in self?.connectAllSources() }
        }
        guard status == noErr else {
            Self.log.error("MIDIClientCreate failed: \(status)")
            return
        }
        let portStatus = MIDIInputPortCreateWithProtocol(client, "SoriDAW Input" as CFString, ._1_0, &port) {
            [weak self] eventList, _ in
            let messages = MIDIMessageParser.messages(in: eventList)
            guard !messages.isEmpty else { return }
            Task { @MainActor in self?.handle(messages) }
        }
        guard portStatus == noErr else {
            Self.log.error("MIDIInputPortCreate failed: \(portStatus)")
            return
        }
        connectAllSources()
    }

    private func connectAllSources() {
        for index in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(index)
            // Reconnecting an already connected source is harmless.
            MIDIPortConnectSource(port, source, nil)
        }
    }

    private func handle(_ messages: [MIDINoteMessage]) {
        for message in messages {
            switch message {
            case let .on(pitch, velocity):
                guard let trackID = MIDITargetTrack.resolve(in: currentStore()) else { continue }
                if let previous = soundingNotes[pitch] { engine.noteOff(trackID: previous, pitch: pitch) }
                soundingNotes[pitch] = trackID
                engine.noteOn(trackID: trackID, pitch: pitch, velocity: velocity)
            case let .off(pitch):
                guard let trackID = soundingNotes.removeValue(forKey: pitch) else { continue }
                engine.noteOff(trackID: trackID, pitch: pitch)
            case let .control(kind, value):
                guard let trackID = MIDITargetTrack.resolve(in: currentStore()) else { continue }
                engine.controlChange(trackID: trackID, kind: kind, value: value)
            }
        }
    }
}

enum MIDINoteMessage: Equatable {
    case on(pitch: UInt8, velocity: UInt8)
    case off(pitch: UInt8)
    /// Value normalised as in `MIDIControlEvent`: CC/pressure 0...1, pitch bend -1...1.
    case control(MIDIControlEvent.Kind, Double)
}

/// Extracts note and controller messages from MIDI 1.0 universal packets (all channels merged).
enum MIDIMessageParser {
    static func messages(in list: UnsafePointer<MIDIEventList>) -> [MIDINoteMessage] {
        var out: [MIDINoteMessage] = []
        for packet in list.unsafeSequence() {
            let words = packet.words()
            for word in words { if let m = message(fromWord: word) { out.append(m) } }
        }
        return out
    }

    /// One 32-bit UMP word of type 0x2 (MIDI 1.0 channel voice).
    static func message(fromWord word: UInt32) -> MIDINoteMessage? {
        guard word >> 28 == 0x2 else { return nil }
        let status = UInt8((word >> 16) & 0xF0)
        let data1 = UInt8((word >> 8) & 0x7F)
        let data2 = UInt8(word & 0x7F)
        switch status {
        case 0x90 where data2 > 0: return .on(pitch: data1, velocity: data2)
        case 0x90, 0x80: return .off(pitch: data1)
        case 0xB0: return .control(.controlChange(data1), Double(data2) / 127)
        case 0xD0: return .control(.channelPressure, Double(data1) / 127)
        case 0xE0:
            // 14-bit, LSB first; 8192 = centre.
            let raw = Int(data2) << 7 | Int(data1)
            return .control(.pitchBend, max(-1, Double(raw - 8192) / 8191))
        default: return nil
        }
    }
}

/// Which instrument track a MIDI keyboard plays: the selected instrument track, else the first
/// record-armed instrument track, else the first instrument track.
@MainActor
enum MIDITargetTrack {
    static func resolve(in store: ProjectStore) -> UUID? {
        let instruments = store.project.tracks.filter { $0.kind == .instrument }
        if let selected = store.selection.trackID, instruments.contains(where: { $0.id == selected }) {
            return selected
        }
        return instruments.first(where: \.isRecordArmed)?.id ?? instruments.first?.id
    }
}

private extension MIDIEventPacket {
    func words() -> [UInt32] {
        var copy = self
        let count = Int(wordCount)
        return withUnsafeBytes(of: &copy.words) { raw in
            Array(raw.bindMemory(to: UInt32.self).prefix(count))
        }
    }
}
