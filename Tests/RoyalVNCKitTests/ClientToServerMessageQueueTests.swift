import XCTest
@testable import RoyalVNCKit

final class ClientToServerMessageQueueTests: XCTestCase {
    /// Input is enqueued by the caller's thread while the send loop dequeues on another one.
    func testKeepsEveryMessageInOrderAcrossThreads() {
        let count = 20_000
        let connection = makeConnection()

        let producer = Thread {
            for index in 0..<count {
                connection.enqueueMouseEvent(buttons: [], position: .init(x: UInt16(index), y: 0))
            }
        }
        producer.start()

        var received: [UInt16] = []
        let deadline = Date(timeIntervalSinceNow: 10)
        while received.count < count, Date() < deadline {
            guard let message = connection.clientToServerMessageQueue.dequeue() else { continue }
            received.append((message as? VNCProtocol.PointerEvent)?.xPosition ?? .max)
        }

        XCTAssertEqual(received, (0..<count).map { UInt16($0) })
    }

    /// Even a client that does not send any input has to be able to ask for the screen.
    func testRequestsRegionInOrderWithInput() throws {
        for inputMode in [VNCConnection.Settings.InputMode.none, .forwardKeyboardShortcutsIfNotInUseLocally] {
            let connection = makeConnection(inputMode: inputMode)

            connection.keyDown(.init(0x71))
            connection.requestFramebufferUpdate(x: 1, y: 2, width: 3, height: 0x0405)

            if inputMode != .none {
                XCTAssertTrue(connection.clientToServerMessageQueue.dequeue() is VNCProtocol.KeyEvent)
            }
            let request = try XCTUnwrap(
                connection.clientToServerMessageQueue.dequeue() as? VNCProtocol.FramebufferUpdateRequest
            )
            XCTAssertEqual([UInt8](request.data), [3, 0, 0, 1, 0, 2, 0, 3, 4, 5])
            XCTAssertNil(connection.clientToServerMessageQueue.dequeue())
        }
    }

    /// Choosing a display only changes what is shown, so a client that does not send any input can do it, too.
    func testChoosesDisplayInOrder() throws {
        for inputMode in [VNCConnection.Settings.InputMode.none, .forwardKeyboardShortcutsIfNotInUseLocally] {
            let connection = makeConnection(inputMode: inputMode)
            connection.state.serverProtocolVersion = .init(majorVersion: 3, minorVersion: 889)

            connection.showDisplay(id: 0x01020304)
            connection.showAllDisplays()

            let one = try XCTUnwrap(connection.clientToServerMessageQueue.dequeue() as? VNCProtocol.SetDisplay)
            XCTAssertEqual([UInt8](one.data), [0x0d, 0, 0, 0, 1, 2, 3, 4])
            let all = try XCTUnwrap(connection.clientToServerMessageQueue.dequeue() as? VNCProtocol.SetDisplay)
            XCTAssertEqual([UInt8](all.data), [0x0d, 1, 0, 0, 0, 0, 0, 0])
            XCTAssertNil(connection.clientToServerMessageQueue.dequeue())
        }
    }

    /// Other servers cannot tell where a message that they do not know ends.
    func testChoosesDisplayOnlyOfMac() {
        let connection = makeConnection()
        connection.state.serverProtocolVersion = .init(majorVersion: 3, minorVersion: 8)

        connection.showDisplay(id: 1)
        connection.showAllDisplays()

        XCTAssertNil(connection.clientToServerMessageQueue.dequeue())
    }

    private func makeConnection(
        inputMode: VNCConnection.Settings.InputMode = .forwardKeyboardShortcutsIfNotInUseLocally
    ) -> VNCConnection {
        VNCConnection(settings: .init(
            isDebugLoggingEnabled: false,
            hostname: "127.0.0.1",
            port: 5900,
            isShared: true,
            isScalingEnabled: false,
            useDisplayLink: false,
            inputMode: inputMode,
            isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit,
            frameEncodings: .default
        ))
    }
}
