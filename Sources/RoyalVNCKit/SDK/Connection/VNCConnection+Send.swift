#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

// MARK: - Client to Server Messages
extension VNCConnection {
	func startSendLoop() {
        logger.logDebug("Starting send loop")

		sendTask = Task(priority: taskPriority) {
			while !state.disconnectRequested,
                  connection.isReady {
				do {
					try await send()
				} catch {
					handleBreakingError(error)
				}
			}
		}
	}

	func sendFramebufferUpdateRequest() async throws {
		guard let framebuffer,
              !state.areContinuousUpdatesEnabled else {
            return
        }
        
		let incremental = state.incrementalUpdatesEnabled

		let fullFramebufferRegion = VNCRegion(location: .zero,
											  size: framebuffer.size)

		// Request next update
		try await sendFramebufferUpdateRequest(incremental: incremental,
											   region: fullFramebufferRegion)

		if !incremental {
			state.incrementalUpdatesEnabled = true
		}
	}

	func sendEnableContinuousUpdates() async throws {
		guard let framebuffer,
              state.areContinuousUpdatesSupported,
              !state.areContinuousUpdatesEnabled else {
            return
        }

		let fullFramebufferRegion = VNCRegion(location: .zero,
											  size: framebuffer.size)

		try await sendEnableContinuousUpdates(enable: true,
											  region: fullFramebufferRegion)

		state.areContinuousUpdatesEnabled = true
	}
}

private extension VNCConnection {
	func send() async throws {
		guard !state.disconnectRequested,
              connection.isReady else {
			try await Task.sleep(seconds: 0.01)

			return
		}

		// Neither waits until there is nothing left of the other
		let hasSentRequest = try await sendOverdueUpdateRequest()

		guard let message = clientToServerMessageQueue.dequeue() else {
			if !hasSentRequest {
				try await Task.sleep(seconds: 0.01)
			}

			return
		}

		if message is VNCProtocol.FramebufferUpdateRequest {
			// The receive loop can request the whole picture in the meantime
			while case let time = updateRequestTracker.timeUntilNextRequest(), time > 0 {
				try await Task.sleep(seconds: time)
			}
		}

		try await sendMessage(message)
	}

	/// - Returns: Whether there was one
	func sendOverdueUpdateRequest() async throws -> Bool {
		// A Mac may have dropped the last request if it shows only one of its displays
		guard let next = updateRequestTracker.takeOverdueRequest(repeats: state.shownDisplayID != .max) else {
			return false
		}

		try await sendUpdateRequest(next)

		return true
	}

	/// Both loops send requests. If this one is sent after a newer one for a region, it replaces that one, so the newer one
	/// is sent again.
	func sendUpdateRequest(_ first: UpdateRequestTracker.NumberedRequest) async throws {
		var next: UpdateRequestTracker.NumberedRequest? = first

		while let current = next {
			try await current.request.send(connection: connection)

			next = updateRequestTracker.regionRequest(after: current)
		}
	}

	func sendFramebufferUpdateRequest(incremental: Bool,
									  region: VNCRegion) async throws {
		let framebufferUpdateRequest = VNCProtocol.FramebufferUpdateRequest(incremental: incremental,
																			xPosition: region.location.x,
																			yPosition: region.location.y,
																			width: region.size.width,
																			height: region.size.height)

		try await sendMessage(framebufferUpdateRequest)
	}

	func sendEnableContinuousUpdates(enable: Bool,
									 region: VNCRegion) async throws {
		let message = VNCProtocol.EnableContinuousUpdates(enable: enable,
														  xPosition: region.x,
														  yPosition: region.y,
														  width: region.width,
														  height: region.height)

		try await sendMessage(message)
	}

	func sendMessage(_ message: VNCSendableMessage) async throws {
		// Other servers do not drop or replace requests
		guard state.isAppleRemoteDesktop,
              let request = message as? VNCProtocol.FramebufferUpdateRequest else {
			try await message.send(connection: connection)

			return
		}

		if let next = updateRequestTracker.willSend(request) {
			try await sendUpdateRequest(next)
		}
	}
}
