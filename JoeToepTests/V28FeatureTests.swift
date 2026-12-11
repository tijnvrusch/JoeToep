import XCTest
@testable import JoeToep

/// V28: Ctrl-Tab-overzicht (wisselen pas bij loslaten, Esc annuleert, recente volgorde).
@MainActor
final class V28FeatureTests: XCTestCase {
    private var suite = ""
    private let touchedKeys = [SpaceStore.key, SpaceStore.activeKey, V26Prefs.Key.spacesEnabled, "tabSwitcherOverviewV28"]
    private var saved: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        suite = "V28FeatureTests." + UUID().uuidString
        for key in touchedKeys { saved[key] = UserDefaults.standard.object(forKey: key); UserDefaults.standard.removeObject(forKey: key) }
    }
    override func tearDown() {
        for key in touchedKeys {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        super.tearDown()
    }
    private func makeWorkspace() -> BrowserWorkspace {
        BrowserWorkspace(store: TabSessionStore(defaults: UserDefaults(suiteName: suite)!))
    }
    /// Drie tabs, in volgorde A → B → C bezocht (C is nu actief).
    private func threeTabs() -> (BrowserWorkspace, UUID, UUID, UUID) {
        let ws = makeWorkspace()
        let a = ws.selectedID
        ws.addTab(); let b = ws.selectedID
        ws.addTab(); let c = ws.selectedID
        XCTAssertNotEqual(a, b); XCTAssertNotEqual(b, c)
        return (ws, a, b, c)
    }

    func testVersionIsAtLeast28() { XCTAssertGreaterThanOrEqual(Int(AppConstants.version.prefix(2)) ?? 0, 28) }

    func testCtrlTabShowsOverviewAndSwitchesOnlyOnRelease() {
        let (ws, _, b, c) = threeTabs()
        ws.cycleRecent()
        XCTAssertNotNil(ws.switcher, "overview opens")
        XCTAssertEqual(ws.selectedID, c, "nothing switches while Ctrl is held")
        XCTAssertEqual(ws.switcher?.order.first, c)
        XCTAssertEqual(ws.switcher?.order[ws.switcher!.index], b, "first Tab highlights the previous tab")
        ws.endRecentCycle()
        XCTAssertNil(ws.switcher)
        XCTAssertEqual(ws.selectedID, b)
    }

    func testSecondTabGoesFurtherBackAndShiftGoesForward() {
        let (ws, a, b, _) = threeTabs()
        ws.cycleRecent(); ws.cycleRecent()
        XCTAssertEqual(ws.switcher?.order[ws.switcher!.index], a)
        ws.cycleRecent(backwards: true)
        XCTAssertEqual(ws.switcher?.order[ws.switcher!.index], b)
        ws.endRecentCycle()
        XCTAssertEqual(ws.selectedID, b)
    }

    func testEscapeCancelsWithoutSwitching() {
        let (ws, _, _, c) = threeTabs()
        ws.cycleRecent(); ws.cycleRecent()
        XCTAssertTrue(EscapeStack.handle())
        XCTAssertNil(ws.switcher)
        XCTAssertEqual(ws.selectedID, c)
        ws.endRecentCycle()   // Ctrl loslaten na Esc doet niets meer
        XCTAssertEqual(ws.selectedID, c)
    }

    func testClickPicksTabDirectlyAndRepeatedUseFollowsRecency() {
        let (ws, a, _, c) = threeTabs()
        ws.cycleRecent(); ws.commitRecentCycle(to: a)
        XCTAssertEqual(ws.selectedID, a)
        ws.cycleRecent(); ws.endRecentCycle()
        XCTAssertEqual(ws.selectedID, c, "Ctrl-Tab once flips back to the tab before")
    }

    func testOverviewCanBeTurnedOffForInstantSwitching() {
        UserDefaults.standard.set(false, forKey: "tabSwitcherOverviewV28")
        let (ws, _, b, _) = threeTabs()
        ws.cycleRecent()
        XCTAssertNil(ws.switcher)
        XCTAssertEqual(ws.selectedID, b)
        ws.endRecentCycle()
    }

    func testMoreTabsThanCardsNeverHighlightsTheWrongTab() {
        let ws = makeWorkspace()
        for _ in 0..<20 { ws.addTab() }
        ws.cycleRecent(backwards: true)
        XCTAssertEqual(ws.switcher?.order.count, TabSwitcherOverlay.maxCards)
        let shown = ws.switcher!.order[ws.switcher!.index]
        ws.endRecentCycle()
        XCTAssertEqual(ws.selectedID, shown)
    }
    #if os(macOS)
    func testAllTabsOverviewStaysOpenUntilYouChoose() {
        let (ws, a, _, c) = threeTabs()
        ws.toggleTabOverview(); ws.endRecentCycle()
        XCTAssertNotNil(ws.switcher, "releasing a modifier key does not close it"); XCTAssertEqual(ws.selectedID, c)
        ws.commitRecentCycle(to: a); XCTAssertEqual(ws.selectedID, a); XCTAssertNil(ws.switcher)
        ws.toggleTabOverview(); ws.toggleTabOverview(); XCTAssertNil(ws.switcher)
    }
    #else
    /// V29: iPhone en iPad hebben hun eigen overzicht met aanraakbediening.
    func testAllTabsOverviewIsTheTouchGrid() {
        let (ws, _, _, c) = threeTabs()
        ws.toggleTabOverview(); XCTAssertTrue(ws.showTabGrid); XCTAssertNil(ws.switcher)
        ws.endRecentCycle(); XCTAssertTrue(ws.showTabGrid); XCTAssertEqual(ws.selectedID, c)
        ws.toggleTabOverview(); XCTAssertFalse(ws.showTabGrid)
    }
    #endif
    func testCardsAlwaysFitTheWindow() {
        for count in 1...30 { for size in [CGSize(width: 700, height: 480), CGSize(width: 1400, height: 860), CGSize(width: 2560, height: 1400)] {
            let g = TabSwitcherOverlay.grid(count: count, width: 380, in: size)
            let rows = (count + g.columns - 1) / g.columns
            XCTAssertLessThanOrEqual(Double(g.columns) * (g.card + 34), size.width)
            if g.card > 120 { XCTAssertLessThanOrEqual(Double(rows) * (g.card * 0.6 + 78), size.height) }
        } }
    }

    func testSingleTabDoesNothing() {
        let ws = makeWorkspace()
        let only = ws.selectedID
        ws.cycleRecent(); XCTAssertNil(ws.switcher); ws.endRecentCycle()
        XCTAssertEqual(ws.selectedID, only)
    }
}

/// V28: nieuw-tabblad — tolerante opslag en "meest bezocht".
final class V28NewTabTests: XCTestCase {
    func testOldSavedLayoutKeepsItsChoicesAndGetsNewSections() throws {
        // Een indeling uit V27 (zonder de nieuwe velden) mag niet gewist worden.
        let old = #"{"items":[{"section":"search","enabled":true},{"section":"shortcuts","enabled":false}],"shortcuts":[],"itemsPerSection":3,"contentWidth":700,"compact":true,"alignTop":false,"showLogo":false,"focusSearch":true,"tileColumns":5,"background":"plain","cardStyle":"outlined","spotifySearchInApp":true,"showSleepTimer":false,"greetingName":"Tijn","visiblePlatforms":["youtube"]}"#
        var layout = try JSONDecoder().decode(NewTabLayout.self, from: Data(old.utf8))
        layout.normalize()
        XCTAssertEqual(layout.itemsPerSection, 3); XCTAssertEqual(layout.tileColumns, 5); XCTAssertEqual(layout.greetingName, "Tijn")
        XCTAssertEqual(layout.items.first?.section, .search)
        XCTAssertEqual(layout.items.first { $0.section == .shortcuts }?.enabled, false)
        XCTAssertTrue(layout.items.contains { $0.section == .topSites }, "new sections are added")
        XCTAssertEqual(layout.style, .classic, "existing layouts keep their look")
        XCTAssertEqual(NewTabLayout().style, .minimal, "new layouts start minimal")
    }
    func testRoundTripKeepsNewFields() throws {
        var layout = NewTabLayout(); layout.style = .classic; layout.showHeadings = false
        let back = try JSONDecoder().decode(NewTabLayout.self, from: JSONEncoder().encode(layout))
        XCTAssertEqual(back, layout)
    }
    func testTopSitesCountsHostsAndIgnoresNonWeb() {
        let urls = ["https://www.youtube.com/watch?v=1", "https://youtube.com/feed", "https://github.com/a",
                    "https://youtube.com/x", "https://github.com/b", "about:blank", "https://apple.com"].compactMap(URL.init(string:))
        let top = NewTabLogic.topSites(urls, limit: 2)
        XCTAssertEqual(top.map { $0.host }, ["youtube.com", "github.com"])
        XCTAssertEqual(NewTabLogic.topSites(urls, limit: 0), [])
    }
}

/// V28: YouTube's donker-voorkeur (PREF-cookie) zonder andere voorkeuren te raken.
final class V28YouTubeThemeTests: XCTestCase {
    func testDarkFlagIsAddedOnce() {
        XCTAssertEqual(YouTubeTheme.darkPreference(nil), "f6=400")
        XCTAssertEqual(YouTubeTheme.darkPreference("tz=Europe.Amsterdam&f4=4000000"), "tz=Europe.Amsterdam&f4=4000000&f6=400")
        XCTAssertEqual(YouTubeTheme.darkPreference("f6=40000000&tz=UTC"), "f6=40000400&tz=UTC")
        XCTAssertNil(YouTubeTheme.darkPreference("f6=40000400&tz=UTC"))
        XCTAssertNil(YouTubeTheme.darkPreference(YouTubeTheme.darkPreference("f6=zz")))
    }
}

#if os(macOS)
import SwiftUI
/// Tekent het Ctrl-Tab-overzicht echt (met voorbeelden) en bewaart het als PNG wanneer JOETOEP_SNAPSHOTS gezet is.
@MainActor
final class V28SwitcherRenderTests: XCTestCase {
    func testOverviewRendersWithManyTabs() throws {
        let suite = "V28SwitcherRenderTests." + UUID().uuidString
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let ws = BrowserWorkspace(store: TabSessionStore(defaults: UserDefaults(suiteName: suite)!))
        for _ in 0..<5 { ws.addTab() }
        ws.cycleRecent()
        let state = try XCTUnwrap(ws.switcher)
        let view = NSHostingView(rootView: ZStack { LinearGradient(colors: [.indigo, .black], startPoint: .top, endPoint: .bottom); TabSwitcherOverlay(workspace: ws, state: state) }.frame(width: 1400, height: 860).environment(\.colorScheme, .dark))
        view.frame = NSRect(x: 0, y: 0, width: 1400, height: 860)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view; view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds)); view.cacheDisplay(in: view.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 10_000)
        let shot = XCTAttachment(data: png, uniformTypeIdentifier: "public.png"); shot.name = "switcher"; shot.lifetime = .keepAlways; add(shot)
        ws.cancelRecentCycle(); window.close()
    }
}
#endif

/// V28: duurtest op werkruimteniveau — willekeurig openen, wisselen, vastzetten, splitsen, sluiten en het overzicht.
@MainActor
final class V28SoakTests: XCTestCase {
    func testThousandRandomActionsKeepTheWorkspaceConsistent() {
        let keys = [SpaceStore.key, SpaceStore.activeKey, "tabGroupsV21"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        let suite = "V28SoakTests." + UUID().uuidString
        defer {
            for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        let ws = BrowserWorkspace(store: TabSessionStore(defaults: UserDefaults(suiteName: suite)!))
        var seed: UInt64 = 28
        func roll(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        for step in 0..<1_000 {
            autoreleasepool {
                switch roll(12) {
                case 0, 1: if ws.tabs.count < 10 { ws.addTab() }
                case 2: ws.close(ws.tabs[roll(ws.tabs.count)])
                case 3: ws.select(ws.tabs[roll(ws.tabs.count)])
                case 4: ws.cycleRecent(backwards: roll(2) == 0)
                case 5: ws.endRecentCycle()
                case 6: ws.cancelRecentCycle()
                case 7: ws.toggleTabOverview()
                case 8: if let id = ws.switcher?.order.randomElement() { ws.commitRecentCycle(to: id) }
                case 9: ws.togglePin(ws.tabs[roll(ws.tabs.count)])
                case 10: ws.toggleSplit()
                default: ws.reopenClosedTab()
                }
            }
            XCTAssertFalse(ws.tabs.isEmpty, "step \(step)")
            XCTAssertTrue(ws.tabs.contains { $0.id == ws.selectedID }, "step \(step): selection exists")
            XCTAssertEqual(Set(ws.tabs.map(\.id)).count, ws.tabs.count, "step \(step): no duplicate tabs")
            if let s = ws.switcher { XCTAssertTrue(s.order.indices.contains(s.index), "step \(step)") }
            if let split = ws.split { XCTAssertTrue(ws.tabs.filter { split.contains($0.id) }.count == 2, "step \(step): both panes exist") }
        }
        ws.cancelRecentCycle()
    }
}
