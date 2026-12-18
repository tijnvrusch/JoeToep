import Network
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
    /// V31.1: WebKit geeft soms nooit antwoord als het webproces net wegvalt; `await evaluateJavaScript` wacht dan eeuwig.
    private func answer(_ web: WKWebView, _ script: String) async -> Bool {
        var result: Bool?
        web.evaluateJavaScript(script) { value, _ in if result == nil { result = value as? Bool == true } }
        let end = Date().addingTimeInterval(3)
        while result == nil, Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        if result == nil { result = false; print("JoeToep-tests: geen antwoord van WebKit binnen 3 s") }
        return result == true
    }
    /// Laadt HTML en wacht tot `check` waar is; laadt één keer opnieuw als het webproces op een koude CI-machine traag start.
    private func load(_ web: WKWebView, _ html: String, until check: String) async -> Bool {
        for _ in 0..<2 {
            web.loadHTMLString(html, baseURL: u("https://example.com/"))
            if await wait(25, until: { await self.answer(web, check) }) { return true }
        }
        return false
    }
    #if os(macOS)   // V29.3: in de iOS-simulator van CI bleef WebKit hier soms minutenlang hangen (geen appfout; zelfde code als Mac)
    func testWebsiteFileIsDownloadedWithItsName() async throws {
        let ws = workspace(); let session = ws.selected.session, name = "joetoep-\(UUID().uuidString.prefix(8)).bin"
        let html = "<a id=a download='\(name)' href='data:application/octet-stream;base64,SGFsbG8='>x</a>"
        let ready = await load(session.webView, html, until: "!!document.getElementById('a')")
        XCTAssertTrue(ready)
        _ = try? await session.webView.evaluateJavaScript("document.getElementById('a').click();1")
        // Ruim: op een trage CI-simulator kan het opslaan van het bestand lang duren.
        let done = await wait(60) { FileDownloads.shared.items.first { $0.name == name }?.state == .done }
        let item = try XCTUnwrap(FileDownloads.shared.items.first { $0.name == name }, "download niet gestart")
        XCTAssertTrue(done, item.error ?? "\(item.state)")
        XCTAssertEqual(try? String(contentsOfFile: item.path, encoding: .utf8), "Hallo")
        try? FileManager.default.removeItem(atPath: item.path); FileDownloads.shared.remove(item)
    }
    #endif
    func testReaderTakesTheWholeArticleNotOneSection() async throws {
        let ws = workspace(); let web = ws.selected.session.webView
        let p = "<p>" + String(repeating: "Een zin met genoeg tekst om mee te tellen. ", count: 6) + "</p>"
        let loaded = await load(web, "<body><nav>\(p)</nav><main><h1>Otter</h1><div id=c><section>\(p)\(p)</section><h2>A</h2><section>\(p)\(p)\(p)\(p)</section><h2>B</h2><section>\(p)\(p)</section></div></main><footer>\(p)</footer></body>", until: "!!document.querySelector('footer')")
        XCTAssertTrue(loaded)
        let opened = try await web.evaluateJavaScript(WebSession.readerScript) as? Int
        let count = try await web.evaluateJavaScript("document.querySelectorAll('#joetoep-reader p').length") as? Int
        XCTAssertEqual(opened, 1); XCTAssertEqual(count, 8)
    }
    #if os(macOS)   // op iOS vraagt een eigen server toestemming voor het lokale netwerk (in CI antwoordt niemand)
    /// Mini-webserver op 127.0.0.1: /file = bijlage, /secret = HTTP-wachtwoord, anders een gewone pagina.
    private final class TinyServer {
        let listener: NWListener
        var port: UInt16 { listener.port?.rawValue ?? 0 }
        init() throws {
            listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { c in
                c.start(queue: .global())
                c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                    let req = String(decoding: data ?? Data(), as: UTF8.self)
                    let path = req.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                    let (head, body): (String, String) = switch path {
                    case "/file": ("HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment; filename=\"rapport.bin\"", "BIJLAGE")
                    case "/secret": ("HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"test\"\r\nContent-Type: text/html", "<p>no</p>")
                    default: ("HTTP/1.1 200 OK\r\nContent-Type: text/html", "<p id=ok>ok</p>")
                    }
                    let reply = head + "\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
                    c.send(content: Data(reply.utf8), completion: .contentProcessed { _ in c.cancel() })
                }
            }
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
            listener.start(queue: .global())
            _ = ready.wait(timeout: .now() + 5)
        }
        deinit { listener.cancel() }
    }
    func testAttachmentFromServerIsDownloadedAndPageStays() async throws {
        let server = try TinyServer(); XCTAssertGreaterThan(server.port, 0)
        let ws = workspace(); let session = ws.selected.session
        session.webView.load(URLRequest(url: u("http://127.0.0.1:\(server.port)/")))
        _ = await wait { (try? await session.webView.evaluateJavaScript("!!document.getElementById('ok')")) as? Bool == true }
        let before = FileDownloads.shared.items.count
        session.webView.load(URLRequest(url: u("http://127.0.0.1:\(server.port)/file")))
        let done = await wait { FileDownloads.shared.items.count > before && FileDownloads.shared.items.first?.state == .done }
        let item = try XCTUnwrap(FileDownloads.shared.items.first)
        XCTAssertTrue(done, "\(item.state) \(item.error ?? "")"); XCTAssertTrue(item.name.hasPrefix("rapport"))
        XCTAssertEqual(try? String(contentsOfFile: item.path, encoding: .utf8), "BIJLAGE")
        let still = try await session.webView.evaluateJavaScript("!!document.getElementById('ok')") as? Bool
        XCTAssertEqual(still, true, "de pagina blijft staan")
        try? FileManager.default.removeItem(atPath: item.path); FileDownloads.shared.remove(item)
    }
    func testPasswordPageInBackgroundTabNeverHangs() async throws {
        let server = try TinyServer()
        let ws = workspace(); let session = ws.selected.session   // niet zichtbaar: geen venster, dus geen vraag
        session.webView.load(URLRequest(url: u("http://127.0.0.1:\(server.port)/secret")))
        let settled = await wait(10) { !session.webView.isLoading }
        XCTAssertTrue(settled, "het inloggen wordt netjes afgebroken in plaats van te blijven hangen")
    }
    /// Gesloten tabs (ook met een geladen pagina, Peek en Split View) moeten echt uit het geheugen verdwijnen.
    func testClosedTabsAreReleased() async throws {
        let ws = workspace()
        var watched: [() -> AnyObject?] = []
        for i in 0..<12 {
            ws.addTab(url: u("about:blank#\(i)"))
            weak var tab = ws.selected; weak var session = ws.selected.session; weak var web = ws.selected.session.webView
            watched += [{ tab }, { session }, { web }]
        }
        ws.openPeek(u("about:blank#peek"), from: ws.selected)
        weak var peek = ws.peekTab
        watched.append { peek }
        ws.closePeek()
        ws.openSplit()
        try? await Task.sleep(for: .milliseconds(300))
        ws.batching { for tab in ws.tabs.dropFirst() { ws.close(tab) } }
        ws.closeSplit()
        let gone = await wait(10) { watched.allSatisfy { $0() == nil } }
        XCTAssertTrue(gone, "\(watched.filter { $0() != nil }.count) van \(watched.count) objecten leven nog")
    }
    #endif
    func testConfirmInBackgroundAlwaysAnswers() async throws {
        let ws = workspace(); let web = ws.selected.session.webView
        let loaded = await load(web, "<p id=a>x</p>", until: "!!document.getElementById('a')")
        XCTAssertTrue(loaded)
        let answer = try await web.evaluateJavaScript("[confirm('zeker?'), prompt('naam?')===null].join()") as? String
        XCTAssertEqual(answer, "false,true", "een onzichtbare tab blokkeert nooit")
    }
    /// 1000 willekeurige V29-acties door elkaar; de werkruimte blijft altijd consistent en gesloten tabs blijven terug te halen.
    func testV29WorkspaceStress() async {
        let ws = workspace()
        // V31.2: in de iOS-simulator blokkeerde WebKit minutenlang op het afsluiten van al die webprocessen en hing de
        // volgende test. De logica is op elk platform dezelfde; de Mac draait de volle 3000 stappen.
        #if os(macOS)
        let seeds = [29, 290, 2900], steps = 1000
        #else
        let seeds = [29], steps = 300
        #endif
        for seed in seeds {
        var g = SeededGenerator(seed: UInt64(seed))
        let urls = (0..<12).map { u("https://site\($0 % 4).example/\($0 % 6)") }
        for _ in 0..<steps {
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
        #if os(macOS)
        // Na al dat geweld moet een nieuwe tab nog gewoon een pagina laden.
        let start = Date(), fresh = workspace()
        let usable = await load(fresh.selected.session.webView, "<p id=ok>ok</p>", until: "!!document.getElementById('ok')")
        print("JoeToep-tests: pagina na belastingstest in \(Date().timeIntervalSince(start)) s")
        XCTAssertTrue(usable, "na de belastingstest laadt er geen pagina meer")
        #endif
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
