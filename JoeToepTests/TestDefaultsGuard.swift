import Foundation
import XCTest
@testable import JoeToep
#if os(macOS)
import AppKit
#endif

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
        #if os(macOS)
        // Na het starten, want AppKit zet bij het starten zijn eigen afhandeling neer.
        DispatchQueue.main.async {
            NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(Self.ignoreQuit(_:reply:)),
                forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication))
        }
        #endif
    }
    #if os(macOS)
    /// V31.1: Dock-hulpjes (DockDoor Pro: "afsluiten na het laatste venster") sturen de testapp een stopopdracht zodra
    /// tests vensters sluiten. Dat brak de hele run af. Alleen in de testapp negeren we die opdracht; de echte app niet.
    @objc private func ignoreQuit(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? 0
        print("JoeToep-tests: stopopdracht van proces \(pid) genegeerd")
    }
    #endif
    func testBundleDidFinish(_ testBundle: Bundle) {
        guard let saved = NSDictionary(contentsOf: backup) as? [String: Any] else { return }
        UserDefaults.standard.setPersistentDomain(saved, forName: domain)
        UserDefaults.standard.synchronize()
        try? FileManager.default.removeItem(at: backup)
    }
}

final class TestDefaultsGuardTests: XCTestCase {
    #if os(macOS)
    /// V33: een achtergebleven kopie wordt één keer hersteld en daarna opgeruimd, zodat hij nooit nieuwere tabs overschrijft.
    @MainActor func testAbortedRunIsRestoredOnlyOnce() throws {
        let domain = "v33guard-" + UUID().uuidString, file = FileManager.default.temporaryDirectory.appendingPathComponent(domain + ".plist")
        defer { UserDefaults.standard.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: file) }
        (["tabs": "oud"] as NSDictionary).write(to: file, atomically: true)
        JoeToepApp.finishAbortedTestRun(testing: true, file: file, domain: domain)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "tijdens een test blijft de kopie staan")
        JoeToepApp.finishAbortedTestRun(testing: false, file: file, domain: domain)
        XCTAssertEqual(UserDefaults.standard.persistentDomain(forName: domain)?["tabs"] as? String, "oud")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        UserDefaults.standard.setPersistentDomain(["tabs": "nieuw"], forName: domain)
        JoeToepApp.finishAbortedTestRun(testing: false, file: file, domain: domain)
        XCTAssertEqual(UserDefaults.standard.persistentDomain(forName: domain)?["tabs"] as? String, "nieuw")
    }
    #endif
    func testGuardIsActive() { XCTAssertTrue(Bundle(for: TestDefaultsGuard.self).principalClass === TestDefaultsGuard.self) }
}
