import Darwin

/// A heap-allocated 64-bit integer with full-barrier atomic operations.
///
/// Used to hand values between the main thread and the real-time render thread
/// without locks. `OSAtomic*Barrier` is used because the Swift `Synchronization`
/// module's `Atomic` requires macOS 15 and the package targets macOS 14.
final class AtomicInt64: @unchecked Sendable {
    private let storage: UnsafeMutablePointer<Int64>

    init(_ value: Int64 = 0) {
        storage = UnsafeMutablePointer<Int64>.allocate(capacity: 1)
        storage.initialize(to: value)
    }

    deinit { storage.deallocate() }

    /// Acquire-ordered load.
    @inline(__always) func load() -> Int64 { OSAtomicAdd64Barrier(0, storage) }

    /// Release-ordered store.
    @inline(__always) func store(_ value: Int64) {
        while true {
            let current = storage.pointee
            if OSAtomicCompareAndSwap64Barrier(current, value, storage) { return }
        }
    }

    @inline(__always) @discardableResult
    func compareExchange(expected: Int64, desired: Int64) -> Bool {
        OSAtomicCompareAndSwap64Barrier(expected, desired, storage)
    }
}

/// Two floats packed into one atomic word so a stereo peak is published as a unit.
final class AtomicFloatPair: @unchecked Sendable {
    private let word = AtomicInt64(0)

    @inline(__always) func store(_ a: Float, _ b: Float) {
        let packed = (UInt64(a.bitPattern) << 32) | UInt64(b.bitPattern)
        word.store(Int64(bitPattern: packed))
    }

    @inline(__always) func load() -> (Float, Float) {
        let packed = UInt64(bitPattern: word.load())
        return (Float(bitPattern: UInt32(truncatingIfNeeded: packed >> 32)),
                Float(bitPattern: UInt32(truncatingIfNeeded: packed)))
    }
}
