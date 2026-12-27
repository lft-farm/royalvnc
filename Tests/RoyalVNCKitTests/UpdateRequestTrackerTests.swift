import XCTest
@testable import RoyalVNCKit

final class UpdateRequestTrackerTests: XCTestCase {
    private let tracker = UpdateRequestTracker()

    func testRepeatsRequestForChangesUntilAnswered() {
        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 10), "Nothing has been requested yet")

        tracker.willSend(request(incremental: true, width: 30), at: 10)

        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 10.04))
        XCTAssertEqual(tracker.takeOverdueRequest(repeats: true, at: 10.06)?.request.data, request(incremental: true, width: 30).data)
        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 10.1), "The repeated request gets as much time")
        XCTAssertNotNil(tracker.takeOverdueRequest(repeats: true, at: 10.12))

        tracker.willReceiveUpdate()
        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 20), "The update can take long to receive")
        tracker.didReceiveUpdate()
        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 20), "The next request has not been sent yet")

        tracker.willSend(request(incremental: true), at: 20)
        XCTAssertNotNil(tracker.takeOverdueRequest(repeats: true, at: 20.06))
    }

    /// Asking for changes instead would replace the request, and most of the picture would never arrive.
    func testRepeatsRequestForRegionUnchangedAndLater() {
        tracker.willSend(request(incremental: true), at: 10)
        tracker.willSend(request(incremental: false, width: 30), at: 10)

        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 10.9))
        XCTAssertEqual(tracker.takeOverdueRequest(repeats: true, at: 11.1)?.request.data, request(incremental: false, width: 30).data)
        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 12))
    }

    /// The queue can still be sending while an update is received.
    func testDoesNotRepeatRequestSentWhileReceiving() {
        tracker.willReceiveUpdate()
        tracker.willSend(request(incremental: false), at: 10)

        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 20))
    }

    /// The answer to a repeated request can arrive right after the whole picture has been requested.
    func testPostponesRequestForChangesAfterRegion() {
        XCTAssertNotNil(tracker.willSend(request(incremental: true), at: 9))

        tracker.willSend(request(incremental: false, width: 30), at: 10)
        XCTAssertNotNil(tracker.willSend(request(incremental: false), at: 10.01), "Another region does not depend on it")
        XCTAssertNil(tracker.willSend(request(incremental: true), at: 10.01))

        XCTAssertNil(tracker.takeOverdueRequest(repeats: false, at: 10.04))
        XCTAssertEqual(tracker.takeOverdueRequest(repeats: false, at: 10.06)?.request.data, request(incremental: true).data)
        XCTAssertNil(tracker.takeOverdueRequest(repeats: false, at: 20), "It is only sent once unless it can be dropped")
        XCTAssertNotNil(tracker.willSend(request(incremental: true), at: 10.06))
    }

    func testForgetsPostponedRequestOnceUpdateArrives() {
        tracker.willSend(request(incremental: false), at: 10)
        XCTAssertNil(tracker.willSend(request(incremental: true), at: 10.01))
        tracker.willReceiveUpdate()
        XCTAssertNil(tracker.takeOverdueRequest(repeats: false, at: 10.06))
        tracker.didReceiveUpdate()

        XCTAssertNil(tracker.takeOverdueRequest(repeats: false, at: 10.06))
    }

    /// A Mac may never answer a request for a region outside of its picture.
    func testKeepsPostponedRequestAfterAnotherRegion() {
        tracker.willSend(request(incremental: false), at: 10)
        XCTAssertNil(tracker.willSend(request(incremental: true, width: 30), at: 10.01))
        tracker.willSend(request(incremental: false), at: 10.02)

        XCTAssertNil(tracker.takeOverdueRequest(repeats: false, at: 10.06), "The other region gets as much time")
        XCTAssertEqual(tracker.takeOverdueRequest(repeats: false, at: 10.08)?.request.data, request(incremental: true, width: 30).data)
    }

    func testTellsTimeUntilNextRequest() {
        XCTAssertEqual(tracker.timeUntilNextRequest(at: 10), 0)
        tracker.willSend(request(incremental: true), at: 10)
        XCTAssertEqual(tracker.timeUntilNextRequest(at: 10), 0)

        tracker.willSend(request(incremental: false), at: 10)
        XCTAssertEqual(tracker.timeUntilNextRequest(at: 10.02), 0.03, accuracy: 0.001)
        XCTAssertEqual(tracker.timeUntilNextRequest(at: 10.06), 0)
    }

    /// Both loops send requests. One of them can be interrupted between taking a request and sending it.
    func testFindsRegionRequestedAfterOlderRequest() throws {
        let older = try XCTUnwrap(tracker.willSend(request(incremental: true), at: 10))
        XCTAssertNil(tracker.regionRequest(after: older, at: 10))

        let region = try XCTUnwrap(tracker.willSend(request(incremental: false, width: 30), at: 10.01))
        XCTAssertNil(tracker.willSend(request(incremental: true), at: 10.02))
        let newer = try XCTUnwrap(tracker.regionRequest(after: older, at: 10.04))
        XCTAssertEqual(newer.request.data, request(incremental: false, width: 30).data)
        XCTAssertNil(tracker.takeOverdueRequest(repeats: false, at: 10.08), "The Mac gets as much time again")
        XCTAssertNotNil(tracker.takeOverdueRequest(repeats: false, at: 10.1))

        XCTAssertNil(tracker.regionRequest(after: region))
        XCTAssertNil(tracker.regionRequest(after: newer), "Sending it again does not count, or both loops would go on forever")
    }

    func testFindsRegionRequestedAfterRepeatedRequest() throws {
        tracker.willSend(request(incremental: false, width: 20), at: 10)
        let repeated = try XCTUnwrap(tracker.takeOverdueRequest(repeats: true, at: 11.1))
        XCTAssertNil(tracker.regionRequest(after: repeated), "The repeated request itself does not count")

        tracker.willSend(request(incremental: false, width: 30), at: 11.2)
        XCTAssertEqual(tracker.regionRequest(after: repeated)?.request.data, request(incremental: false, width: 30).data)
    }

    private func request(incremental: Bool, width: UInt16 = 40) -> VNCProtocol.FramebufferUpdateRequest {
        .init(incremental: incremental, xPosition: 0, yPosition: 0, width: width, height: 40)
    }
}
