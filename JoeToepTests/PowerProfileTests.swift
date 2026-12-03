// V27 — Unit tests voor de batterij-/prestatieprofielen (pure logica).
import XCTest
@testable import JoeToep

final class PowerProfileTests: XCTestCase {
    typealias S = PowerLogic.DeviceState

    func testAutomaticFollowsBatteryAndCharging() {
        XCTAssertEqual(PowerLogic.effectiveProfile(.automatic, S(batteryLevel: 0.9)), .performance)
        XCTAssertEqual(PowerLogic.effectiveProfile(.automatic, S(batteryLevel: 0.5)), .balanced)
        XCTAssertEqual(PowerLogic.effectiveProfile(.automatic, S(batteryLevel: 0.2)), .batterySaver)
        XCTAssertEqual(PowerLogic.effectiveProfile(.automatic, S(batteryLevel: 0.1)), .ultraSaver)
        XCTAssertEqual(PowerLogic.effectiveProfile(.automatic, S(batteryLevel: 0.1, charging: true)), .performance)
        XCTAssertEqual(PowerLogic.effectiveProfile(.automatic, S()), .performance)   // geen batterij
        XCTAssertEqual(PowerLogic.effectiveProfile(.automatic, S(batteryLevel: 0.9, lowPowerMode: true)), .batterySaver)
    }

    func testHeatOverridesExceptCustom() {
        XCTAssertEqual(PowerLogic.effectiveProfile(.performance, S(thermal: 2)), .balanced)
        XCTAssertEqual(PowerLogic.effectiveProfile(.balanced, S(thermal: 3)), .ultraSaver)
        XCTAssertEqual(PowerLogic.effectiveProfile(.custom, S(thermal: 3)), .custom)
    }

    func testQualityCap() {
        XCTAssertEqual(PowerLogic.cap(.p2160, to: .p720), .p720)
        XCTAssertEqual(PowerLogic.cap(.p480, to: .p720), .p480)
        XCTAssertEqual(PowerLogic.cap(.automatic, to: .p1080), .p1080)
        XCTAssertEqual(PowerLogic.cap(.p1440, to: .automatic), .p1440)
    }

    func testCustomIsClampedAndUsed() {
        var t = PowerLogic.preset(.balanced); t.keepAliveSeconds = 9999
        let r = PowerLogic.tuning(chosen: .custom, custom: t, state: S())
        XCTAssertEqual(r.profile, .custom)
        XCTAssertEqual(r.tuning.keepAliveSeconds, 600)
        XCTAssertEqual(PowerLogic.preset(.ultraSaver).keepAliveSeconds, 0)
    }

    func testNewSpacesGetDistinctNames() {
        var spaces: [BrowserSpace] = []
        for _ in 0..<3 { spaces.append(SpaceLogic.makeSpace(named: "New Space", existing: spaces)) }
        XCTAssertEqual(spaces.map(\.name), ["New Space", "New Space 2", "New Space 3"])
    }
}
