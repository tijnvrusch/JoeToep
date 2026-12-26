import XCTest
@testable import JoeToep

final class WebBridgeEventTests: XCTestCase {
    func testWholeSnapshotIsDecodedTogether() throws {
        let e = try XCTUnwrap(WebBridgeEvent(body: ["event": "state", "documentID": "doc1",
            "videoID": 4, "playing": true, "fullscreen": false, "pip": true, "width": 3840, "height": 2160] as [String: Any]))
        XCTAssertTrue(e.pip); XCTAssertFalse(e.fullscreen)
        XCTAssertEqual(e.width, 3840); XCTAssertEqual(e.height, 2160)
    }
    func testUnknownAndUnscopedEventsAreRejected() {
        XCTAssertNil(WebBridgeEvent(body: ["event": "unknown", "documentID": "x"]))
        XCTAssertNil(WebBridgeEvent(body: ["event": "state"]))
        XCTAssertNil(WebBridgeEvent(body: ["event": "state", "documentID": ""]))
        XCTAssertNil(WebBridgeEvent(body: "play"))
    }
    func testHostileDimensionsAreClamped() throws {
        let e = try XCTUnwrap(WebBridgeEvent(body: ["event": "state", "documentID": "x",
            "width": -10, "height": 999999] as [String: Any]))
        XCTAssertEqual(e.width, 0); XCTAssertEqual(e.height, 16384)
    }
    /// V34.3.1: de echte snelheid komt mee; onzin (reclame op 16×, stilstand, tekst) telt niet.
    func testOnlyARealSpeedIsPassedOn() throws {
        func rate(_ value: Any?) throws -> Double? {
            var body: [String: Any] = ["event": "state", "documentID": "x"]; body["rate"] = value
            return try XCTUnwrap(WebBridgeEvent(body: body)).rate
        }
        for good in [0.1, 0.25, 1, 1.05, 2.5, 4] { XCTAssertEqual(try rate(good), good) }
        for bad in [0, -1, 0.05, 4.01, 16, Double.nan, Double.infinity] as [Double] { XCTAssertNil(try rate(bad), "\(bad)") }
        XCTAssertNil(try rate(nil)); XCTAssertNil(try rate("snel"))
    }
}
