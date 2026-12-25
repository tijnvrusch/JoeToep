#if os(macOS)
import Network
import WebKit
import XCTest
@testable import JoeToep

/// V34.2 — twaalf fouten uit de nakijkronde van de kerncode. Elke test was rood vóór de reparatie.
@MainActor
final class V342CoreTests: XCTestCase {
    /// Kleine webserver: `/weg` verbreekt de verbinding zolang `broken` aan staat, de rest antwoordt meteen.
    private final class Server: @unchecked Sendable {
        let listener: NWListener
        private let queue = DispatchQueue(label: "V342.server")
        private var _broken = true, _drops = 0
        var broken: Bool { get { queue.sync { _broken } } set { queue.sync { _broken = newValue } } }
        var drops: Int { queue.sync { _drops } }
        init() throws {
            listener = try NWListener(using: .tcp, on: .any)
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
            listener.newConnectionHandler = { [weak self] c in
                guard let self else { return c.cancel() }
                c.start(queue: self.queue)
                c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                    let path = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                    if path == "/weg", self._broken { self._drops += 1; return c.forceCancel() }
                    let body = "<!doctype html><title>Pagina \(path)</title><script>window.JoeToepWebPiP={enterIfPlaying(){window.gevraagd='pip'},pauseAll(){window.gevraagd='pauze'}}</script><p>\(path)</p>"
                    c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8), completion: .contentProcessed { _ in c.cancel() })
                }
            }
            listener.start(queue: queue)
            guard ready.wait(timeout: .now() + 5) == .success else { throw URLError(.cannotConnectToHost) }
        }
        func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)\(path)")! }
        deinit { listener.cancel() }
    }
    private var server: Server!, suite = "", groupsBefore: [TabGroup] = []
    private let video = URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ")!
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    override func setUp() async throws {
        server = try Server(); suite = "v342-" + UUID().uuidString; groupsBefore = TabGroupStore.load()
    }
    override func tearDown() async throws {
        server = nil; TabGroupStore.save(groupsBefore); defaults.removePersistentDomain(forName: suite)
    }
    private func workspace() -> BrowserWorkspace { BrowserWorkspace(store: TabSessionStore(defaults: defaults)) }
    private func until(_ s: Double, _ what: String, file: StaticString = #filePath, line: UInt = #line, _ ok: () async -> Bool) async {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if await ok() { return }; try? await Task.sleep(for: .milliseconds(40)) }
        XCTFail("duurde te lang: " + what, file: file, line: line)
    }
    private func js(_ s: WebSession, _ code: String) async -> Any? {
        await withCheckedContinuation { done in s.webView.evaluateJavaScript(code) { v, _ in done.resume(returning: v) } }
    }
    private func open(_ s: WebSession, _ path: String) async {
        s.load(server.url(path))
        await until(20, "laden van \(path)") { s.currentURL?.path == path && !s.isLoading }
    }

    // 1. Terug binnen YouTube is geen nieuwe pagina; de app luisterde daarna niet meer naar de video.
    func testBackWithinThePageKeepsListeningToTheVideo() async throws {
        let s = WebSession(privateMode: true); defer { s.closeTab() }
        s.restoredURL = server.url("/thuis"); s.start(with: .standard)
        await until(20, "eerste pagina") { s.currentURL?.path == "/thuis" && !s.isLoading }
        for round in 1...3 {
            _ = await js(s, "history.pushState({}, '', '/video\(round)'); 1")
            await until(5, "adres binnen de pagina") { s.currentURL?.path == "/video\(round)" && s.canGoBack }
            s.goBack()
            await until(5, "terug") { s.currentURL?.path != "/video\(round)" }
            await until(3, "ronde \(round): weer luisteren naar de pagina") { !s.navigatingAway }
        }
    }
    func testBlockedAddressKeepsListeningToThePage() async throws {
        let s = WebSession(privateMode: true); defer { s.closeTab() }
        var settings = SettingsSnapshot.standard; settings.blockShortsNavigation = true
        s.restoredURL = server.url("/thuis"); s.start(with: settings)
        await until(20, "eerste pagina") { s.currentURL?.path == "/thuis" && !s.isLoading }
        s.load(URL(string: "https://www.youtube.com/shorts/abc")!)
        await until(5, "tegengehouden") { s.notice?.action == "Open Anyway" }
        await until(3, "weer luisteren naar de pagina") { !s.navigatingAway }
    }

    // 2. Een privévideo stond op de widget en de Watch.
    func testPrivateVideoStaysOffTheWidget() {
        let ws = workspace(), before = BrowserWorkspace.active; defer { BrowserWorkspace.active = before }
        ws.addTab(url: video, privateMode: true); BrowserWorkspace.active = ws
        XCTAssertTrue(ws.selected.isPrivate)
        let me = WidgetBridge.shared.makeSnapshot().devices.first
        XCTAssertNil(me?.title); XCTAssertNil(me?.url)
        ws.addTab(url: video)
        XCTAssertEqual(WidgetBridge.shared.makeSnapshot().devices.first?.url, video, "een gewone video staat er wel")
    }

    // 3. Een slapende tab negeerde nieuwe adressen, overnemen en afspelen op afstand.
    private func asleep(_ ws: BrowserWorkspace) async -> BrowserTab {
        ws.addTab(url: server.url("/een")); let tab = ws.selected, s = tab.session
        s.start(with: AppSettings(defaults: defaults).snapshot)
        await until(20, "pagina") { s.currentURL?.path == "/een" && !s.isLoading && s.hasPage }
        ws.addTab(url: nil); s.isVisibleTab = false
        let slept = await TabSleeper.shared.sleep(tab, in: ws); XCTAssertTrue(slept)
        await until(10, "slaapt") { s.isAsleep }
        return tab
    }
    func testSleepingTabOpensTheNewAddress() async {
        let ws = workspace(), s = await asleep(ws).session
        s.load(server.url("/nieuw"))
        XCTAssertFalse(s.isAsleep)
        s.wake()   // de tabweergave doet dit zodra de tab in beeld komt
        await until(20, "nieuwe pagina") { s.webView.title == "Pagina /nieuw" && !s.isLoading }
        try? await Task.sleep(for: .milliseconds(300)); XCTAssertEqual(s.currentURL?.path, "/nieuw")
    }
    func testSleepingTabWakesForPlaybackFromAnotherDevice() async {
        let ws = workspace()
        var s = await asleep(ws).session
        s.takeOverPlayback(url: server.url("/een"), time: 42); XCTAssertFalse(s.isAsleep, "overnemen")
        s = await asleep(ws).session
        s.remoteToggleIfPaused(); XCTAssertFalse(s.isAsleep, "afspelen op afstand")
    }

    // 4. "Force refresh" sprong terug naar een eerder bekeken video.
    func testForceRefreshStaysOnThisPage() async {
        let s = WebSession(privateMode: true); defer { s.closeTab() }
        s.restoredURL = server.url("/thuis"); s.start(with: .standard)
        await until(20, "eerste pagina") { s.currentURL?.path == "/thuis" && !s.isLoading }
        s.setResumePointForTests(WebSession.ResumePoint(url: video, time: 90, playing: true))
        s.forceRefresh()
        try? await Task.sleep(for: .milliseconds(600))
        await until(20, "herladen") { !s.isLoading }
        XCTAssertEqual(s.currentURL?.path, "/thuis"); XCTAssertNotEqual(s.shownURL?.host, video.host)
    }

    // 5. Een link uit een privétab werd in een nieuw venster een gewone tab.
    func testLinkFromPrivateTabStaysPrivateInANewWindow() throws {
        let before = BrowserWorkspace.active; defer { BrowserWorkspace.active = before }
        BrowserWorkspace.active = workspace()   // zonder venster: er gaat niets open
        for mode in [true, false] {
            let s = WebSession(privateMode: mode); defer { s.closeTab() }
            try XCTUnwrap((s.webView as? JoeToepWebView)?.openInNewWindow)(video)
            let link = try XCTUnwrap(WindowOpener.takePending())
            XCTAssertEqual(link.url, video); XCTAssertEqual(link.isPrivate, mode)
        }
        XCTAssertNil(WindowOpener.takePending())
    }

    // 6. Buiten YouTube pauzeerde een video bij een tabwissel in plaats van in PiP verder te gaan.
    func testOtherSitesAreAskedForPiPOnTabSwitch() async {
        let key = "pipOnTabSwitchV16", old = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(old, forKey: key) }
        for (wanted, answer) in [(true, "pip"), (false, "pauze")] {
            UserDefaults.standard.set(wanted, forKey: key)
            let ws = workspace(); ws.addTab(url: server.url("/film")); let s = ws.selected.session
            s.start(with: .standard)
            await until(20, "pagina") { s.currentURL?.path == "/film" && !s.isLoading && s.hasPage }
            ws.addTab(url: nil)
            await until(5, "\(answer) gevraagd") { await self.js(s, "window.gevraagd") as? String == answer }
        }
    }

    // 7. "Terug" in een nieuwe tab kwam bij een buurtab uit.
    func testNewTabRemembersWhereItCameFrom() {
        let key = "openNewTabsNextToCurrentV15", old = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(old, forKey: key) }
        for next in [true, false] {
            UserDefaults.standard.set(next, forKey: key)
            let ws = workspace()
            for path in ["/a", "/b", "/c"] { ws.addTab(url: server.url(path)) }
            for tab in ws.tabs.suffix(3) { ws.setPinned(tab, true) }
            let a = ws.tabs.first { $0.currentURL?.path == "/a" }!
            ws.select(a); ws.openInNewTab(server.url("/link"), activate: true, from: a)
            XCTAssertEqual(ws.selected.currentURL?.path, "/link"); XCTAssertEqual(ws.selected.openerID, a.id)
            XCTAssertEqual(ws.tabs.filter { $0.openerID != nil }.count, 1)
            ws.closeFromBack(ws.selected); XCTAssertEqual(ws.selectedID, a.id, "naast de huidige: \(next)")
        }
    }

    // 8. Mislukte lading terwijl JoeToep niet actief was: de tab bleef zwart zonder uitleg.
    func testFailedPageIsRetriedWhenYouComeBack() async {
        let s = WebSession(privateMode: true); defer { s.closeTab() }
        s.restoredURL = server.url("/weg"); s.start(with: .standard)
        await until(20, "eerste mislukking") { self.server.drops > 0 && !s.isLoading }
        s.applicationWillDeactivate()
        try? await Task.sleep(for: .seconds(1.6))   // de stille nieuwe poging valt hierin en gaat niet door
        XCTAssertTrue(s.coversBlankPage || s.problem != nil, "nooit een zwart vlak zonder uitleg")
        server.broken = false
        s.applicationDidActivate()
        await until(12, "alsnog geladen") { s.webView.title == "Pagina /weg" }
        XCTAssertNil(s.problem)
    }

    // 9. Met twee vensters verdwenen tabgroepen.
    func testGroupsSurviveTwoWindows() {
        TabGroupStore.save([])
        let a = workspace(), b = BrowserWorkspace(store: TabSessionStore(defaults: defaults))
        let work = a.newGroup(named: "Werk", with: a.selected)
        let other = b.newGroup(named: "Muziek")
        b.toggleGroupCollapsed(other.id)
        XCTAssertEqual(Set(TabGroupStore.load().map(\.name)), ["Werk", "Muziek"])
        XCTAssertEqual(Set(a.groups.map(\.name)), ["Werk", "Muziek"]); XCTAssertEqual(a.selected.groupID, work.id)
    }
    func testTabOfAMissingGroupShowsUpAgain() {
        TabGroupStore.save([])
        let id = UUID()
        TabSessionStore(defaults: defaults).save(SavedTabSession(tabs: [SavedBrowserTab(id: id, url: video, groupID: UUID())], selectedID: id), window: UUID())
        let ws = workspace()
        XCTAssertEqual(ws.tabs.map(\.id), [id]); XCTAssertNil(ws.tabs[0].groupID)
        XCTAssertEqual(ws.tabs(in: nil).map(\.id), [id], "zichtbaar in de zijbalk")
    }

    // 10. Zoomen in een privétab bewaarde de naam van de site.
    func testPrivateZoomLeavesNoTrace() async {
        let key = "siteZoomV192", old = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(old, forKey: key) }
        for (mode, stored) in [(true, false), (false, true)] {
            UserDefaults.standard.removeObject(forKey: key)
            let s = WebSession(privateMode: mode); defer { s.closeTab() }
            s.restoredURL = server.url("/zoom"); s.start(with: .standard)
            await until(20, "pagina") { s.currentURL?.path == "/zoom" && !s.isLoading }
            s.zoom(by: 0.1)
            XCTAssertEqual(WebSession.siteZoom(host: "127.0.0.1") != nil, stored, "privé: \(mode)")
        }
    }

    // 11. De laatste gewone tab sluiten naast een privétab: hij kwam na een herstart terug.
    func testClosingTheLastNormalTabIsRemembered() {
        let ws = workspace(); ws.addTab(url: video); let normal = ws.selected
        ws.close(ws.tabs[0])
        ws.addTab(url: server.url("/geheim"), privateMode: true)
        ws.close(normal)
        XCTAssertTrue(ws.tabs.allSatisfy(\.isPrivate))
        let again = TabSessionStore(defaults: defaults).restore()
        XCTAssertFalse(again?.tabs.contains { $0.id == normal.id } ?? false)
        XCTAssertFalse(again?.tabs.contains { $0.url?.path == "/geheim" } ?? false, "privé blijft privé")
    }

    // 12. "Clear" sloot ook het zichtbare tweede paneel van Split View.
    func testClearKeepsTheSecondPane() throws {
        let ws = workspace()
        for path in ["/a", "/b", "/c"] { ws.addTab(url: server.url(path)) }
        let b = ws.tabs.first { $0.currentURL?.path == "/b" }!
        ws.openSplit(with: b)
        try XCTSkipIf(ws.split == nil, "Split View staat uit")
        ws.clearLooseTabs()
        XCTAssertTrue(ws.tabs.contains { $0.id == b.id }); XCTAssertNotNil(ws.split)
        XCTAssertFalse(ws.tabs.contains { $0.currentURL?.path == "/a" })
    }
}
#endif
