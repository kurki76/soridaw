/// Bounded single-producer / single-consumer queue of trivial values.
///
/// The main thread pushes, the render thread pops. No allocation after init and no locks.
final class SPSCQueue<Element>: @unchecked Sendable {
    private let buffer: UnsafeMutablePointer<Element>
    private let capacity: Int64
    private let head = AtomicInt64(0)   // next slot to read (consumer-owned)
    private let tail = AtomicInt64(0)   // next slot to write (producer-owned)

    init(capacity: Int, placeholder: Element) {
        precondition(_isPOD(Element.self), "SPSCQueue only holds trivial types")
        self.capacity = Int64(capacity)
        buffer = UnsafeMutablePointer<Element>.allocate(capacity: capacity)
        buffer.initialize(repeating: placeholder, count: capacity)
    }

    deinit { buffer.deallocate() }

    /// Producer. Returns false when full (the element is dropped).
    @discardableResult
    func push(_ element: Element) -> Bool {
        let t = tail.load()
        if t - head.load() >= capacity { return false }
        buffer[Int(t % capacity)] = element
        tail.store(t + 1)
        return true
    }

    /// Consumer.
    @inline(__always)
    func pop() -> Element? {
        let h = head.load()
        if h == tail.load() { return nil }
        let element = buffer[Int(h % capacity)]
        head.store(h + 1)
        return element
    }
}
