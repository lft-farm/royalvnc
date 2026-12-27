#if canImport(Darwin)
import Darwin
import XCTest
@testable import RoyalVNCKit

final class DroppedUpdateRequestTests: XCTestCase {
    /// While a Mac shows one display, changes on another one make it drop the request. Without another one, nothing would ever arrive again.
    func testRepeatsRequestWhileOneDisplayIsShown() throws {
        let mac = try DroppingMac(shownDisplay: 5)
        let connection = makeConnection(port: mac.port)
        connection.connect()
        defer { connection.disconnect() }

        // The picture is requested again after the list, since it shows another display from then on
        XCTAssertEqual(mac.waitForRequests(count: 5), [.wholePicture, .wholePicture, .changes, .changes, .changes])
    }

    /// All changes are part of the picture then, so the request stays valid until there is one.
    func testSendsSingleRequestWhileAllDisplaysAreShown() throws {
        let mac = try DroppingMac(shownDisplay: .max)
        let connection = makeConnection(port: mac.port)
        connection.connect()
        defer { connection.disconnect() }

        XCTAssertEqual(mac.waitForRequests(count: 2), [.wholePicture, .changes])
        XCTAssertEqual(mac.waitForRequests(count: 3, timeout: 0.3), [.wholePicture, .changes])
    }

    /// On a slow network, a large update arrives for much longer than it takes to repeat a request.
    func testDoesNotRepeatRequestWhileUpdateArrives() throws {
        let mac = try DroppingMac(shownDisplay: 5, behavior: .answersChangesSlowly)
        let connection = makeConnection(port: mac.port)
        connection.connect()
        defer { connection.disconnect() }

        XCTAssertEqual(mac.waitForRequests(count: 4), [.wholePicture, .wholePicture, .changes, .changes])
    }

    /// A repeated request can cross the answer to the first one. The answer to it then arrives while the picture is still awaited.
    func testLeavesTimeToAnswerRequestForWholePicture() throws {
        let expected: [UInt32: [DroppingMac.Request]] = [
            5: [.wholePicture, .wholePicture, .changes],
            .max: [.wholePicture, .changes]
        ]
        for (shownDisplay, requests) in expected {
            let mac = try DroppingMac(shownDisplay: shownDisplay, behavior: .sendsChangesBeforePicture)
            let connection = makeConnection(port: mac.port)
            connection.connect()
            defer { connection.disconnect() }

            XCTAssertEqual(mac.waitForRequests(count: requests.count), requests)
        }
    }

    private func makeConnection(port: UInt16) -> VNCConnection {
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
        ))
    }
}

/// Sends the picture whenever all of it is requested, but usually drops every request for changes.
private final class DroppingMac: @unchecked Sendable {
    enum Request { case wholePicture, changes, tooEarly }
    enum Behavior { case dropsChanges, answersChangesSlowly, sendsChangesBeforePicture }

    private struct HungUp: Error {}

    let port: UInt16

    private let listener: Int32
    private let shownDisplay: UInt32
    private let behavior: Behavior
    private let condition = NSCondition()
    private var requests: [Request] = []

    init(shownDisplay: UInt32, behavior: Behavior = .dropsChanges) throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        let isListening = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && listen(listener, 1) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        guard isListening else { throw POSIXError(.EADDRNOTAVAIL) }
        self.listener = listener
        self.shownDisplay = shownDisplay
        self.behavior = behavior
        port = UInt16(bigEndian: address.sin_port)

        Thread { [self] in
            let peer = accept(listener, nil, nil)
            var isOn: Int32 = 1 // The connection can end while the picture is sent
            setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &isOn, socklen_t(MemoryLayout<Int32>.size))
            try? serve(peer)
            close(peer)
            close(listener)
        }.start()
    }

    /// Everything that has been requested, as soon as there are `count` requests, but after `timeout` at the latest
    func waitForRequests(count: Int, timeout: TimeInterval = 5) -> [Request] {
        let deadline = Date(timeIntervalSinceNow: timeout)
        return condition.withLock {
            while requests.count < count, condition.wait(until: deadline) {}
            return requests
        }
    }

    private func serve(_ peer: Int32) throws {
        try send(Array("RFB 003.889\n".utf8), to: peer)
        _ = try read(12, from: peer)
        try send([1, 1], to: peer) // There is one way to log in: without a password
        _ = try read(1, from: peer)
        try send([0, 0, 0, 0], to: peer)
        _ = try read(1, from: peer)
        try send([0, 40, 0, 40, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0, 0, 0, 0, 0], to: peer)

        while true {
            switch try read(1, from: peer)[0] {
            case 0:
                _ = try read(19, from: peer)
            case 2:
                let count = try read(3, from: peer)
                _ = try read(4 * (Int(count[1]) << 8 + Int(count[2])), from: peer)
            case 3:
                let isIncremental = try read(9, from: peer)[0] != 0
                note(isIncremental ? .changes : .wholePicture)
                if !isIncremental {
                    if behavior == .sendsChangesBeforePicture {
                        try send([0, 0, 0, 1] + picture(size: 1), to: peer)
                        noteRequestSent(by: peer, within: 0.02)
                    }
                    try send(update, to: peer)
                } else if behavior == .answersChangesSlowly {
                    try send(Array(update.prefix(1000)), to: peer)
                    noteRequestSent(by: peer, within: 0.2)
                    try send(Array(update.dropFirst(1000)), to: peer)
                }
            default:
                throw HungUp()
            }
        }
    }

    private func noteRequestSent(by peer: Int32, within time: TimeInterval) {
        let start = ProcessInfo.processInfo.systemUptime
        var next = pollfd(fd: peer, events: Int16(POLLIN), revents: 0)
        guard poll(&next, 1, Int32(time * 1000)) != 0 else { return }
        // On a busy computer, this can take longer than requested
        if ProcessInfo.processInfo.systemUptime - start < time { note(.tooEarly) }
    }

    private func note(_ request: Request) {
        condition.withLock {
            requests.append(request)
            condition.broadcast()
        }
    }

    /// The list of the displays, followed by the picture
    private var update: [UInt8] {
        let shown = withUnsafeBytes(of: shownDisplay.bigEndian, Array.init)
        let list = [0, 5, 0, 40, 0, 40, 0, 40, 0, 40] + shown + [0, 0, 0, 0, 0, 0]
        return [0, 0, 0, 2]
            + [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 81, 0, UInt8(list.count)] + list
            + picture(size: 40)
    }

    private func picture(size: Int) -> [UInt8] {
        [0, 0, 0, 0, 0, UInt8(size), 0, UInt8(size), 0, 0, 0, 0] + [UInt8](repeating: 0xff, count: size * size * 4)
    }

    private func send(_ bytes: [UInt8], to peer: Int32) throws {
        guard Darwin.send(peer, bytes, bytes.count, 0) == bytes.count else { throw HungUp() }
    }

    private func read(_ count: Int, from peer: Int32) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        guard count == 0 || recv(peer, &bytes, count, MSG_WAITALL) == count else { throw HungUp() }
        return bytes
    }
}
#endif
