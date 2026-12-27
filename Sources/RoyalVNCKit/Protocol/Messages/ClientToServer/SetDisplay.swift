#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

extension VNCProtocol {
	/// Apple's extension that chooses which display of a Mac is sent.
	struct SetDisplay: VNCSendableMessage {
		let messageType: UInt8 = 13

		/// `nil` sends all displays, combined into one framebuffer.
		let displayID: UInt32?
	}
}

extension VNCProtocol.SetDisplay {
	var data: Data {
		let length = 8

		var data = Data(capacity: length)

		data.append(messageType)
		data.append(displayID == nil)
		data.append(UInt16(0), bigEndian: true)
		data.append(displayID ?? 0, bigEndian: true)

		guard data.count == length else {
			fatalError("VNCProtocol.SetDisplay data.count (\(data.count)) != \(length)")
		}

		return data
	}

	func send(connection: NetworkConnectionWriting) async throws {
		try await connection.write(data: data)
	}
}
