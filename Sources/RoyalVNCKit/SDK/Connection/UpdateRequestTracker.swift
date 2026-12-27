#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Remembers the last request for an update to a Mac, to tell when it has to be repeated, and when the next one can be sent.
///
/// Normally, a server answers a request as soon as there is something to send. But a Mac that shows only one of its
/// displays drops the request if something changes on another display (macOS 27.3.1): it has nothing to send, and nothing
/// makes the client send the next request. Changes that are missed this way are sent once the request is repeated.
final class UpdateRequestTracker {
	/// A request, and how many there have been for a region until then
	typealias NumberedRequest = (request: VNCProtocol.FramebufferUpdateRequest, regionCount: Int)

	/// There can be a request to drop as often as the other display is redrawn, so this limits how late changes arrive.
	static let delayForChanges: TimeInterval = 0.05

	/// Much longer, since these are answered even if nothing has changed. A new request replaces the one that the Mac has
	/// not answered yet, so repeating too early would only delay the answer.
	static let delayForRegion: TimeInterval = 1

	/// The next request also replaces one for a region. Most of the region would never arrive then.
	static let delayAfterRegion: TimeInterval = 0.05

#if canImport(Glibc) || canImport(Android) || canImport(WinSDK)
	private let lock = Spinlock()
#else
	private let lock = NSLock()
#endif

	private var lastRequest: VNCProtocol.FramebufferUpdateRequest?
	private var lastTime: TimeInterval = 0
	private var isPostponed = false
	private var isReceiving = false

	/// The last request for a region, even if it is not the last request
	private var lastRegionRequest: VNCProtocol.FramebufferUpdateRequest?
	private var lastRegionTime = -TimeInterval.infinity
	private var regionCount = 0

	/// - Returns: `nil` if it is too early to request changes. `takeOverdueRequest` returns the request once it is time, unless
	///   an update arrives before.
	///
	/// If a repeated request crosses the answer to the first one, the answer to it can arrive right after a region has been
	/// requested. The next request would be sent before the Mac has answered the one for the region.
	@discardableResult
	func willSend(_ request: VNCProtocol.FramebufferUpdateRequest,
				  at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> NumberedRequest? {
		lock.lock()
		defer { lock.unlock() }

		guard request.incremental,
			  time - lastRegionTime < Self.delayAfterRegion else {
			return noteSent(request, at: time)
		}

		lastRequest = request
		isPostponed = true

		return nil
	}

	/// How long to wait before a region is requested, so that it does not replace the last one
	func timeUntilNextRequest(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
		lock.lock()
		defer { lock.unlock() }

		return max(lastRegionTime + Self.delayAfterRegion - time, 0)
	}

	/// Receiving an update can take longer than the delays. The next request is sent afterwards in any case.
	func willReceiveUpdate() {
		lock.lock()
		defer { lock.unlock() }

		isReceiving = true
	}

	func didReceiveUpdate() {
		lock.lock()
		defer { lock.unlock() }

		isReceiving = false
		lastRequest = nil
		isPostponed = false
	}

	/// The last request if it has been postponed until now, or if it should have been answered by now and `repeats` is set.
	/// It counts as sent then.
	func takeOverdueRequest(repeats: Bool,
							at time: TimeInterval = ProcessInfo.processInfo.systemUptime)
		-> NumberedRequest? {
		lock.lock()
		defer { lock.unlock() }

		guard !isReceiving,
			  let lastRequest else {
			return nil
		}

		if isPostponed {
			guard time - lastRegionTime >= Self.delayAfterRegion else { return nil }
		} else {
			let delay = lastRequest.incremental ? Self.delayForChanges : Self.delayForRegion

			guard repeats, time - lastTime >= delay else { return nil }
		}

		return noteSent(lastRequest, at: time)
	}

	/// The last request for a region if it is newer than `other`. It counts as sent again then.
	func regionRequest(after other: NumberedRequest,
					   at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> NumberedRequest? {
		lock.lock()
		defer { lock.unlock() }

		guard regionCount > other.regionCount,
			  let lastRegionRequest else {
			return nil
		}

		lastRegionTime = time

		return (lastRegionRequest, regionCount)
	}

	private func noteSent(_ request: VNCProtocol.FramebufferUpdateRequest,
						  at time: TimeInterval) -> NumberedRequest {
		if !request.incremental {
			lastRegionRequest = request
			lastRegionTime = time
			regionCount += 1
		}

		// A postponed request is still needed after a region, which is never answered if it is outside of the picture
		if request.incremental || !isPostponed {
			lastRequest = request
			lastTime = time
			isPostponed = false
		}

		return (request, regionCount)
	}
}
