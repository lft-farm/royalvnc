import XCTest
@testable import RoyalVNCKit

final class DisplayListTests: XCTestCase {
    private let recorder = Recorder()

    /// A Mac that sends the list tells a new size only there. The picture can follow in the same update.
    func testTakesNewSizeFromList() async throws {
        let connection = try makeConnection()
        let list = displayInfo2([(1, [0, 0, 1117, 1728]), (5, [-200, -1600, 800, 0])], shown: 5, width: 60, height: 30)

        try await receive([
            rectangle(encoding: 1105) + bigEndian(UInt16(list.count)) + list,
            rectangle(encoding: 0, width: 60, height: 30) + Data(repeating: 0xff, count: 60 * 30 * 4)
        ], on: connection)

        XCTAssertEqual(recorder.events, ["resized to 60x30", "displays, showing 5", "updated 60x30 of 60x30"])
        XCTAssertEqual(recorder.displays, [[
            VNCScreen(id: 1, frame: .init(x: 1600, y: 200, width: 1728, height: 1117)),
            VNCScreen(id: 5, frame: .init(x: 0, y: 0, width: 1600, height: 1000))
        ]])
    }

    /// Two displays can have the same size. Then nothing else tells that all of the picture is a different one.
    func testRequestsWholePictureWhenShownDisplayChanges() async throws {
        let connection = try makeConnection()
        let places: [(UInt32, [Int16])] = [(1, [0, 0, 40, 40]), (5, [0, 40, 40, 80])]
        var requestsWholePicture: [Bool] = []

        for shown in [UInt32.max, 5, 5, 1] {
            connection.state.incrementalUpdatesEnabled = true
            let list = displayInfo2(places, shown: shown)
            try await receive([rectangle(encoding: 1105) + bigEndian(UInt16(list.count)) + list], on: connection)
            requestsWholePicture.append(!connection.state.incrementalUpdatesEnabled)
        }

        // At first, all of the displays are shown. The picture that has been requested is the right one
        XCTAssertEqual(requestsWholePicture, [false, true, false, true])
        XCTAssertEqual(recorder.displays.count, 4)
    }

    /// The length of the list is known, so whatever is in it, the next rectangle can still be read.
    func testIgnoresListWithoutSize() async throws {
        let whole = displayInfo2([(1, [0, 0, 1117, 1728])])

        for broken in [Data(), Data(whole.prefix(19))] {
            let connection = try makeConnection()

            try await receive([
                rectangle(encoding: 1105) + bigEndian(UInt16(broken.count)) + broken,
                rectangle(encoding: 1105) + bigEndian(UInt16(whole.count)) + whole
            ], on: connection)

            XCTAssertEqual(recorder.displays.map { $0.map(\.id) }, [[1]], "\(broken.count)")
            recorder.displays = []
        }
    }

    /// Nothing else tells the new size. Without it, the picture would not fit into the framebuffer anymore.
    func testTakesSizeEvenIfDisplaysAreMalformed() async throws {
        let whole = displayInfo2([(1, [0, 0, 1117, 1728])], shown: 1, width: 60, height: 30)
        var upsideDown = whole
        upsideDown.replaceSubrange(40..<48, with: [UInt16(1117), 1728, 0, 0].flatMap(bigEndian))

        for broken in [Data(whole.dropLast()), upsideDown] {
            let connection = try makeConnection()

            try await receive([rectangle(encoding: 1105) + bigEndian(UInt16(broken.count)) + broken], on: connection)

            XCTAssertEqual(recorder.events, ["resized to 60x30", "displays, showing 1"], "\(broken.count)")
            XCTAssertEqual(recorder.displays, [[]], "\(broken.count)")
            recorder.events = []
            recorder.displays = []
        }
    }

    /// The older form does not tell how the displays are arranged, but a new size is only there, too.
    func testTakesOnlySizeFromOlderForm() async throws {
        let connection = try makeConnection()

        try await receive([
            olderDisplayInfo(width: 60, height: 30),
            rectangle(encoding: 0, width: 60, height: 30) + Data(repeating: 0xff, count: 60 * 30 * 4)
        ], on: connection)

        XCTAssertEqual(recorder.events, ["resized to 60x30", "updated 60x30 of 60x30"])
    }

    /// A framebuffer without any pixels cannot be created, and that would end the connection.
    func testKeepsFramebufferIfThereIsNoSize() async throws {
        let connection = try makeConnection()
        let list = displayInfo2([], width: 0, height: 0)

        try await receive([
            olderDisplayInfo(width: 0, height: 0),
            rectangle(encoding: 1105) + bigEndian(UInt16(list.count)) + list
        ], on: connection)

        XCTAssertEqual(recorder.events, ["displays, showing 4294967295"])
    }

    /// A Mac sends the list only if both forms are supported. Other servers do not know either of them.
    func testAsksOnlyMacsForDisplays() throws {
        let connection = try makeConnection()
        for (minorVersion, isMac) in [(UInt32(889), true), (8, false)] {
            connection.state.serverProtocolVersion = .init(majorVersion: 3, minorVersion: minorVersion)

            let encodings = try connection.orderedEncodingTypes()

            XCTAssertEqual(encodings.contains(1101), isMac)
            XCTAssertEqual(encodings.contains(1105), isMac)
        }
    }

    private func makeConnection() throws -> VNCConnection {
        let connection = VNCConnection(settings: .init(
            isDebugLoggingEnabled: false,
            hostname: "127.0.0.1",
            port: 5900,
            isShared: true,
            isScalingEnabled: false,
            useDisplayLink: false,
            inputMode: .none,
            isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit,
            frameEncodings: .default
        ))
        connection.recreateFramebuffer(size: .init(width: 40, height: 40), screens: [], pixelFormat: .init(depth: 24))
        connection.delegate = recorder
        return connection
    }

    private func receive(_ rectangles: [Data], on connection: VNCConnection) async throws {
        let framebuffer = try XCTUnwrap(connection.framebuffer)
        let reader = Reader(data: Data([0] + bigEndian(UInt16(rectangles.count)) + rectangles.joined()))

        _ = try await VNCProtocol.FramebufferUpdate.receive(
            connection: reader,
            currentFramebuffer: { connection.framebuffer ?? framebuffer },
            encodings: connection.encodings,
            logger: connection.logger
        )

        XCTAssertTrue(reader.data.isEmpty)
    }

    private func rectangle(encoding: Int32, width: UInt16 = 0, height: UInt16 = 0) -> Data {
        Data([UInt16(0), 0, width, height].flatMap(bigEndian) + bigEndian(encoding))
    }

    /// Two displays, in the older form
    private func olderDisplayInfo(width: UInt16, height: UInt16) -> Data {
        let header = Data([width, height, 0, 0, 2].flatMap(bigEndian))
        return rectangle(encoding: 1101) + header + Data(repeating: 0xff, count: 2 * 28)
    }

    /// - Parameter displays: IDs, and where the displays are arranged: top, left, bottom, right
    private func displayInfo2(
        _ displays: [(id: UInt32, place: [Int16])], shown: UInt32 = .max, width: UInt16 = 40, height: UInt16 = 40
    ) -> Data {
        var data = Data([UInt16(5), 3328, 1117, width, height].flatMap(bigEndian))
        data += bigEndian(shown) + bigEndian(UInt32(0)) + bigEndian(UInt16(displays.count))
        for display in displays {
            data += bigEndian(Double(2).bitPattern) + bigEndian(Double(1).bitPattern) + bigEndian(display.id)
            data += display.place.flatMap(bigEndian) + Data(repeating: 0x7f, count: 8 + 4 + 16)
        }
        return data
    }

    private func bigEndian<Value: FixedWidthInteger>(_ value: Value) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian, Array.init)
    }
}

private final class Reader: NetworkConnectionReading {
    private(set) var data: Data

    init(data: Data) {
        self.data = data
    }

    func read(minimumLength: Int, maximumLength: Int) async throws -> Data {
        guard data.count >= minimumLength else { throw VNCError.protocol(.invalidData) }
        defer { data = Data(data.dropFirst(maximumLength)) }
        return Data(data.prefix(maximumLength))
    }
}

private final class Recorder: VNCConnectionDelegate {
    var displays: [[VNCScreen]] = []
    var events: [String] = []

    func connection(_ connection: VNCConnection, didUpdateDisplays displays: [VNCScreen], shownDisplayID: UInt32) {
        self.displays.append(displays)
        events.append("displays, showing \(shownDisplayID)")
    }

    func connection(_ connection: VNCConnection, stateDidChange connectionState: VNCConnection.ConnectionState) {}

    func connection(
        _ connection: VNCConnection,
        credentialFor authenticationType: VNCAuthenticationType,
        completion: @escaping (VNCCredential?) -> Void
    ) {
        completion(nil)
    }

    func connection(_ connection: VNCConnection, didCreateFramebuffer framebuffer: VNCFramebuffer) {}

    func connection(_ connection: VNCConnection, didResizeFramebuffer framebuffer: VNCFramebuffer) {
        events.append("resized to \(framebuffer.size.width)x\(framebuffer.size.height)")
    }

    func connection(
        _ connection: VNCConnection, didUpdateFramebuffer framebuffer: VNCFramebuffer,
        x: UInt16, y: UInt16, width: UInt16, height: UInt16
    ) {
        events.append("updated \(width)x\(height) of \(framebuffer.size.width)x\(framebuffer.size.height)")
    }

    func connection(_ connection: VNCConnection, didUpdateCursor cursor: VNCCursor) {}
}
