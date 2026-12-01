import DAWCore
import Foundation
import Testing
@testable import DAWUI

// MARK: NoteEditing

@Suite("NoteEditing")
struct NoteEditingTests {
    let a = MIDINote(pitch: 60, velocity: 100, start: 0, length: 240)
    let b = MIDINote(pitch: 64, velocity: 90, start: 480, length: 240)

    @Test("snap rounds to nearest grid line and passes through when off")
    func snapping() {
        #expect(NoteEditing.snap(130, grid: 240) == 240)
        #expect(NoteEditing.snap(110, grid: 240) == 0)
        #expect(NoteEditing.snap(130, grid: nil) == 130)
        #expect(NoteEditing.snapDown(479, grid: 240) == 240)
        #expect(NoteEditing.snapDown(-10, grid: 240) == -240)
        #expect(NoteEditing.snapUp(241, grid: 240) == 480)
        #expect(NoteEditing.snapUp(480, grid: 240) == 480)
    }

    @Test("grid sizes")
    func gridSizes() {
        #expect(NoteGrid.on(.sixteenth).ticks == 240)
        #expect(NoteGrid.on(.eighthTriplet).ticks == 320)
        #expect(NoteGrid.on(.whole).ticks == 3840)
        #expect(NoteGrid.off.ticks == nil)
        #expect(NoteGrid.allCases.allSatisfy { !$0.label.isEmpty })
        #expect(NoteGrid.allCases.map(\.label) == ["끔", "1/1", "1/2", "1/4", "1/8", "1/16", "1/32", "1/8T", "1/16T"])
    }

    @Test("move shifts only selected notes and preserves the rest")
    func moveSelected() {
        let moved = NoteEditing.move([a, b], ids: [b.id], byTicks: 240, bySemitones: 2)
        #expect(moved[0] == a)
        #expect(moved[1].start == 720)
        #expect(moved[1].pitch == 66)
        #expect(moved[1].id == b.id)
    }

    @Test("move clamps so the selection keeps its shape at the edges")
    func moveClamps() {
        let moved = NoteEditing.move([a, b], ids: [a.id, b.id], byTicks: -1000, bySemitones: 100)
        #expect(moved[0].start == 0)
        #expect(moved[1].start == 480)
        #expect(moved[1].pitch == 127)
        #expect(moved[0].pitch == 123)
        let down = NoteEditing.move([a], ids: [a.id], byTicks: 0, bySemitones: -200)
        #expect(down[0].pitch == 0)
    }

    @Test("move with empty selection is a no-op")
    func moveEmpty() {
        #expect(NoteEditing.move([a, b], ids: [], byTicks: 10, bySemitones: 1) == [a, b])
    }

    @Test("resize never goes below the minimum length")
    func resize() {
        let longer = NoteEditing.resize([a, b], ids: [a.id], byTicks: 120)
        #expect(longer[0].length == 360)
        #expect(longer[1] == b)
        let tiny = NoteEditing.resize([a], ids: [a.id], byTicks: -1000)
        #expect(tiny[0].length == NoteEditing.minLength)
    }

    @Test("delete removes selected notes")
    func delete() {
        #expect(NoteEditing.delete([a, b], ids: [a.id]) == [b])
    }

    @Test("quantize snaps start and length, all notes when selection is empty")
    func quantize() {
        let loose = MIDINote(pitch: 60, start: 130, length: 100)
        let q = NoteEditing.quantize([loose], ids: [], grid: 240)
        #expect(q[0].start == 240)
        #expect(q[0].length == 240)
        let untouched = NoteEditing.quantize([loose, a], ids: [a.id], grid: 240)
        #expect(untouched[0] == loose)
        #expect(NoteEditing.quantize([loose], ids: [], grid: nil) == [loose])
    }

    @Test("velocity is clamped to 1...127")
    func velocity() {
        #expect(NoteEditing.setVelocity([a], ids: [a.id], to: 500)[0].velocity == 127)
        #expect(NoteEditing.setVelocity([a], ids: [a.id], to: -3)[0].velocity == 1)
        #expect(NoteEditing.setVelocity([a, b], ids: [a.id], to: 64)[1] == b)
    }

    @Test("hit testing finds the topmost note at a tick and pitch")
    func hit() {
        let over = MIDINote(pitch: 60, start: 100, length: 100)
        #expect(NoteEditing.hit([a, over], tick: 150, pitch: 60)?.id == over.id)
        #expect(NoteEditing.hit([a, over], tick: 50, pitch: 60)?.id == a.id)
        #expect(NoteEditing.hit([a], tick: 240, pitch: 60) == nil)
        #expect(NoteEditing.hit([a], tick: 10, pitch: 61) == nil)
    }

    @Test("rubber band selects intersecting notes")
    func rubberBand() {
        let ids = NoteEditing.notes(in: [a, b], ticks: 200...300, pitches: 55...70)
        #expect(ids == [a.id])
        #expect(NoteEditing.notes(in: [a, b], ticks: 0...1000, pitches: 61...70) == [b.id])
    }

    @Test("paste creates fresh ids positioned at the target")
    func paste() {
        let pasted = NoteEditing.paste([a, b], at: 960)
        #expect(pasted.map(\.start) == [960, 1440])
        #expect(pasted.map(\.pitch) == [60, 64])
        #expect(Set(pasted.map(\.id)).isDisjoint(with: [a.id, b.id]))
        #expect(NoteEditing.paste([], at: 0).isEmpty)
        #expect(NoteEditing.paste([b], at: -50)[0].start == 0)
    }
}

// MARK: MixerMath

@Suite("MixerMath")
struct MixerMathTests {
    @Test("gain ⇄ dB")
    func gainDB() {
        #expect(MixerMath.gainToDB(1) == 0)
        #expect(MixerMath.gainToDB(0) == -.infinity)
        #expect(abs(MixerMath.dbToGain(-6.0206) - 0.5) < 1e-4)
        #expect(MixerMath.dbToGain(-80) == 0)
        #expect(MixerMath.dbToGain(-.infinity) == 0)
    }

    @Test("fader position round-trips and hits the ends")
    func fader() {
        #expect(MixerMath.faderPosition(forGain: 0) == 0)
        #expect(MixerMath.faderPosition(forGain: 2) == 1)
        #expect(MixerMath.gain(forFaderPosition: 0) == 0)
        #expect(abs(MixerMath.gain(forFaderPosition: 1) - 2) < 1e-9)
        let unity = MixerMath.faderPosition(forGain: 1)
        #expect(abs(MixerMath.gain(forFaderPosition: unity) - 1) < 1e-9)
        #expect(MixerMath.gain(forFaderPosition: 5) <= MixerMath.maxGain)
        #expect(MixerMath.faderPosition(forDB: -100) == 0)
    }

    @Test("meter position scale")
    func meter() {
        #expect(MixerMath.meterPosition(forPeak: 0) == 0)
        #expect(MixerMath.meterPosition(forPeak: 4) == 1)
        let zero = MixerMath.meterPosition(forPeak: 1)
        #expect(abs(zero - MixerMath.meterPosition(forDB: 0)) < 1e-9)
        #expect(zero > 0.8 && zero < 1)
    }

    @Test("formatting", arguments: [
        (1.0, "0.0"), (2.0, "+6.0"), (0.5, "-6.0"), (0.0, "-inf"), (0.0001, "-inf"),
    ])
    func formatGain(gain: Double, expected: String) {
        #expect(MixerMath.formatGain(gain) == expected)
    }

    @Test("pan formatting")
    func pan() {
        #expect(MixerMath.formatPan(0) == "C")
        #expect(MixerMath.formatPan(-0.25) == "L25")
        #expect(MixerMath.formatPan(1.5) == "R100")
        #expect(MixerMath.formatPan(0.001) == "C")
    }
}

@Suite("PeakHold")
struct PeakHoldTests {
    @Test("holds the maximum, then falls, and latches clipping")
    func holdAndFall() {
        var hold = PeakHold()
        hold = hold.updated(peak: 1.0, now: 0)
        let top = hold.position(at: 0)
        #expect(hold.didClip)
        hold = hold.updated(peak: 0.01, now: 1.0)
        #expect(hold.position(at: 1.0) == top)
        #expect(hold.position(at: 2.5) < top)
        #expect(hold.position(at: 100) == 0)
        hold = hold.updated(peak: 0.5, now: 3.0)
        #expect(hold.position(at: 3.0) == MixerMath.meterPosition(forPeak: 0.5))
        #expect(hold.didClip)
        #expect(!hold.resetClip().didClip)
    }
}

// MARK: Effect parameters

@Suite("EffectParameterSpec")
struct EffectParameterSpecTests {
    @Test("every kind has specs whose keys match ARCHITECTURE.md", arguments: EffectKind.allCases)
    func keys(kind: EffectKind) {
        let expected: [EffectKind: Set<String>] = [
            .eq: ["lowGain", "midGain", "midFreq", "highGain"],
            .compressor: ["threshold", "ratio", "attack", "release", "makeup"],
            .delay: ["time", "feedback", "mix"],
            .reverb: ["size", "mix"],
            .distortion: ["drive", "tone", "mix", "output"],
            .chorus: ["rate", "depth", "mix"],
            .limiter: ["ceiling", "release"],
            .gate: ["threshold", "attack", "release"],
        ]
        #expect(Set(EffectParameterSpec.specs(for: kind).map(\.key)) == expected[kind])
        let slot = EffectParameterSpec.defaultSlot(kind: kind)
        #expect(Set(slot.parameters.keys) == expected[kind])
        #expect(!kind.displayName.isEmpty && !kind.symbolName.isEmpty)
    }

    @Test("linear and log mappings round-trip")
    func roundTrip() {
        for kind in EffectKind.allCases {
            for spec in EffectParameterSpec.specs(for: kind) {
                for n in [0.0, 0.25, 0.5, 1.0] {
                    #expect(abs(spec.normalized(forValue: spec.value(forNormalized: n)) - n) < 1e-9)
                }
                #expect(spec.value(forNormalized: -1) == spec.range.lowerBound)
            }
        }
    }

    @Test("display strings")
    func display() {
        let eq = EffectParameterSpec.specs(for: .eq)
        #expect(eq[0].format(normalized: 0.5) == "0.0 dB")
        #expect(eq[0].format(normalized: 1) == "+12.0 dB")
        #expect(eq[2].format(normalized: 0) == "200 Hz")
        #expect(eq[2].format(normalized: 1) == "8.00 kHz")
        #expect(EffectParameterSpec.format(5, unit: .milliseconds) == "5.0 ms")
        #expect(EffectParameterSpec.format(250, unit: .milliseconds) == "250 ms")
        #expect(EffectParameterSpec.format(1500, unit: .milliseconds) == "1.50 s")
        #expect(EffectParameterSpec.format(4, unit: .ratio) == "4.0:1")
        #expect(EffectParameterSpec.format(0.3, unit: .percent) == "30%")
    }

    @Test("missing parameters fall back to defaults; stored values are clamped")
    func fallback() {
        var slot = EffectSlot(kind: .delay)
        #expect(EffectParameterSpec.normalized(slot, key: "mix") == 0.3)
        slot.parameters["mix"] = 4
        #expect(EffectParameterSpec.normalized(slot, key: "mix") == 1)
        #expect(EffectParameterSpec.normalized(slot, key: "nope") == 0)
    }
}

// MARK: Bar.beat.tick

@Suite("BarBeatText")
struct BarBeatTextTests {
    let fourFour = TimeSignature()

    @Test("position text in 4/4, clamped to the song start")
    func position() {
        #expect(BarBeatText.position(3840 * 2 + 960 + 10, signature: fourFour) == "3.2.10")
        #expect(BarBeatText.parsePosition("3.2.10", signature: fourFour) == Tick(3840 * 2 + 970))
        #expect(BarBeatText.position(-5, signature: fourFour) == "1.1.0")
    }

    @Test("6/8 uses eighth-note beats")
    func sixEight() {
        let ts = TimeSignature(numerator: 6, denominator: 8)
        #expect(BarBeatText.position(2880 + 480, signature: ts) == "2.2.0")
        #expect(BarBeatText.duration(2880 + 480 + 1, signature: ts) == "1.1.1")
    }

    @Test("parsing positions and durations")
    func parsing() {
        #expect(BarBeatText.parsePosition("2.1.0", signature: fourFour) == 3840)
        #expect(BarBeatText.parsePosition("2", signature: fourFour) == 3840)
        #expect(BarBeatText.parsePosition("1.5.0", signature: fourFour) == nil)
        #expect(BarBeatText.parsePosition("0.1.0", signature: fourFour) == nil)
        #expect(BarBeatText.parsePosition("a.b", signature: fourFour) == nil)
        #expect(BarBeatText.parsePosition("1.1.960", signature: fourFour) == nil)
        #expect(BarBeatText.parseDuration("1.2.0", signature: fourFour) == Tick(5760))
        #expect(BarBeatText.parseDuration("0.0.0", signature: fourFour) == nil)
        #expect(BarBeatText.parseDuration("-1", signature: fourFour) == nil)
        #expect(BarBeatText.duration(3840 + 960 + 5, signature: fourFour) == "1.1.5")
    }
}

// MARK: Effect chain

@Suite("EffectChainEditing")
struct EffectChainEditingTests {
    let eq = EffectSlot(kind: .eq)
    let comp = EffectSlot(kind: .compressor)
    let delay = EffectSlot(kind: .delay)

    @Test("add uses default parameters and respects the slot limit")
    func add() {
        let chain = EffectChainEditing.adding(.reverb, to: [eq])
        #expect(chain.count == 2)
        #expect(chain[1].kind == .reverb)
        #expect(chain[1].parameters["mix"] == 0.3)
        let full = Array(repeating: eq, count: EffectChainEditing.maxSlots)
        #expect(EffectChainEditing.adding(.eq, to: full).count == EffectChainEditing.maxSlots)
    }

    @Test("remove, bypass and set parameter")
    func editSlots() {
        #expect(EffectChainEditing.removing(comp.id, from: [eq, comp]) == [eq])
        let toggled = EffectChainEditing.togglingBypass(eq.id, in: [eq, comp])
        #expect(toggled[0].isBypassed && !toggled[1].isBypassed)
        let set = EffectChainEditing.setting("mix", to: 1.7, slot: delay.id, in: [eq, delay])
        #expect(set[1].parameters["mix"] == 1)
        #expect(set[0] == eq)
    }

    @Test("move by offset clamps; move to index lands at the index")
    func reorder() {
        let chain = [eq, comp, delay]
        #expect(EffectChainEditing.moving(eq.id, by: 1, in: chain).map(\.id) == [comp.id, eq.id, delay.id])
        #expect(EffectChainEditing.moving(eq.id, by: -1, in: chain) == chain)
        #expect(EffectChainEditing.moving(eq.id, by: 10, in: chain).map(\.id) == [comp.id, delay.id, eq.id])
        #expect(EffectChainEditing.moving(delay.id, toIndex: 0, in: chain).map(\.id) == [delay.id, eq.id, comp.id])
        #expect(EffectChainEditing.moving(UUID(), by: 1, in: chain) == chain)
    }
}

// MARK: Piano roll layout & drag session

@Suite("PianoRollLayout")
struct PianoRollLayoutTests {
    let layout = PianoRollLayout(pixelsPerQuarter: 96, keyHeight: 10)

    @Test("tick/x and pitch/y round-trip")
    func mapping() {
        #expect(layout.x(960) == 96)
        #expect(layout.tick(atX: 96) == 960)
        #expect(layout.y(pitch: 127) == 0)
        #expect(layout.pitch(atY: 5) == 127)
        #expect(layout.pitch(atY: layout.y(pitch: 60) + 9) == 60)
        #expect(layout.pitch(atY: -50) == 127)
        #expect(layout.pitch(atY: 99_999) == 0)
        #expect(layout.pitches(inY: 0, 25) == 125...127)
        #expect(layout.contentHeight == 1280)
        #expect(layout.contentWidth(regionLength: 3840, signature: TimeSignature()) == layout.x(3840 * 3))
    }

    @Test("note names and black keys")
    func names() {
        #expect(PianoRollLayout.noteName(60) == "C4")
        #expect(PianoRollLayout.noteName(69) == "A4")
        #expect(PianoRollLayout.noteName(0) == "C-1")
        #expect(PianoRollLayout.isBlackKey(61))
        #expect(!PianoRollLayout.isBlackKey(64))
    }
}

@Suite("NoteDragSession")
struct NoteDragSessionTests {
    let a = MIDINote(pitch: 60, start: 0, length: 240)
    let b = MIDINote(pitch: 64, start: 480, length: 240)

    @Test("dragging an unselected note selects it alone and moves on the grid")
    func moveSnapped() {
        var s = NoteDragSession(notes: [a, b], selection: [b.id], at: GridPoint(tick: 100, pitch: 60), hit: a,
                                onResizeEdge: false, additive: false, tool: .pointer, newNote: nil)
        #expect(s.selection == [a.id])
        s.update(to: GridPoint(tick: 330, pitch: 62), grid: 240)
        #expect(s.notes[0].start == 240)
        #expect(s.notes[0].pitch == 62)
        #expect(s.notes[1] == b)
        #expect(s.changedNotes != nil)
        #expect(!s.isClick)
    }

    @Test("dragging a selected note moves the whole selection; additive extends")
    func moveGroup() {
        var s = NoteDragSession(notes: [a, b], selection: [b.id], at: GridPoint(tick: 10, pitch: 60), hit: a,
                                onResizeEdge: false, additive: true, tool: .pointer, newNote: nil)
        #expect(s.selection == [a.id, b.id])
        s.update(to: GridPoint(tick: 250, pitch: 60), grid: nil)
        #expect(s.notes.map(\.start) == [240, 720])
    }

    @Test("resize from the right edge snaps the end and keeps a minimum of one grid step")
    func resize() {
        var s = NoteDragSession(notes: [a], selection: [], at: GridPoint(tick: 235, pitch: 60), hit: a,
                                onResizeEdge: true, additive: false, tool: .pointer, newNote: nil)
        s.update(to: GridPoint(tick: 470, pitch: 60), grid: 240)
        #expect(s.notes[0].length == 480)
        s.update(to: GridPoint(tick: 0, pitch: 60), grid: 240)
        #expect(s.notes[0].length == 240)
    }

    @Test("pencil creates a note and drag extends it")
    func create() {
        let template = MIDINote(pitch: 67, start: 960, length: 240)
        var s = NoteDragSession(notes: [a], selection: [a.id], at: GridPoint(tick: 970, pitch: 67), hit: nil,
                                onResizeEdge: false, additive: false, tool: .pencil, newNote: template)
        #expect(s.selection == [template.id])
        #expect(s.notes.count == 2)
        s.update(to: GridPoint(tick: 1900, pitch: 67), grid: 240)
        #expect(s.notes[1].length == 960)
        s.update(to: GridPoint(tick: 900, pitch: 67), grid: 240)
        #expect(s.notes[1].length == 240)
    }

    @Test("marquee selects intersecting notes and does not change notes")
    func marquee() {
        var s = NoteDragSession(notes: [a, b], selection: [a.id], at: GridPoint(tick: 400, pitch: 70), hit: nil,
                                onResizeEdge: false, additive: false, tool: .pointer, newNote: nil)
        #expect(s.selection.isEmpty)
        s.update(to: GridPoint(tick: 600, pitch: 63), grid: 240)
        #expect(s.selection == [b.id])
        #expect(s.changedNotes == nil)
        #expect(s.isClick == false)
    }

    @Test("a click without movement changes nothing")
    func click() {
        var s = NoteDragSession(notes: [a], selection: [], at: GridPoint(tick: 10, pitch: 60), hit: a,
                                onResizeEdge: false, additive: false, tool: .pointer, newNote: nil)
        s.update(to: GridPoint(tick: 10, pitch: 60), grid: 240)
        #expect(s.isClick)
        #expect(s.changedNotes == nil)
    }
}

@Suite("PianoRoll scrolling")
struct PianoRollScrollTests {
    @Test("clamp keeps the viewport inside the content")
    func clamp() {
        let content = CGSize(width: 1000, height: 800)
        let viewport = CGSize(width: 400, height: 300)
        #expect(PianoRollLayout.clamp(origin: CGPoint(x: -10, y: -5), viewport: viewport, content: content) == .zero)
        #expect(PianoRollLayout.clamp(origin: CGPoint(x: 900, y: 900), viewport: viewport, content: content)
                == CGPoint(x: 600, y: 500))
        #expect(PianoRollLayout.clamp(origin: CGPoint(x: 50, y: 50), viewport: CGSize(width: 2000, height: 2000),
                                      content: content) == .zero)
    }

    @Test("zoom keeps the anchored tick under the anchor and respects limits")
    func zoom() {
        let layout = PianoRollLayout(pixelsPerQuarter: 100, keyHeight: 14)
        let result = layout.zoomed(by: 2, originX: 300, anchorX: 200)
        #expect(result.layout.pixelsPerQuarter == 200)
        let tickBefore = (300 + 200) / layout.pixelsPerTick
        let tickAfter = (result.originX + 200) / result.layout.pixelsPerTick
        #expect(abs(tickBefore - tickAfter) < 1e-6)
        #expect(layout.zoomed(by: 100, originX: 0, anchorX: 0).layout.pixelsPerQuarter
                == PianoRollLayout.zoomRange.upperBound)
        #expect(layout.zoomed(by: 0.001, originX: 0, anchorX: 0).layout.pixelsPerQuarter
                == PianoRollLayout.zoomRange.lowerBound)
    }

    @Test("centering a pitch")
    func centering() {
        let layout = PianoRollLayout(pixelsPerQuarter: 100, keyHeight: 10)
        #expect(layout.originY(centering: 60, viewportHeight: 200) == layout.y(pitch: 60) + 5 - 100)
    }
}

@Suite("Review regressions")
struct ReviewRegressionTests {
    @Test("pressing an off-grid note without moving does not snap it")
    func clickDoesNotSnap() {
        let offGrid = MIDINote(pitch: 60, start: 130, length: 100)
        for resize in [false, true] {
            var s = NoteDragSession(notes: [offGrid], selection: [], at: GridPoint(tick: 150, pitch: 60), hit: offGrid,
                                    onResizeEdge: resize, additive: false, tool: .pointer, newNote: nil)
            s.update(to: GridPoint(tick: 150, pitch: 60), grid: 240)
            #expect(s.changedNotes == nil)
            #expect(s.isClick)
        }
    }

    @Test("snapUp rounds toward the next grid line")
    func snapUp() {
        #expect(NoteEditing.snapUp(1, grid: 240) == 240)
        #expect(NoteEditing.snapUp(240, grid: 240) == 240)
        #expect(NoteEditing.snapUp(241, grid: nil) == 241)
    }
}
