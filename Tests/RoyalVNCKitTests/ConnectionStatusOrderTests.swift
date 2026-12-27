#if canImport(Network)
import Network
import XCTest
@testable import RoyalVNCKit

final class ConnectionStatusOrderTests: XCTestCase {
    /// If "preparing" can be handled after "ready", the connection may never count as ready. It then looks connected, but no picture arrives.
    func testHandlesOneStatusAtATime() throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let isListening = expectation(description: "The listener has a port")
        listener.newConnectionHandler = { _ in }
        listener.stateUpdateHandler = { if $0 == .ready { isListening.fulfill() } }
        listener.start(queue: .global())
        defer { listener.cancel() }
        wait(for: [isListening], timeout: 30)

        let logger = SlowLogger()
        let connection = makeConnection(port: try XCTUnwrap(listener.port).rawValue, logger: logger)
        connection.connect()
        defer { connection.disconnect() }

        wait(for: [logger.hasPrepared, logger.isReady], timeout: 30, enforceOrder: true)
    }

    /// The handshake can end at the same time. Otherwise, the connection looks connected for good, but no picture arrives.
    func testStaysDisconnectedIfHandshakeEndsLater() throws {
        let mac = try DroppingMac(shownDisplay: .max)
        let connection = makeConnection(port: mac.port, logger: VNCPrintLogger())
        let hangUp = HangUp()
        connection.delegate = hangUp
        connection.connect()

        wait(for: [hangUp.isDisconnected], timeout: 30)
        wait(for: [hangUp.isConnected], timeout: 0.3)
        XCTAssertEqual(connection.connectionState.status, .disconnected)
    }

    private func makeConnection(port: UInt16, logger: VNCLogger) -> VNCConnection {
        VNCConnection(settings: .init(
            isDebugLoggingEnabled: false,
            hostname: "127.0.0.1",
            port: port,
            isShared: true,
            isScalingEnabled: false,
            useDisplayLink: false,
            inputMode: .none,
            isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit,
            frameEncodings: .default
        ), logger: logger)
    }
}

/// Takes its time for "preparing", so that "ready" overtakes it if it can.
private final class SlowLogger: VNCLogger {
    let hasPrepared = XCTestExpectation(description: "Preparing has been handled")
    let isReady = XCTestExpectation(description: "Ready is handled")
    var isDebugLoggingEnabled = false

    func logDebug(_ message: @autoclosure () -> String) {
        switch message() {
        case "Connection State - Preparing":
            Thread.sleep(forTimeInterval: 0.5)
            hasPrepared.fulfill()
        case "Connection State - Ready":
            isReady.fulfill()
        default:
            break
        }
    }

    func logInfo(_ message: String) {}
    func logWarning(_ message: String) {}
    func logError(_ message: String) {}
}

/// Disconnects at the end of the handshake.
private final class HangUp: VNCConnectionDelegate {
    let isConnected = XCTestExpectation(description: "Connected")
    let isDisconnected = XCTestExpectation(description: "Disconnected")

    init() {
        isConnected.isInverted = true
    }

    func connection(_ connection: VNCConnection, didCreateFramebuffer framebuffer: VNCFramebuffer) {
        connection.framebuffer = nil // Nothing is requested, as if the first request had already been sent
        connection.disconnect()
    }

    func connection(_ connection: VNCConnection, stateDidChange connectionState: VNCConnection.ConnectionState) {
        switch connectionState.status {
        case .connected: isConnected.fulfill()
        case .disconnected: isDisconnected.fulfill()
        default: break
        }
    }

    func connection(
        _ connection: VNCConnection,
        credentialFor authenticationType: VNCAuthenticationType,
        completion: @escaping (VNCCredential?) -> Void
    ) {
        completion(nil)
    }

    func connection(_ connection: VNCConnection, didResizeFramebuffer framebuffer: VNCFramebuffer) {}

    func connection(
        _ connection: VNCConnection,
        didUpdateFramebuffer framebuffer: VNCFramebuffer,
        x: UInt16, y: UInt16, width: UInt16, height: UInt16
    ) {}

    func connection(_ connection: VNCConnection, didUpdateCursor cursor: VNCCursor) {}
    func connection(_ connection: VNCConnection, didUpdateDisplays displays: [VNCScreen], shownDisplayID: UInt32) {}
}
#endif
