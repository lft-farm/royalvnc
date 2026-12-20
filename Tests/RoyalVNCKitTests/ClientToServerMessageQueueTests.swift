import XCTest
@testable import RoyalVNCKit

final class ClientToServerMessageQueueTests: XCTestCase {
    /// Input is enqueued by the caller's thread while the send loop dequeues on another one.
    func testKeepsEveryMessageInOrderAcrossThreads() {
        let count = 20_000
        let connection = VNCConnection(settings: .init(
            isDebugLoggingEnabled: false,
            hostname: "127.0.0.1",
            port: 5900,
            isShared: true,
            isScalingEnabled: false,
            useDisplayLink: false,
            inputMode: .forwardKeyboardShortcutsIfNotInUseLocally,
            isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit,
            frameEncodings: .default
        ))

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
}
