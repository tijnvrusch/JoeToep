import WebKit
import XCTest
@testable import JoeToep

@MainActor
final class V29FeatureTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var savedGroups: Data?, savedRules: Data?, savedSpaces: Data?
    override func setUp() async throws {
        suite = "v29-" + UUID().uuidString; defaults = UserDefaults(suiteName: suite)!
        let d = UserDefaults.standard
        savedGroups = d.data(forKey: TabGroupStore.key); savedRules = d.data(forKey: SiteRules.key); savedSpaces = d.data(forKey: SpaceStore.key)
        d.removeObject(forKey: TabGroupStore.key); d.removeObject(forKey: SiteRules.key); d.removeObject(forKey: SpaceStore.key)
    }
    override func tearDown() async throws {
        let d = UserDefaults.standard
        d.set(savedGroups, forKey: TabGroupStore.key); d.set(savedRules, forKey: SiteRules.key); d.set(savedSpaces, forKey: SpaceStore.key)
        defaults.removePersistentDomain(forName: suite)
    }
    private func workspace() -> BrowserWorkspace { BrowserWorkspace(store: TabSessionStore(defaults: defaults)) }
    private func u(_ s: String) -> URL { URL(string: s)! }

    func testRenameWinsFromPageTitleAndSurvivesRestart() {
        let ws = workspace(); ws.addTab(url: u("https://example.com/a"))
        ws.selected.rename(to: "  Mijn tab "); ws.saveTabs()
        XCTAssertEqual(ws.selected.title, "Mijn tab")
        NotificationCenter.default.post(name: TabTitleSummarizer.didChange, object: nil)
        XCTAssertEqual(ws.selected.title, "Mijn tab")
        XCTAssertEqual(workspace().tabs.last?.title, "Mijn tab")
        ws.selected.rename(to: ""); XCTAssertNil(ws.selected.customTitle); XCTAssertNotEqual(ws.selected.title, "Mijn tab")
    }
    func testPinnedPageIsRemembered() {
        let ws = workspace(); ws.addTab(url: u("https://example.com/home")); let tab = ws.selected
        ws.togglePin(tab); XCTAssertEqual(tab.pinnedURL, u("https://example.com/home")); XCTAssertFalse(tab.leftPinnedPage)
        XCTAssertEqual(workspace().tabs.first { $0.pinned }?.pinnedURL, u("https://example.com/home"))
        ws.togglePin(tab); XCTAssertNil(tab.pinnedURL)
    }
    func testTidyAndDuplicates() {
        let ws = workspace()
        for p in ["https://a.com/1", "https://b.com/1", "https://www.a.com/2", "https://a.com/1#x"] { ws.addTab(url: u(p), activate: false) }
        XCTAssertEqual(ws.closeDuplicateTabs(), 1)
        XCTAssertEqual(ws.tidyTabs(), 1)
        XCTAssertEqual(ws.groups.map(\.name), ["A"]); XCTAssertEqual(ws.tabs(in: ws.groups[0].id).count, 2)
        ws.addTab(url: u("https://a.com/3"), activate: false); ws.addTab(url: u("https://a.com/4"), activate: false)
        ws.tidyTabs(); XCTAssertEqual(ws.groups.count, 1, "bestaande groep aanvullen"); XCTAssertEqual(ws.tabs(in: ws.groups[0].id).count, 4)
    }
    func testClosedTabsSurviveRestartAndReopenInPlace() {
        let ws = workspace()
        for i in 1...3 { ws.addTab(url: u("https://example.com/\(i)")) }
        ws.selected.rename(to: "Drie"); ws.close(ws.selected); ws.close(ws.selected)
        let again = workspace(); XCTAssertEqual(again.closedTabs.count, 2)
        again.reopenClosedTab(at: 1); XCTAssertEqual(again.selected.title, "Drie"); XCTAssertEqual(again.closedTabs.count, 1)
        again.reopenClosedTab(at: 9); XCTAssertEqual(again.closedTabs.count, 1)
        ws.addPrivateTab(); let before = ws.closedTabs.count; ws.close(ws.selected); XCTAssertEqual(ws.closedTabs.count, before, "privé blijft privé")
    }
    func testSiteRuleOpensInItsSpaceButNotForLinksInsideAPage() throws {
        let ws = workspace(); let home = ws.activeSpaceID
        let work = try XCTUnwrap(ws.addSpace(named: "Werk", switchTo: false))
        SiteRules.save([SiteRule(site: "example.com", spaceID: work.id)])
        ws.addTab(url: u("https://www.example.com/x")); XCTAssertEqual(ws.activeSpaceID, work.id)
        ws.switchSpace(to: home); ws.openInNewTab(u("https://example.com/y"), activate: true, from: ws.selected); XCTAssertEqual(ws.activeSpaceID, home)
        SiteRules.save([SiteRule(site: "example.com", spaceID: UUID())])
        ws.addTab(url: u("https://example.com/z")); XCTAssertEqual(ws.activeSpaceID, home, "verwijderde Space telt niet")
    }

    private func wait(_ seconds: Double = 20, until done: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if await done() { return true }; try? await Task.sleep(for: .milliseconds(80)) }
        return false
    }
    func testWebsiteFileIsDownloadedWithItsName() async throws {
        let ws = workspace(); let session = ws.selected.session, name = "joetoep-\(UUID().uuidString.prefix(8)).bin"
        let html = "<a id=a download='\(name)' href='data:application/octet-stream;base64,SGFsbG8='>x</a>"
        session.webView.loadHTMLString(html, baseURL: u("https://example.com/"))
        let ready = await wait { (try? await session.webView.evaluateJavaScript("!!document.getElementById('a')")) as? Bool == true }
        XCTAssertTrue(ready)
        _ = try? await session.webView.evaluateJavaScript("document.getElementById('a').click();1")
        let done = await wait { FileDownloads.shared.items.first { $0.name == name }?.state == .done }
        let item = try XCTUnwrap(FileDownloads.shared.items.first { $0.name == name }, "download niet gestart")
        XCTAssertTrue(done, item.error ?? "\(item.state)")
        XCTAssertEqual(try? String(contentsOfFile: item.path, encoding: .utf8), "Hallo")
        try? FileManager.default.removeItem(atPath: item.path); FileDownloads.shared.remove(item)
    }
    func testReaderTakesTheWholeArticleNotOneSection() async throws {
        let ws = workspace(); let web = ws.selected.session.webView
        let p = "<p>" + String(repeating: "Een zin met genoeg tekst om mee te tellen. ", count: 6) + "</p>"
        web.loadHTMLString("<body><nav>\(p)</nav><main><h1>Otter</h1><div id=c><section>\(p)\(p)</section><h2>A</h2><section>\(p)\(p)\(p)\(p)</section><h2>B</h2><section>\(p)\(p)</section></div></main><footer>\(p)</footer></body>", baseURL: u("https://example.com/"))
        _ = await wait { (try? await web.evaluateJavaScript("!!document.querySelector('footer')")) as? Bool == true }
        let opened = try await web.evaluateJavaScript(WebSession.readerScript) as? Int
        let count = try await web.evaluateJavaScript("document.querySelectorAll('#joetoep-reader p').length") as? Int
        XCTAssertEqual(opened, 1); XCTAssertEqual(count, 8)
    }
    func testConfirmInBackgroundAlwaysAnswers() async throws {
        let ws = workspace(); let web = ws.selected.session.webView
        web.loadHTMLString("<p id=a>x</p>", baseURL: u("https://example.com/"))
        _ = await wait { (try? await web.evaluateJavaScript("!!document.getElementById('a')")) as? Bool == true }
        let answer = try await web.evaluateJavaScript("[confirm('zeker?'), prompt('naam?')===null].join()") as? String
        XCTAssertEqual(answer, "false,true", "een onzichtbare tab blokkeert nooit")
    }
    /// 1000 willekeurige V29-acties door elkaar; de werkruimte blijft altijd consistent en gesloten tabs blijven terug te halen.
    func testV29WorkspaceStress() {
        let ws = workspace()
        for seed in [29, 290, 2900] {
        var g = SeededGenerator(seed: UInt64(seed))
        let urls = (0..<12).map { u("https://site\($0 % 4).example/\($0 % 6)") }
        for _ in 0..<1000 {
            switch Int.random(in: 0..<12, using: &g) {
            case 0, 1: ws.addTab(url: urls.randomElement(using: &g), activate: Bool.random(using: &g))
            case 2: if ws.tabs.count > 1, let t = ws.tabs.randomElement(using: &g) { ws.close(t) }
            case 3: ws.tidyTabs()
            case 4: ws.closeDuplicateTabs()
            case 5: ws.tabs.randomElement(using: &g)?.rename(to: Bool.random(using: &g) ? "Naam \(Int.random(in: 0..<9, using: &g))" : nil)
            case 6: if !ws.closedTabs.isEmpty { ws.reopenClosedTab(at: Int.random(in: 0..<ws.closedTabs.count, using: &g)) }
            case 7: if let t = ws.tabs.randomElement(using: &g) { ws.togglePin(t) }
            case 8: if let t = ws.tabs.randomElement(using: &g) { ws.returnToPinnedPage(t) }
            case 9: if ws.spaces.count < 4 { ws.addSpace(named: "T", switchTo: Bool.random(using: &g)) } else if let s = ws.spaces.randomElement(using: &g) { ws.switchSpace(to: s.id) }
            case 10: if let t = ws.tabs.randomElement(using: &g), let s = ws.spaces.randomElement(using: &g) { ws.moveTab(t, toSpace: s.id) }
            default: if let t = ws.visibleTabs.randomElement(using: &g) { ws.select(t) }
            }
            XCTAssertTrue(ws.tabs.contains { $0.id == ws.selectedID })
            XCTAssertEqual(Set(ws.tabs.map(\.id)).count, ws.tabs.count, "geen dubbele tabs")
            XCTAssertTrue(ws.isInActiveSpace(ws.selected))
            XCTAssertLessThanOrEqual(ws.closedTabs.count, 60)
            XCTAssertTrue(ws.tabs.filter(\.pinned).allSatisfy { $0.pinnedURL != nil || $0.currentURL == nil }, "vastgezet onthoudt zijn pagina")
            for tab in ws.tabs where tab.groupID != nil { XCTAssertTrue(ws.groups.contains { $0.id == tab.groupID }, "groep bestaat") }
        }
        }
        let again = workspace()
        XCTAssertEqual(again.closedTabs.count, ws.closedTabs.count, "gesloten tabs overleven een herstart")
    }

    #if os(macOS)
    func testSidebarSwipeFiresOncePerGesture() {
        var c = SwipeCounter(); c.begin()
        XCTAssertEqual((0..<30).map { _ in c.add(dx: -10, dy: 1) }.filter { $0 != 0 }, [1])
        c.begin(); XCTAssertEqual((0..<30).reduce(0) { sum, _ in sum + c.add(dx: 4, dy: 12) }, 0, "schuin scrollen is geen wissel")
        c.begin(); XCTAssertEqual((0..<30).reduce(0) { sum, _ in sum + c.add(dx: 10, dy: 2) }, -1)
    }
    #endif
}
