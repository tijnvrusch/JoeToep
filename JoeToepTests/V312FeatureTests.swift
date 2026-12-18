#if os(macOS)
import SwiftUI
import WebKit
import XCTest
@testable import JoeToep

/// V31.2 — profiel per Space (cookies gescheiden), het tabvoorbeeld in de zijbalk, en geheugen bij veel tabs.
@MainActor
final class V312FeatureTests: XCTestCase {
    private func cookies(_ store: WKWebsiteDataStore) async -> [String] { await store.httpCookieStore.allCookies().map(\.name) }

    func testSpaceProfilesKeepLoginsApart() async throws {
        let a = UUID(), b = UUID(), name = "jt-profile-test"
        let one = WebSession(privateMode: false, profile: a), two = WebSession(privateMode: false, profile: b), plain = WebSession(privateMode: false, profile: nil)
        let store = { (s: WebSession) in s.webView.configuration.websiteDataStore }
        let cookie = try XCTUnwrap(HTTPCookie(properties: [.name: name, .value: "1", .domain: "example.com", .path: "/", .expires: Date().addingTimeInterval(600)]))
        await store(one).httpCookieStore.setCookie(cookie)
        let first = await cookies(store(one)), second = await cookies(store(two)), normal = await cookies(store(plain))
        XCTAssertTrue(first.contains(name)); XCTAssertFalse(second.contains(name)); XCTAssertFalse(normal.contains(name), "lekt naar de gewone Space")
        let again = WebSession(privateMode: false, profile: a)
        let kept = await cookies(store(again)); XCTAssertTrue(kept.contains(name), "zelfde Space = zelfde login")
        for s in [one, two] { await store(s).removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) }
    }

    func testHoverPreviewRenders() throws {
        let suite = "V312." + UUID().uuidString; defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let ws = BrowserWorkspace(store: TabSessionStore(defaults: UserDefaults(suiteName: suite)!))
        ws.addTab(url: URL(string: "https://www.example.com/artikel")!); ws.selected.rename(to: "Een artikel met een wat langere titel die over twee regels loopt")
        let view = NSHostingView(rootView: TabHoverPreview(tab: ws.selected).environment(\.colorScheme, .dark).background(Color.black))
        view.frame = NSRect(origin: .zero, size: view.fittingSize); view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.fittingSize.width, 280, accuracy: 1); XCTAssertGreaterThan(view.fittingSize.height, 65, "twee regels eigen naam + adres")
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds)); view.cacheDisplay(in: view.bounds, to: rep)
        let shot = XCTAttachment(data: try XCTUnwrap(rep.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        shot.name = "tabvoorbeeld"; shot.lifetime = .keepAlways; add(shot)
    }

    /// Geheugen van de app zelf mag niet blijven groeien bij openen en sluiten van echte pagina's.
    func testMemoryStaysFlatOverManyTabs() async throws {
        let suite = "V312m." + UUID().uuidString; defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let ws = BrowserWorkspace(store: TabSessionStore(defaults: UserDefaults(suiteName: suite)!))
        func round(_ n: Int) async {
            for i in 0..<n {
                ws.addTab(url: URL(string: "https://example.com/\(i)")!)
                ws.selected.session.webView.loadHTMLString("<h1>\(i)</h1><canvas width=800 height=600></canvas>", baseURL: nil)
                try? await Task.sleep(for: .milliseconds(60)); ws.close(ws.selected)
            }
            try? await Task.sleep(for: .seconds(1.5))
        }
        await round(40); let before = Self.footprint()
        await round(120); let after = Self.footprint()
        print("JoeToep-tests: geheugen \(before) → \(after) MB na 120 tabs extra")
        XCTAssertLessThan(after - before, 60)
    }
    private static func footprint() -> Int {
        var info = task_vm_info_data_t(); var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Int(info.phys_footprint / 1_048_576)
    }
}
#endif
