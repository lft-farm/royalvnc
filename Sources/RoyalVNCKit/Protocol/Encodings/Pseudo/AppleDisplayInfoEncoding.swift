#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

extension VNCProtocol {
	/// The older form of the list of a Mac's displays. It does not tell how they are arranged, so only the size is used.
	///
	/// A Mac sends `AppleDisplayInfo2Encoding` only to clients that support this one, too. To those clients, it tells a new
	/// size only in one of the two lists, and never with `DesktopSizeEncoding`.
	struct AppleDisplayInfoEncoding: VNCReceivablePseudoEncoding {
		let encodingType = VNCPseudoEncodingType.appleDisplayInfo.rawValue
	}

	/// The list of a Mac's displays. It is sent at first, and whenever the displays or the one that is shown change.
	struct AppleDisplayInfo2Encoding: VNCReceivablePseudoEncoding {
		let encodingType = VNCPseudoEncodingType.appleDisplayInfo2.rawValue

		let didReceive: (_ screens: [VNCScreen], _ shownDisplayID: UInt32) -> Void
	}
}

extension VNCProtocol.AppleDisplayInfoEncoding {
	func receive(_ rectangle: VNCProtocol.Rectangle,
				 framebuffer: VNCFramebuffer,
				 connection: NetworkConnectionReading,
				 logger: VNCLogger) async throws {
		let width = try await connection.readUInt16()
		let height = try await connection.readUInt16()

		// Flags
		try await connection.readPadding(length: 4)

		let numberOfDisplays = try await connection.readUInt16()

		try await connection.readPadding(length: Int(numberOfDisplays) * 28)

		framebuffer.adopt(.init(width: width, height: height))
	}
}

extension VNCProtocol.AppleDisplayInfo2Encoding {
	func receive(_ rectangle: VNCProtocol.Rectangle,
				 framebuffer: VNCFramebuffer,
				 connection: NetworkConnectionReading,
				 logger: VNCLogger) async throws {
		let length = try await connection.readUInt16()
		let data = try await connection.readBuffered(length: .init(length))

		guard let (size, screens, shownDisplayID) = Self.parse(.init(data)) else {
			// The whole list has been read, so the connection can go on without it
			logger.logError("Ignoring a malformed list of displays (\(length) bytes)")

			return
		}

		framebuffer.adopt(size)
		didReceive(screens, shownDisplayID)
	}

	/// - Returns: The size of the picture in pixels, the displays, arranged so that the leftmost and the topmost edge are 0,
	///   and the ID of the one that is shown, which has all bits set while all of them are. `nil` if the list is malformed.
	private static func parse(_ bytes: [UInt8]) -> (size: VNCSize, screens: [VNCScreen], shownDisplayID: UInt32)? {
		let headerLength = 20
		let displayLength = 56

		func uint16(at offset: Int) -> UInt16 {
			.init(bytes[offset]) << 8 | .init(bytes[offset + 1])
		}

		func uint32(at offset: Int) -> UInt32 {
			.init(uint16(at: offset)) << 16 | .init(uint16(at: offset + 2))
		}

		func int(at offset: Int) -> Int {
			.init(Int16(bitPattern: uint16(at: offset)))
		}

		guard bytes.count >= headerLength else { return nil }

		let numberOfDisplays = Int(uint16(at: headerLength - 2))

		guard bytes.count >= headerLength + numberOfDisplays * displayLength else { return nil }

		// After two scale factors (8 bytes each): the ID, then the top, left, bottom and right edge
		let offsets = (0..<numberOfDisplays).map { headerLength + $0 * displayLength + 16 }

		let top = offsets.map { int(at: $0 + 4) }.min() ?? 0
		let left = offsets.map { int(at: $0 + 6) }.min() ?? 0

		var screens = [VNCScreen]()

		for offset in offsets {
			guard let width = UInt16(exactly: int(at: offset + 10) - int(at: offset + 6)),
				  let height = UInt16(exactly: int(at: offset + 8) - int(at: offset + 4)) else {
				return nil
			}

			let frame = VNCRegion(x: .init(int(at: offset + 6) - left),
								  y: .init(int(at: offset + 4) - top),
								  width: width,
								  height: height)

			screens.append(.init(id: uint32(at: offset), frame: frame))
		}

		// The version and the size in points come first (2 bytes each)
		return (.init(width: uint16(at: 6), height: uint16(at: 8)), screens, uint32(at: 10))
	}
}

private extension VNCFramebuffer {
	func adopt(_ newSize: VNCSize) {
		// The lists are not only sent when the size changes, and without any display, there is no size
		guard newSize != size, newSize.width > 0, newSize.height > 0 else { return }

		resize(to: newSize)
	}
}
