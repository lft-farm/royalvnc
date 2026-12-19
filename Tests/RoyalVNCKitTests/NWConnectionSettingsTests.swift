#if canImport(Network)
import Network
import XCTest
@testable import RoyalVNCKit

final class NWConnectionSettingsTests: XCTestCase {
    func testDetectsVanishedPeer() throws {
        let connection = NWConnection(settings: .init(connectionTimeout: 15, host: "127.0.0.1", port: 5900))
        let tcpOptions = try XCTUnwrap(
            connection.parameters.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options
        )

        XCTAssertEqual(tcpOptions.connectionTimeout, 15)
        XCTAssertTrue(tcpOptions.enableKeepalive)
        XCTAssertEqual(tcpOptions.keepaliveIdle, 5)
        XCTAssertEqual(tcpOptions.keepaliveInterval, 5)
        XCTAssertEqual(tcpOptions.keepaliveCount, 3)
    }
}
#endif
