import XCTest
@testable import JoeToep

/// V34.2 — regels voor geluid zonder iOS-klassen (draait ook met Scripts/linux_swift_tests.sh).
final class V342InterruptionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testWebKitsEigenWisselVlakNaDeStartIsGeenTelefoontje() {
        var f = InterruptionFilter()
        XCTAssertFalse(f.began(startedAt: start, at: start.addingTimeInterval(0.4)))
        XCTAssertFalse(f.ended(), "het einde daarvan hoort er ook bij")
        XCTAssertTrue(f.began(startedAt: start, at: start.addingTimeInterval(60)), "daarna telt een telefoontje gewoon")
        XCTAssertTrue(f.ended())
    }
    /// iOS belooft niet dat elk begin ook een einde krijgt. Bleef het einde van WebKit's eigen wissel uit, dan werd het einde van
    /// het volgende telefoontje ingeslikt: de video ging niet verder en de pagina dacht dat het gesprek nog liep.
    func testNaEenTelefoontjeGaatDeVideoVerderOokAlsEerderEenEindeUitbleef() {
        var f = InterruptionFilter()
        XCTAssertFalse(f.began(startedAt: start, at: start.addingTimeInterval(0.4)))   // geen einde
        XCTAssertTrue(f.began(startedAt: start, at: start.addingTimeInterval(60)))
        XCTAssertTrue(f.ended(), "dit is het einde van het telefoontje")
    }
}
