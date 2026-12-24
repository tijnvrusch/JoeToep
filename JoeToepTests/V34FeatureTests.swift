import WebKit
import XCTest
@testable import JoeToep

/// V34 — zoeken in het taboverzicht, bewaarde voorbeelden en lege tabs zonder webproces.
@MainActor
final class V34FeatureTests: XCTestCase {
    private var suite = ""
    override func setUp() async throws { suite = "v34-" + UUID().uuidString }
    override func tearDown() async throws { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    private func saved(_ title: String, _ url: String, custom: String? = nil) -> SavedBrowserTab {
        var s = SavedBrowserTab(url: URL(string: url)); s.title = title; s.customTitle = custom; return s
    }

    func testOverviewSearchIsAsSmartAsTheSearchBar() {
        let tabs = [saved("Café in Amsterdam", "https://example.com/a"), saved("GitHub", "https://github.com/x"), saved("Notities", "https://example.com/n", custom: "Werk")].map { BrowserTab(saved: $0) }
        XCTAssertEqual(TabSearch.tabs("cafe amster", in: tabs).map(\.id), [tabs[0].id], "accenten en losse woorden")
        XCTAssertEqual(TabSearch.tabs("amsterdam cafe", in: tabs).map(\.id), [tabs[0].id], "andere volgorde")
        XCTAssertEqual(TabSearch.tabs("githib", in: tabs).map(\.id), [tabs[1].id], "één tikfout")
        XCTAssertEqual(TabSearch.tabs("werk", in: tabs).map(\.id), [tabs[2].id], "eigen naam")
        XCTAssertTrue(TabSearch.tabs("zeppelin", in: tabs).isEmpty)
    }
    func testClosedTabsKeepTheirPlaceInTheList() {
        let all = [saved("Otters", "https://a.nl"), saved("GitHub", "https://github.com"), saved("Zeeotter", "https://b.nl", custom: "Otter favoriet")]
        let hits = TabSearch.closed("otter", in: all)
        XCTAssertEqual(Set(hits.map(\.index)), [0, 2]); XCTAssertEqual(hits.first { $0.index == 2 }?.title, "Otter favoriet")
        XCTAssertEqual(TabSearch.closed("github", in: all).first?.index, 1)
        XCTAssertEqual(TabSearch.closed("o", in: (0..<30).map { saved("Otter \($0)", "https://a.nl/\($0)") }).count, 6)
    }

    func testPreviewsSurviveARestart() {
        let keep = UUID(), gone = UUID()
        TabPreviewDisk.prune(keeping: [])
        #if os(macOS)
        let image = NSImage(size: NSSize(width: 40, height: 60), flipped: false) { NSColor.systemRed.setFill(); $0.fill(); return true }
        #else
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { UIColor.systemRed.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 60)) }
        #endif
        TabPreviewDisk.save(image, id: keep); TabPreviewDisk.save(image, id: gone)
        XCTAssertEqual(TabPreviewDisk.load([keep, UUID(), gone]).map(\.0), [keep, gone])
        TabPreviewDisk.prune(keeping: [keep]); TabPreviewDisk.waitForTests()
        XCTAssertEqual(TabPreviewDisk.load([keep, gone]).map(\.0), [keep], "plaatjes van gesloten tabs verdwijnen")
        TabPreviewDisk.remove(keep); XCTAssertTrue(TabPreviewDisk.load([keep]).isEmpty)
        XCTAssertTrue(TabPreviewDisk.folder.lastPathComponent.hasSuffix("-tests"), "tests raken jouw plaatjes niet")
    }

    /// Na een herstart heette een tab "Video" tot YouTube klaar was met laden.
    func testKnownTitleStaysWhileThePageLoadsAgain() {
        let video = "https://www.youtube.com/watch?v=aqz-KE-bpKQ"
        let tab = BrowserTab(saved: saved("Big Buck Bunny", video))
        tab.refreshTitle(pageTitle: "", url: URL(string: "https://m.youtube.com/watch?v=aqz-KE-bpKQ&t=9s"))
        XCTAssertEqual(tab.title, "Big Buck Bunny", "zelfde video, nog geen titel")
        tab.refreshTitle(pageTitle: "YouTube", url: URL(string: "https://m.youtube.com/watch?v=jNQXAC9IVRw"))
        XCTAssertEqual(tab.title, "Video", "andere video: oude titel weg")
        tab.refreshTitle(pageTitle: "Me at the zoo - YouTube", url: URL(string: "https://m.youtube.com/watch?v=jNQXAC9IVRw"))
        XCTAssertEqual(tab.title, "Me at the zoo")
        tab.rename(to: "Olifanten"); XCTAssertEqual(tab.title, "Olifanten")
        tab.rename(to: nil); XCTAssertNotEqual(tab.title, "Olifanten", "eigen naam weghalen werkt nog")
        let search = BrowserTab(saved: SavedBrowserTab(url: URL(string: "https://www.youtube.com/results?search_query=hoe+lang+slaapt")))
        XCTAssertEqual(search.title, "Search: hoe lang slaapt")
    }
    func testBlankPreviewIsRecognised() {
        #if os(macOS)
        func picture(_ half: Bool) -> NSImage { NSImage(size: NSSize(width: 60, height: 90), flipped: false) { r in
            NSColor.black.setFill(); r.fill(); if half { NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 60, height: 30).fill() }; return true } }
        #else
        func picture(_ half: Bool) -> UIImage { UIGraphicsImageRenderer(size: CGSize(width: 60, height: 90)).image { c in
            UIColor.black.setFill(); c.fill(CGRect(x: 0, y: 0, width: 60, height: 90)); if half { UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 60, height: 30)) } } }
        #endif
        XCTAssertTrue(TabPreviewStore.isBlank(picture(false))); XCTAssertFalse(TabPreviewStore.isBlank(picture(true)))
    }

    /// Een tab die je nog niet opende, kostte door een klein scriptje toch een webproces.
    func testUnopenedTabsHaveNoWebProcess() async {
        let ws = BrowserWorkspace(store: TabSessionStore(defaults: UserDefaults(suiteName: suite)!))
        ws.addTab(url: URL(string: "https://example.invalid/een")!); let tab = ws.selected
        ws.addTab(url: nil)
        let answered = expectation(description: "script krijgt gewoon antwoord")
        tab.session.webView.evaluateJavaScript("1") { value, error in XCTAssertNil(value); XCTAssertNil(error); answered.fulfill() }
        tab.session.setTabMuted(true); tab.session.remoteToggleIfPaused()
        await fulfillment(of: [answered], timeout: 3)
        try? await Task.sleep(for: .milliseconds(500))
        #if os(iOS)
        // iOS start voor elke webweergave zelf een proces; JoeToep ruimt dat op.
        TabSleeper.shared.dropUnusedProcesses(); try? await Task.sleep(for: .milliseconds(500))
        #endif
        XCTAssertEqual(JTWebProcessIdentifier(tab.session.webView), 0)
        XCTAssertFalse(tab.session.needsProcessRecovery, "dat telt niet als crash")
        // Zodra er wel een pagina is, werken scripts weer.
        tab.session.webView.loadHTMLString("<title>x</title>", baseURL: nil)
        let end = Date().addingTimeInterval(15); var title: String?
        while Date() < end, title != "x" { try? await Task.sleep(for: .milliseconds(100)); title = try? await tab.session.webView.evaluateJavaScript("document.title") as? String }
        XCTAssertEqual(title, "x"); XCTAssertGreaterThan(JTWebProcessIdentifier(tab.session.webView), 0)
    }
}
