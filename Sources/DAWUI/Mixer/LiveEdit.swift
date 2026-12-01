import DAWCore
import Foundation

/// A continuous edit (fader, pan or slider drag): `begin` once, `change` for every step,
/// `end` once. Backed by `ProjectStore.beginGesture(_:)` / `endGesture()`, so the sound follows
/// the drag while the whole drag stays a single undo step.
struct LiveEdit<Value> {
    let begin: () -> Void
    let change: (Value) -> Void
    let end: () -> Void

    /// One-shot edit (double-click reset, VoiceOver step): a gesture with a single change.
    func commit(_ value: Value) {
        begin()
        change(value)
        end()
    }

    /// Drives the edit from an optional "value while dragging" (e.g. a `@GestureState`):
    /// nil → value begins, value → value changes, value → nil ends. Ending through nil also
    /// covers cancelled gestures, so the store never keeps a gesture open.
    func follow(from old: Value?, to new: Value?) {
        switch (old, new) {
        case (nil, let value?):
            begin()
            change(value)
        case (_?, let value?):
            change(value)
        case (_?, nil):
            end()
        case (nil, nil):
            break
        }
    }
}

extension LiveEdit {
    /// Edits that apply through `store` inside one store gesture named `actionName`.
    @MainActor
    static func store(_ store: ProjectStore, _ actionName: String,
                      apply: @escaping @MainActor (Value) -> Void) -> LiveEdit {
        LiveEdit(begin: { store.beginGesture(actionName) },
                 change: { apply($0) },
                 end: { store.endGesture() })
    }
}
