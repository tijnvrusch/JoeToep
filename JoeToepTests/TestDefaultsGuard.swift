import Foundation
import XCTest

/// V29 — De tests draaien in de app zelf en delen op de Mac dus de instellingen van Tijns echte JoeToep.
/// Deze bewaker legt alles vast vóór de eerste test en zet het na de laatste terug. Stopte een testrun halverwege
/// (crash, afgebroken), dan wordt bij de volgende start eerst de bewaarde kopie hersteld.
@objc(TestDefaultsGuard)
final class TestDefaultsGuard: NSObject, XCTestObservation {
    private let backup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("test-defaults-backup.plist")
    private var domain: String { Bundle.main.bundleIdentifier ?? "nl.tijn.JoeToep" }

    override init() {
        super.init()
        // Alleen een recente achtergebleven kopie (afgebroken run) terugzetten, nooit een oude.
        let age = (try? backup.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { -$0.timeIntervalSinceNow } ?? .infinity
        if age < 6 * 3600, let left = NSDictionary(contentsOf: backup) as? [String: Any] { UserDefaults.standard.setPersistentDomain(left, forName: domain) }
        try? FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        (UserDefaults.standard.persistentDomain(forName: domain).map { $0 as NSDictionary } ?? [:]).write(to: backup, atomically: true)
        XCTestObservationCenter.shared.addTestObserver(self)
    }
    func testBundleDidFinish(_ testBundle: Bundle) {
        guard let saved = NSDictionary(contentsOf: backup) as? [String: Any] else { return }
        UserDefaults.standard.setPersistentDomain(saved, forName: domain)
        UserDefaults.standard.synchronize()
        try? FileManager.default.removeItem(at: backup)
    }
}

final class TestDefaultsGuardTests: XCTestCase {
    func testGuardIsActive() { XCTAssertTrue(Bundle(for: TestDefaultsGuard.self).principalClass === TestDefaultsGuard.self) }
}
