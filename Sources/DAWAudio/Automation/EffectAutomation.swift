import AudioToolbox
import AVFoundation
import DAWCore

/// Effect-parameter automation of one strip, applied on the render thread at the start of every
/// render cycle (before the effects render). Bounces render 256-frame cycles and the live
/// engine asks for a 256-frame I/O buffer, so values change at least every 256 frames.
final class EffectAutomationProgram: @unchecked Sendable {
    enum Destination {
        /// An Apple unit's global parameter, clamped to its range.
        case audioUnit(AudioUnit, AudioUnitParameterID, min: Float, max: Float)
        /// A kernel's atomic parameter word.
        case kernel(UnsafeMutablePointer<Int64>)
    }

    struct Entry {
        var kind: EffectKind
        var key: Int
        var lane: CurveRange
        var destination: Destination
    }

    static let empty = EffectAutomationProgram(entries: [], curves: CurveBuilder(), owners: [])

    private let entries: UnsafeMutableBufferPointer<Entry>
    private let lastValues: UnsafeMutablePointer<Double>
    private let curves: CurvePoints
    /// Keeps the units (and kernels' parameter storage) alive; never touched on the render thread.
    private let owners: [AnyObject]

    var isEmpty: Bool { entries.isEmpty }

    private init(entries: [Entry], curves: CurveBuilder, owners: [AnyObject]) {
        self.entries = .allocate(capacity: entries.count)
        _ = self.entries.initialize(from: entries)
        lastValues = .allocate(capacity: max(entries.count, 1))
        lastValues.initialize(repeating: .nan, count: max(entries.count, 1))
        self.curves = curves.build()
        self.owners = owners
    }

    deinit {
        entries.deallocate()
        lastValues.deallocate()
        curves.deallocate()
    }

    /// Builds the program for a chain of units and the lanes that target their slots (main thread).
    static func make(units: [EffectUnit], lanes: LaneSet, tempo: TempoMap) -> EffectAutomationProgram {
        var builder = CurveBuilder()
        var entries: [Entry] = []
        var owners: [AnyObject] = []
        for unit in units {
            guard let keys = EffectMapping.automatableKeys[unit.kind] else { continue }
            for (index, key) in keys.enumerated() {
                guard let lane = lanes.lane(for: .effect(unit.slotID, key)) else { continue }
                let destination: Destination
                if let parameters = unit.kernelParameters {
                    destination = .kernel(parameters.address(index))
                    owners.append(parameters)
                } else if let id = EffectMapping.audioUnitParameter(unit.kind, key: index) {
                    let range = unit.parameterRange(id)
                    destination = .audioUnit(unit.node.audioUnit, id, min: range.min, max: range.max)
                } else {
                    continue
                }
                owners.append(unit.node)
                entries.append(Entry(kind: unit.kind, key: index, lane: builder.add(lane, tempo: tempo),
                                     destination: destination))
            }
        }
        return entries.isEmpty ? .empty : EffectAutomationProgram(entries: entries, curves: builder, owners: owners)
    }

    /// Applies every lane's value at a timeline sample (render thread). Unchanged values are skipped.
    func apply(at sample: Int64) {
        for index in 0..<entries.count {
            let entry = entries[index]
            let normalised = min(max(curves.value(entry.lane, at: sample), 0), 1)
            let native = EffectMapping.native(entry.kind, key: entry.key, normalised)
            if native == lastValues[index] { continue }
            lastValues[index] = native
            switch entry.destination {
            case let .audioUnit(unit, id, low, high):
                AudioUnitSetParameter(unit, id, kAudioUnitScope_Global, 0, min(max(Float(native), low), high), 0)
            case let .kernel(word):
                AtomicDoubleArray.store(native, at: word)
            }
        }
    }
}
