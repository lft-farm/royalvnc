#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A FIFO queue that can be used from several threads at once.
///
/// Callers enqueue input from their own thread while the send loop dequeues on another one.
final class Queue<T> {
	private var list = [T]()

#if canImport(Glibc) || canImport(Android) || canImport(WinSDK)
	private let lock = Spinlock()
#else
	private let lock = NSLock()
#endif

	func enqueue(_ element: T) {
		lock.lock()
		defer { lock.unlock() }

		list.append(element)
	}

	func dequeue() -> T? {
		lock.lock()
		defer { lock.unlock() }

		guard !list.isEmpty else { return nil }

		return list.removeFirst()
	}

	func clear() {
		lock.lock()
		defer { lock.unlock() }

		list.removeAll()
	}
}
