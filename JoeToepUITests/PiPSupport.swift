import XCTest
#if os(iOS)
import AVKit
#endif

/// V31.2: de iPhone-simulator heeft geen PiP (en geen camera of AirPlay-kiezer). Zulke tests overslaan in plaats van
/// telkens laten falen; op een iPad-simulator of echt toestel draaien ze gewoon.
extension XCTestCase {
    func skipWithoutPiP() throws {
        #if os(iOS)
        #if targetEnvironment(simulator)
        if name.contains("Camera") || name.contains("AirPlay") { throw XCTSkip("Alleen op een echt toestel") }
        #endif
        if name.contains("PiP") || name.contains("Stress"), !AVPictureInPictureController.isPictureInPictureSupported() { throw XCTSkip("Geen PiP op dit toestel") }
        #endif
    }
}
