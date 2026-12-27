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

		if let message = clientToServerMessageQueue.dequeue() {
			try await sendMessage(message)
		} else if try await !sendOverdueUpdateRequest() {
			try await Task.sleep(seconds: 0.01)
		}
	}

	/// - Returns: Whether there was one
	func sendOverdueUpdateRequest() async throws -> Bool {
		let time = ProcessInfo.processInfo.systemUptime

		// A Mac may have dropped the last request if it shows only one of its displays
		guard let request = updateRequestTracker.takeOverdueRequest(repeats: state.shownDisplayID != .max,
																	at: time) else {
			return false
		}

		try await request.send(connection: connection)

		// The receive loop can request a region in the meantime. If this older request is sent after it, it replaces that one.
		if let regionRequest = updateRequestTracker.regionRequest(sentAfter: time) {
			try await sendMessage(regionRequest)
		}

		return true
	}

	func sendFramebufferUpdateRequest(incremental: Bool,
									  region: VNCRegion) async throws {
		let framebufferUpdateRequest = VNCProtocol.FramebufferUpdateRequest(incremental: incremental,
																			xPosition: region.location.x,
																			yPosition: region.location.y,
																			width: region.size.width,
																			height: region.size.height)

		guard !updateRequestTracker.postpone(framebufferUpdateRequest) else { return }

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
		if let request = message as? VNCProtocol.FramebufferUpdateRequest {
			updateRequestTracker.didSend(request)
		}

		try await message.send(connection: connection)
	}
}
