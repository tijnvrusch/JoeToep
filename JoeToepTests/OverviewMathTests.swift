import XCTest
@testable import JoeToep

/// V34.1 — omhoog vegen naar het tabbladoverzicht, tegen de cijfers die bij Safari gemeten zijn.
final class OverviewMathTests: XCTestCase {
    private let page = OverviewPose(x: 201, y: 437, width: 402, height: 874)
    func testScaleMatchesSafari() {
        for (up, s) in [(40.0, 0.970), (80, 0.891), (91, 0.871), (142, 0.781), (203, 0.667), (314, 0.552), (426, 0.488), (593, 0.433)] {
            XCTAssertEqual(OverviewMath.scale(up: up), s, accuracy: s * 0.022, "\(up)")
        }
        XCTAssertEqual(OverviewMath.dragged(page, up: 15, dx: 0).width, 402)
        let p = OverviewMath.dragged(page, up: 110, dx: 25)
        XCTAssertEqual(p.x, 226); XCTAssertEqual(p.y, 407, accuracy: 0.01)
    }
    func testLandingFromRestMatchesSafari() {
        let widths = [343.0, 300, 253, 218, 194, 182, 176]   // elke 50 ms; het eerste beeld kwam ± 15 ms na het loslaten
        for (i, w) in widths.enumerated() {
            XCTAssertEqual(OverviewSpring.release.state(at: Double(i + 1) * 0.05 - 0.015, from: 358, to: 177).value, w, accuracy: 6)
        }
    }
    func testVelocityIsTheDerivative() {
        for spring in [OverviewSpring.open, .release, .close, .back] {
            for t in [0.0, 0.05, 0.2] {
                let a = spring.state(at: t, from: 400, to: 170, velocity: -900), b = spring.state(at: t + 1e-6, from: 400, to: 170, velocity: -900)
                XCTAssertEqual(a.velocity, (b.value - a.value) / 1e-6, accuracy: 0.5)
            }
        }
    }
    /// Halverwege een andere kant op: zelfde plek en zelfde vaart, dus geen sprong.
    func testInterruptingDoesNotJump() {
        let card = OverviewPose(x: 104, y: 300, width: 175, height: 213, radius: 18)
        let a = OverviewFlight(from: page, to: card, spring: .open)
        let b = OverviewFlight(from: a.pose(at: 0.1), to: page, velocity: a.velocity(at: 0.1), spring: .close)
        XCTAssertLessThan(b.pose(at: 0).distance(to: a.pose(at: 0.1)), 1e-6)
        XCTAssertEqual(b.velocity(at: 0).width, a.velocity(at: 0.1).width, accuracy: 1e-6)
        XCTAssertLessThan(b.pose(at: b.duration).distance(to: page), 0.5)
        XCTAssertLessThan(a.duration, 0.7)
    }
    func testRelease() {
        XCTAssertFalse(OverviewMath.opens(up: 40, speed: 0)); XCTAssertTrue(OverviewMath.opens(up: 80, speed: 0))
        XCTAssertTrue(OverviewMath.opens(up: 66, speed: 940)); XCTAssertTrue(OverviewMath.opens(up: 25, speed: 300))
        XCTAssertFalse(OverviewMath.opens(up: 200, speed: -600), "terug naar beneden gegooid")
    }
    func testAxis() {
        XCTAssertEqual(OverviewMath.axis(dx: 3, dy: -12), .up); XCTAssertEqual(OverviewMath.axis(dx: -14, dy: -6), .sideways)
        XCTAssertEqual(OverviewMath.axis(dx: 11, dy: -11), .undecided); XCTAssertEqual(OverviewMath.axis(dx: 22, dy: -23), .up)
        XCTAssertEqual(OverviewMath.axis(dx: 2, dy: 40), .undecided)
    }
}
