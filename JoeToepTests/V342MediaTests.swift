// V34.2: geluid en video, zonder scherm te testen.
import XCTest
@testable import JoeToep

@MainActor
final class V342MediaTests: XCTestCase {
    /// "Audio Only", "Loop" en de volumeboost horen bij één tab. Sluit je die, dan mag een volgende tab ze niet erven;
    /// die liet dan zijn video zwart zien.
    func testEenNieuweTabErftGeenMediaExtrasVanEenGeslotenTab() {
        for ronde in 1...40 {
            autoreleasepool {
                let session = WebSession(privateMode: true)
                XCTAssertEqual(MediaExtras.shared.state(for: session), .init(), "ronde \(ronde): een verse tab begint schoon")
                MediaExtras.shared.toggleAudioOnly(on: session)
                XCTAssertTrue(MediaExtras.shared.state(for: session).audioOnly)
                session.closeTab()
            }
        }
    }
}
