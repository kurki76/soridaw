import DAWCore
import Foundation

/// Example project for `#Preview`s in the editors.
@MainActor
enum EditorPreviewData {
    static func project() -> Project {
        var project = Project(name: "작업대 스케치", tempoBPM: 112)

        var keys = Track(name: "패드", kind: .instrument, colorIndex: 0)
        let chord: [(UInt8, Tick)] = [(60, 0), (64, 0), (67, 0), (65, 1920), (69, 1920), (72, 1920),
                                      (62, 3840), (65, 3840), (69, 3840), (59, 5760), (62, 5760), (67, 5760)]
        let notes = chord.enumerated().map { i, n in
            MIDINote(pitch: n.0, velocity: UInt8(70 + (i * 7) % 50), start: n.1, length: 1680)
        }
        keys.regions = [Region(name: "코드", start: 3840, length: 7680, content: .midi(notes: notes))]
        keys.effects = [EffectSlot(kind: .eq, parameters: ["lowGain": 0.4, "midGain": 0.55, "midFreq": 0.5,
                                                           "highGain": 0.6]),
                        EffectSlot(kind: .reverb, parameters: ["size": 0.7, "mix": 0.35])]
        keys.pan = -0.2

        var bass = Track(name: "베이스", kind: .instrument, colorIndex: 2)
        bass.synth = SynthPatch(waveform: .square, attack: 0.002, decay: 0.2, sustain: 0.5, release: 0.1, cutoff: 900)
        bass.volume = 0.8
        bass.isSoloed = true

        var vocal = Track(name: "보컬", kind: .audio, colorIndex: 4)
        vocal.regions = [Region(name: "테이크 1", start: 0, length: 15360, content: .audio(file: "vox.wav", offsetSeconds: 0))]
        vocal.effects = [EffectSlot(kind: .compressor), EffectSlot(kind: .delay, isBypassed: true)]
        vocal.isRecordArmed = true
        vocal.isMuted = true
        vocal.pan = 0.35

        project.tracks = [keys, bass, vocal]
        return project
    }

    static func store() -> ProjectStore {
        let store = ProjectStore(project: project())
        store.selection.trackID = store.project.tracks.first?.id
        if let region = store.project.tracks.first?.regions.first { store.selection.regionIDs = [region.id] }
        return store
    }

    static func midiRegionID(in store: ProjectStore) -> UUID {
        store.project.tracks.first?.regions.first?.id ?? UUID()
    }
}
