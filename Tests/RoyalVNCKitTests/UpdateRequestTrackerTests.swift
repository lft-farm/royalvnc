import XCTest
@testable import RoyalVNCKit

final class UpdateRequestTrackerTests: XCTestCase {
    private let tracker = UpdateRequestTracker()

    func testRepeatsRequestForChangesUntilAnswered() {
        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 10), "Nothing has been requested yet")

        tracker.didSend(request(incremental: true, width: 30), at: 10)

        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 10.04))
        XCTAssertEqual(tracker.takeOverdueRequest(repeats: true, at: 10.06)?.data, request(incremental: true, width: 30).data)
        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 10.1), "The repeated request gets as much time")
        XCTAssertNotNil(tracker.takeOverdueRequest(repeats: true, at: 10.12))

        tracker.willReceiveUpdate()
        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 20), "The update can take long to receive")
        tracker.didReceiveUpdate()
        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 20), "The next request has not been sent yet")

        tracker.didSend(request(incremental: true), at: 20)
        XCTAssertNotNil(tracker.takeOverdueRequest(repeats: true, at: 20.06))
    }

    /// Asking for changes instead would replace the request, and most of the picture would never arrive.
    func testRepeatsRequestForRegionUnchangedAndLater() {
        tracker.didSend(request(incremental: true), at: 10)
        tracker.didSend(request(incremental: false, width: 30), at: 10)

        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 10.9))
        XCTAssertEqual(tracker.takeOverdueRequest(repeats: true, at: 11.1)?.data, request(incremental: false, width: 30).data)
        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 12))
    }

    /// The queue can still be sending while an update is received.
    func testDoesNotRepeatRequestSentWhileReceiving() {
        tracker.willReceiveUpdate()
        tracker.didSend(request(incremental: false), at: 10)

        XCTAssertNil(tracker.takeOverdueRequest(repeats: true, at: 20))
    }

    /// The answer to a repeated request can arrive right after the whole picture has been requested.
    func testPostponesRequestForChangesAfterRegion() {
        XCTAssertFalse(tracker.postpone(request(incremental: true), at: 9))

        tracker.didSend(request(incremental: false, width: 30), at: 10)
        XCTAssertFalse(tracker.postpone(request(incremental: false), at: 10.01), "Another region does not depend on it")
        XCTAssertTrue(tracker.postpone(request(incremental: true), at: 10.01))

        XCTAssertNil(tracker.takeOverdueRequest(repeats: false, at: 10.04))
        XCTAssertEqual(tracker.takeOverdueRequest(repeats: false, at: 10.06)?.data, request(incremental: true).data)
        XCTAssertNil(tracker.takeOverdueRequest(repeats: false, at: 20), "It is only sent once unless it can be dropped")
        XCTAssertFalse(tracker.postpone(request(incremental: true), at: 10.06))
    }

    func testForgetsPostponedRequestOnceUpdateArrives() {
        tracker.didSend(request(incremental: false), at: 10)
        XCTAssertTrue(tracker.postpone(request(incremental: true), at: 10.01))
        tracker.willReceiveUpdate()
        XCTAssertNil(tracker.takeOverdueRequest(repeats: false, at: 10.06))
        tracker.didReceiveUpdate()

        XCTAssertNil(tracker.takeOverdueRequest(repeats: false, at: 10.06))
    }

    /// The receive loop can request the whole picture after an older request has been taken, but before that one is sent.
    func testFindsRegionRequestedAfterRepeatedRequest() {
        tracker.didSend(request(incremental: false), at: 10)
        tracker.didSend(request(incremental: true), at: 11)
        XCTAssertNotNil(tracker.takeOverdueRequest(repeats: true, at: 12))
        XCTAssertNil(tracker.regionRequest(sentAfter: 12))

        tracker.didSend(request(incremental: false, width: 30), at: 12.01)
        XCTAssertTrue(tracker.postpone(request(incremental: true), at: 12.02))
        XCTAssertEqual(tracker.regionRequest(sentAfter: 12)?.data, request(incremental: false, width: 30).data)

        XCTAssertNotNil(tracker.takeOverdueRequest(repeats: true, at: 13))
        tracker.didReceiveUpdate()
        tracker.didSend(request(incremental: false), at: 14)
        XCTAssertNotNil(tracker.takeOverdueRequest(repeats: true, at: 15.1))
        XCTAssertNil(tracker.regionRequest(sentAfter: 15.1), "The repeated request itself does not count")
    }

    private func request(incremental: Bool, width: UInt16 = 40) -> VNCProtocol.FramebufferUpdateRequest {
        .init(incremental: incremental, xPosition: 0, yPosition: 0, width: width, height: 40)
    }
}
