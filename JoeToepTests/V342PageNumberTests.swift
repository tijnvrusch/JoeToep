import XCTest
@testable import JoeToep

/// V34.2: elke tijd uit een webpagina moet veilig naar een heel getal kunnen (ook in de 32-bits Int van de Watch).
final class V342PageNumberTests: XCTestCase {
    func testAnyValueFromAPageBecomesASafeNumberOfSeconds() {
        XCTAssertEqual(PageNumber.seconds(83.5), 83.5)
        XCTAssertEqual(PageNumber.seconds(NSNumber(value: 12)), 12)
        let strange: [Any?] = [nil, "12", Double.nan, Double.infinity, -Double.infinity, -5.0]
        for value in strange { XCTAssertEqual(PageNumber.seconds(value), 0, "\(String(describing: value))") }
        XCTAssertLessThanOrEqual(PageNumber.seconds(1e300), Double(Int32.max))
        XCTAssertGreaterThan(PageNumber.seconds(1e300), 0)
    }
}
