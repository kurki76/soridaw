import Foundation

/// Publishes immutable snapshots from the main thread to the render thread (RCU style).
///
/// The writer swaps an unmanaged pointer atomically; the reader borrows the current
/// object without retaining it, so the render thread never allocates, frees or locks.
/// Replaced snapshots are kept alive for a grace period before being released on the
/// writer's thread.
final class SnapshotBox<Value: AnyObject>: @unchecked Sendable {
    private let pointer = AtomicInt64(0)
    private var current: Value
    private var retired: [(value: Value, time: TimeInterval)] = []
    private let gracePeriod: TimeInterval

    init(_ initial: Value, gracePeriod: TimeInterval = 2) {
        current = initial
        self.gracePeriod = gracePeriod
        pointer.store(Self.bits(of: initial))
    }

    /// Writer side (main thread). Returns the value currently published.
    var value: Value { current }

    /// Writer side (main thread).
    func publish(_ value: Value) {
        let now = ProcessInfo.processInfo.systemUptime
        retired.append((current, now))
        current = value
        pointer.store(Self.bits(of: value))
        retired.removeAll { now - $0.time > gracePeriod }
    }

    /// Reader side (render thread). The reference is only valid inside `body`.
    @inline(__always)
    func withCurrent<R>(_ body: (Value) -> R) -> R {
        let raw = UnsafeRawPointer(bitPattern: Int(pointer.load()))!
        return Unmanaged<Value>.fromOpaque(raw)._withUnsafeGuaranteedRef(body)
    }

    private static func bits(of value: Value) -> Int64 {
        Int64(Int(bitPattern: Unmanaged.passUnretained(value).toOpaque()))
    }
}
