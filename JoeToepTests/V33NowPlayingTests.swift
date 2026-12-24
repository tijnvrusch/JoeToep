#if os(macOS)
import SwiftUI
import XCTest
@testable import JoeToep

/// V33 — de speler in de zijbalk volgt het afspelen van élke tab, en tekent zichzelf niet eindeloos opnieuw.
/// (Een eerdere versie wisselde zichzelf oneindig om: de app hing zodra een video begon.)
@MainActor
final class V33NowPlayingTests: XCTestCase {
    private var suite = ""
    override func setUp() async throws { suite = "v33n-" + UUID().uuidString }
    override func tearDown() async throws { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    private func workspace() -> BrowserWorkspace { BrowserWorkspace(store: TabSessionStore(defaults: UserDefaults(suiteName: suite)!)) }
    private func settle(_ ms: Int = 120) async { try? await Task.sleep(for: .milliseconds(ms)) }

    func testFollowsEveryTab() async {
        let ws = workspace(); ws.addTab(url: nil); ws.addTab(url: nil)
        let first = ws.tabs[0], last = ws.tabs[ws.tabs.count - 1], playing = PlayingTabs(ws)
        await settle(); XCTAssertTrue(playing.ids.isEmpty)
        first.session.simulatePlayingForTests(true); await settle(); XCTAssertEqual(playing.ids, [first.id])
        last.session.simulatePlayingForTests(true); await settle(); XCTAssertEqual(playing.ids, [first.id, last.id])
        first.session.simulatePlayingForTests(false); await settle(); XCTAssertEqual(playing.ids, [last.id])
        ws.addTab(url: nil); let fresh = ws.selected   // ook een tab die er later bij komt
        fresh.session.simulatePlayingForTests(true); await settle(); XCTAssertEqual(playing.ids, [last.id, fresh.id])
        ws.close(last); await settle(); XCTAssertEqual(playing.ids, [fresh.id])
    }

    func testCardSettlesWhenPlaybackStartsAndStops() async {
        let ws = workspace(); ws.addTab(url: nil); let tab = ws.tabs[0]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SidebarNowPlaying(workspace: ws)); window.orderBack(nil)
        defer { window.close() }
        await settle(300)
        // Bij een lus komt de hoofdthread nooit meer vrij: dan stopt deze bewaker de test met een duidelijke melding.
        let guardian = DispatchWorkItem { fatalError("de speler in de zijbalk tekent zichzelf eindeloos opnieuw") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: guardian)
        for on in [true, false, true, false, true] { tab.session.simulatePlayingForTests(on); await settle(150) }
        let before = cpu(); await settle(1000); let used = cpu() - before
        guardian.cancel()
        XCTAssertLessThan(used, 0.5, "te veel rekenwerk terwijl er niets verandert")
    }
    private func cpu() -> Double {
        var t = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
        return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
    }
}
#endif
