#if os(macOS)
import AppKit
import Network
import SwiftUI
import WebKit
import XCTest
@testable import JoeToep

/// V34.2 — de Mac-app op werkruimteniveau: echte tabs, echte webweergaven, een eigen webserver op deze Mac en geen
/// zichtbare vensters. Instellingen worden alleen in dit proces overschreven (argumentdomein), zodat een draaiende
/// JoeToep er niets van merkt; wat de app zelf wegschrijft, zetten we na elke test terug.
@MainActor
class V342MacCase: XCTestCase {
    private(set) var suite = ""
    private var oldArguments: [String: Any] = [:]
    private var kept: [String: Any?] = [:]
    /// Sleutels die de app zelf in .standard schrijft.
    private static let written = [SpaceStore.key, SpaceStore.activeKey, BoostStore.key, TabGroupStore.key, SiteRules.key, "closedSyncIDsV22", "fileDownloadsV29", "historyV15", "bookmarksV15"]
    private static let defaults: [String: Any] = [
        V26Prefs.Key.spacesEnabled: true, V26Prefs.Key.pinnedEverywhere: true, V26Prefs.Key.splitEnabled: true, V26Prefs.Key.peekEnabled: true,
        V26Prefs.Key.peekShiftClick: true, V26Prefs.Key.boostsEnabled: true, "openNewTabsNextToCurrentV15": true, "switchToNewTabsV17": true,
        "backClosesTabV17": true, "newTabPageV192": true, "pipOnTabSwitchV16": true, "tabSwitcherOverviewV28": true]

    override func setUp() async throws {
        suite = "v342mac-" + UUID().uuidString
        for key in Self.written { kept[key] = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!)?[key]; UserDefaults.standard.removeObject(forKey: key) }
        oldArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        setting(Self.defaults)
    }
    override func tearDown() async throws {
        UserDefaults.standard.setVolatileDomain(oldArguments, forName: UserDefaults.argumentDomain)
        for (key, value) in kept { if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }
    /// Een instelling die alleen dit proces ziet.
    func setting(_ values: [String: Any]) {
        let now = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(now.merging(values) { $1 }, forName: UserDefaults.argumentDomain)
    }
    var store: UserDefaults { UserDefaults(suiteName: suite)! }
    func workspace() -> BrowserWorkspace { BrowserWorkspace(store: TabSessionStore(defaults: store)) }
    func url(_ path: String) -> URL { URL(string: "https://example.invalid" + path)! }
    func until(_ seconds: Double = 15, _ what: String, file: StaticString = #filePath, line: UInt = #line, _ ok: () async -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if await ok() { return }; try? await Task.sleep(for: .milliseconds(25)) }
        XCTFail("duurde te lang: " + what, file: file, line: line)
    }
    func js(_ s: WebSession, _ code: String) async -> Any? {
        await withCheckedContinuation { done in
            var sent = false
            s.webView.evaluateJavaScript(code) { v, _ in if !sent { sent = true; done.resume(returning: v) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if !sent { sent = true; done.resume(returning: nil) } }
        }
    }
    var snapshot: SettingsSnapshot { var s = SettingsSnapshot.standard; s.recordHistory = false; return s }
    func open(_ tab: BrowserTab, _ address: URL) async {
        let s = tab.session
        s.webView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        s.restoredURL = address; s.start(with: snapshot)
        await until(20, "pagina \(address.path)") { s.currentURL?.path == address.path && !s.isLoading }
    }
}

final class V342MacTabTests: V342MacCase {
    private func invariants(_ ws: BrowserWorkspace, _ step: String, file: StaticString = #filePath, line: UInt = #line) {
        let ids = ws.tabs.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "dubbel id na " + step, file: file, line: line)
        XCTAssertTrue(ids.contains(ws.selectedID), "gekozen tab bestaat niet na " + step, file: file, line: line)
        XCTAssertTrue(ws.isInActiveSpace(ws.selected), "gekozen tab staat niet in de Space die je ziet, na " + step, file: file, line: line)
        let pins = ws.tabs.map(\.pinned)
        XCTAssertEqual(pins, pins.sorted { $0 && !$1 }, "vastgezette tabs staan vooraan na " + step, file: file, line: line)
        // Elke tab staat in precies één lijst van de zijbalk van zijn eigen Space.
        for tab in ws.tabs {
            let space = ws.spaceID(of: tab)
            let shown = (tab.pinned ? ws.pinnedTabs(space: space) : ws.tabs(in: nil, space: space) + ws.groups(space: space).flatMap { ws.tabs(in: $0.id, space: space) }).filter { $0.id == tab.id }.count
            XCTAssertEqual(shown, 1, "tab staat \(shown)× in de zijbalk na " + step, file: file, line: line)
        }
        if let pair = ws.split { XCTAssertTrue(pair.contains(ws.selectedID) && ids.contains(pair.primary) && ids.contains(pair.secondary) && pair.primary != pair.secondary, "Split View klopt niet na " + step, file: file, line: line) }
    }

    /// Alles wat je met tabs kunt doen, door elkaar, met vaste toevalsreeksen.
    func testRandomTabWorkKeepsEverythingConsistent() {
        for seed in 1...12 {
            for key in [SpaceStore.key, SpaceStore.activeKey, TabGroupStore.key] { UserDefaults.standard.removeObject(forKey: key) }
            store.removePersistentDomain(forName: suite)
            let ws = workspace(); var g = SeededGenerator(seed: UInt64(seed)); var log: [String] = []
            for _ in 0..<160 {
                let tab = ws.tabs.randomElement(using: &g)!, other = ws.tabs.randomElement(using: &g)!
                let step: String
                switch Int.random(in: 0..<24, using: &g) {
                case 0...2: step = "nieuw"; ws.addTab(url: url("/\(Int.random(in: 0..<30, using: &g))"), after: Bool.random(using: &g) ? tab : nil)
                case 3: step = "privé"; ws.addPrivateTab()
                case 4...5: step = "sluiten"; ws.close(tab)
                case 6: step = "heropenen"; ws.reopenClosedTab()
                case 7: step = "heropenen 2"; ws.reopenClosedTab(at: 1)
                case 8...9: step = "vastzetten"; ws.togglePin(tab)
                case 10: step = "dupliceren"; ws.duplicate(tab)
                case 11: step = "verplaatsen"; ws.moveTab(id: tab.id, before: other.id)
                case 12: step = "naar einde"; ws.moveTabToEnd(id: tab.id)
                case 13: step = "stap"; ws.stepTab(id: tab.id, by: Bool.random(using: &g) ? 1 : -1)
                case 14: step = "Space erbij"; if ws.spaces.count < 4 { ws.addSpace(named: "S") }
                case 15: step = "Space wisselen"; ws.switchSpace(to: ws.spaces.randomElement(using: &g)!.id)
                case 16: step = "Space weg"; ws.deleteSpace(ws.spaces.randomElement(using: &g)!.id, closingTabs: Bool.random(using: &g))
                case 17: step = "tab naar Space"; ws.moveTab(tab, toSpace: ws.spaces.randomElement(using: &g)!.id)
                case 18: step = "groep"; if ws.isInActiveSpace(tab) { ws.newGroup(with: tab) }
                case 19: step = "in groep"; if ws.isInActiveSpace(tab), let group = ws.visibleGroups.randomElement(using: &g) { ws.setGroup(tab, to: group.id) }
                case 20: step = "Split View"; ws.toggleSplit()
                case 21: step = "split met"; ws.openSplit(with: tab)
                case 22: step = "uit pagina"; ws.openInNewTab(url("/link"), activate: Bool.random(using: &g), from: tab)
                default: step = "kiezen"; ws.select(tab)
                }
                log.append(step)
                invariants(ws, "\(step) (reeks \(seed), stap \(log.count))")
                if testRun!.failureCount > 0 { return }
            }
        }
    }


    /// Vastgezette tabs zie je in elke Space. Wat je daaruit opent, hoort in de Space waar je bent.
    func testFavouritesFromAnotherSpaceStayWhereYouAre() {
        func start() -> (BrowserWorkspace, BrowserTab, UUID) {
            for key in [SpaceStore.key, SpaceStore.activeKey, TabGroupStore.key] { UserDefaults.standard.removeObject(forKey: key) }
            store.removePersistentDomain(forName: suite)
            let ws = workspace(); ws.addTab(url: url("/favoriet")); let pin = ws.selected; ws.togglePin(pin)
            let work = ws.addSpace(named: "Werk")!.id
            ws.select(pin); XCTAssertEqual(ws.activeSpaceID, work)
            return (ws, pin, work)
        }
        do { let (ws, pin, work) = start(); ws.openInNewTab(url("/link"), activate: true, from: pin); XCTAssertEqual(ws.activeSpaceID, work, "link uit een favoriet") }
        do { let (ws, pin, work) = start(); ws.duplicate(pin); XCTAssertEqual(ws.activeSpaceID, work, "dupliceren") }
        do { let (ws, _, work) = start(); ws.openSplit(); ws.focusPane(ws.split!.secondary); XCTAssertEqual(ws.activeSpaceID, work, "Split View") }
        do { let (ws, pin, work) = start(); ws.openPeek(url("/peek"), from: pin); ws.expandPeek(); XCTAssertEqual(ws.activeSpaceID, work, "Peek") }
        do {
            let (ws, pin, work) = start(); let group = ws.newGroup(with: pin)
            XCTAssertEqual(ws.tabs(in: group.id, space: work).map(\.id), [pin.id], "nieuwe groep")
        }
        do {
            let (ws, pin, work) = start(); let group = ws.newGroup(named: "Lezen"); ws.setGroup(pin, to: group.id)
            XCTAssertEqual(ws.tabs(in: group.id, space: work).map(\.id), [pin.id], "in een groep gezet, dan zie je hem daar ook")
        }
    }


    func testClosedTabsGiveBackTheirMemory() async throws {
        let server = try MacPages(); defer { server.stop() }
        let ws = workspace(); weak var session: WebSession?; weak var web: WKWebView?; weak var tabRef: BrowserTab?
        for privately in [false, true] {
            await { @MainActor in
                ws.addTab(url: server.url("/een"), privateMode: privately); let tab = ws.selected
                await open(tab, server.url("/een"))
                session = tab.session; web = tab.session.webView; tabRef = tab
                ws.close(tab)
            }()
            await until(12, "webweergave vrij (privé \(privately))") { web == nil }
            XCTAssertNil(session, "sessie blijft hangen (privé \(privately))"); XCTAssertNil(tabRef)
        }
        await { @MainActor in
            ws.openPeek(server.url("/een"), from: ws.selected); let peek = ws.peekTab!
            await open(peek, server.url("/een")); web = peek.session.webView; ws.closePeek()
        }()
        await until(12, "Peek vrij") { web == nil }
    }

    func testClosedWorkspaceIsFreed() async {
        weak var gone: BrowserWorkspace?
        autoreleasepool { let ws = workspace(); ws.addTab(url: url("/a")); ws.togglePin(ws.selected); gone = ws }
        await until(5, "werkruimte vrij") { gone == nil }
    }

    func testPrivateTabsLeaveNoTrace() async throws {
        let server = try MacPages(); defer { server.stop() }
        let ws = workspace(); ws.addTab(url: url("/gewoon"))
        ws.addPrivateTab(); let secret = ws.selected
        secret.session.restoredURL = server.url("/geheim"); secret.session.webView.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        var with = snapshot; with.recordHistory = true; secret.session.start(with: with)
        await until(20, "privépagina") { secret.session.currentURL?.path == "/geheim" && !secret.session.isLoading }
        ws.duplicate(secret); XCTAssertTrue(ws.selected.isPrivate, "kopie van een privétab is privé")
        ws.openInNewTab(server.url("/geheim2"), activate: true, from: secret); XCTAssertTrue(ws.selected.isPrivate)
        ws.openPeek(server.url("/geheim3"), from: secret); XCTAssertEqual(ws.peekTab?.isPrivate, true)
        ws.expandPeek(); XCTAssertTrue(ws.selected.isPrivate)
        ws.select(secret); ws.select(ws.tabs[0]); ws.saveTabs()
        try await Task.sleep(for: .seconds(2))
        for tab in ws.tabs where tab.isPrivate { ws.close(tab) }
        XCTAssertFalse(ws.closedTabs.contains { $0.url?.path.contains("geheim") == true })
        TabPreviewDisk.waitForTests()
        func trace(_ d: UserDefaults, _ name: String) -> [String] {
            (d.persistentDomain(forName: name) ?? [:]).compactMap { key, value in
                let text = (value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
                return text.contains("geheim") ? key : nil
            }
        }
        XCTAssertEqual(trace(store, suite), [])
        XCTAssertEqual(trace(.standard, Bundle.main.bundleIdentifier!), [])
        XCTAssertFalse(BrowserLibrary.shared.history.contains { $0.url.path.contains("geheim") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: TabPreviewDisk.folder.appendingPathComponent(secret.id.uuidString + ".jpg").path))
    }

    func testClosingDuplicatesNeverTouchesPrivateTabs() {
        let ws = workspace(); ws.addTab(url: url("/zelfde")); let normal = ws.selected
        ws.addTab(url: url("/zelfde"), privateMode: true); let secret = ws.selected
        ws.addTab(url: url("/anders"))
        XCTAssertEqual(ws.closeDuplicateTabs(), 0)
        XCTAssertTrue(ws.tabs.contains { $0.id == normal.id }); XCTAssertTrue(ws.tabs.contains { $0.id == secret.id })
    }

    /// Peek ligt over de pagina heen: kies of open je iets anders, dan moet je dat ook zien.
    func testPeekMakesWayAndCloseTakesPeekFirst() {
        let ws = workspace(); ws.addTab(url: url("/a")); let a = ws.selected
        ws.addTab(url: url("/b")); let b = ws.selected
        ws.openPeek(url("/peek"), from: b); ws.select(a); XCTAssertNil(ws.peekTab, "andere tab gekozen")
        ws.openPeek(url("/peek"), from: a); ws.addTab(url: url("/c")); XCTAssertNil(ws.peekTab, "nieuwe tab"); ws.close(ws.selected)
        ws.openPeek(url("/peek"), from: a); ws.openInNewTab(url("/d"), activate: true, from: a); XCTAssertNil(ws.peekTab, "link in een nieuwe tab"); ws.close(ws.selected)
        ws.openPeek(url("/peek"), from: a); ws.addTab(url: url("/e"), activate: false); XCTAssertNotNil(ws.peekTab, "op de achtergrond geopend: Peek blijft")
        let count = ws.tabs.count
        ws.closeFront(); XCTAssertNil(ws.peekTab); XCTAssertEqual(ws.tabs.count, count, "⌘W sluit eerst Peek")
        let front = ws.selected; ws.closeFront(); XCTAssertFalse(ws.tabs.contains { $0.id == front.id })
        ws.openPeek(url("/houden"), from: ws.selected); let peek = ws.peekTab!; ws.expandPeek()
        XCTAssertEqual(ws.selected.id, peek.id); XCTAssertNil(ws.peekTab)
    }

    /// "Recent gesloten" is één lijst, hoeveel vensters er ook open zijn.
    func testTwoWindowsShareRecentlyClosed() {
        let shared = TabSessionStore(defaults: store)
        let one = BrowserWorkspace(store: shared), two = BrowserWorkspace(store: shared), elsewhere = workspace()
        func kept() -> [String] { TabSessionStore(defaults: store).loadClosed().compactMap { $0.url?.path } }
        one.addTab(url: url("/x")); one.close(one.selected); two.addTab(url: url("/y")); two.close(two.selected)
        XCTAssertEqual(kept(), ["/y", "/x"]); XCTAssertEqual(one.closedTabs, two.closedTabs)
        one.reopenClosedTab(); XCTAssertEqual(one.selected.currentURL?.path ?? one.selected.session.restoredURL?.path, "/y"); XCTAssertEqual(kept(), ["/x"])
        one.clearClosedTabs(); two.addTab(url: url("/z")); two.close(two.selected)
        XCTAssertEqual(kept(), ["/z"], "gewist blijft gewist")
        XCTAssertEqual(elsewhere.closedTabs, [], "een werkruimte met een andere opslag doet niet mee")
    }
}

final class V342MacPageTests: V342MacCase {
    func testAudioOnlyNeverJumpsToANewTab() {
        var inherited = 0
        for _ in 0..<300 {
            autoreleasepool {
                let old = WebSession(privateMode: true); MediaExtras.shared.toggleAudioOnly(on: old); old.closeTab()
            }
            autoreleasepool { let fresh = WebSession(privateMode: true); if MediaExtras.shared.state(for: fresh).audioOnly { inherited += 1 }; fresh.closeTab() }
        }
        XCTAssertEqual(inherited, 0, "een nieuwe tab begon zonder beeld")
    }
    /// Geen dubbele sneltoetsen. Botst er een met een standaarditem van macOS, dan haalt AppKit hem stil bij het onze weg:
    /// het item houdt dan ⌥/⇧ maar heeft geen toets meer.
    func testMenuShortcutsAreUniqueAndNoneIsLost() throws {
        var seen: [String: String] = [:], double: [String] = [], lost: [String] = []
        func walk(_ menu: NSMenu, _ path: String) {
            menu.update()
            for item in menu.items where !item.isSeparatorItem {
                let name = path + " › " + item.title, mask = item.keyEquivalentModifierMask
                if !item.keyEquivalent.isEmpty {
                    let key = "\(mask.rawValue)+\(item.keyEquivalent)"
                    if let first = seen[key] { if first != name { double.append("\(first) = \(name)") } } else { seen[key] = name }   // macOS zet soms zelf twee keer "Start Dictation" neer
                } else if !mask.isEmpty && mask != .command { lost.append(name) }
                if let sub = item.submenu { walk(sub, name) }
            }
        }
        walk(try XCTUnwrap(NSApp.mainMenu), "")
        XCTAssertGreaterThan(seen.count, 60); XCTAssertEqual(double, []); XCTAssertEqual(lost, [])
        let option = NSEvent.ModifierFlags([.command, .option]).rawValue
        XCTAssertEqual(seen["\(option)+w"], " › Tabs › Close Other Tabs", "⌥⌘W")
    }
    func testAddressesAndSearches() {
        func direct(_ s: String) -> String? { MediaPlatform.directURL(s)?.absoluteString }
        XCTAssertEqual(direct("nos.nl"), "https://nos.nl"); XCTAssertEqual(direct("nos.nl/a?b=c#d"), "https://nos.nl/a?b=c#d")
        XCTAssertEqual(direct("nos.nl?b=c"), "https://nos.nl?b=c"); XCTAssertEqual(direct("nos.nl#top"), "https://nos.nl#top")
        XCTAssertEqual(direct("example.com:8080/x"), "https://example.com:8080/x")
        for text in ["jan@voorbeeld.nl", "3.14", "1.2.3", "999.1.1.1", "hoe laat is het", "...", "", " ", "a:b", "nos.nl:x", "nos.nl:99999", "nos.nl:", "echt.waar?", "localhosts", "u.s.", "http://", "javascript:alert(1)"] { XCTAssertNil(direct(text), text) }
    }
    /// Leestekens in een zoekopdracht komen ongeschonden bij de site aan.
    func testSearchTermsArriveUnchanged() {
        func plain(_ s: String?) -> String? { s?.replacingOccurrences(of: "+", with: " ").removingPercentEncoding }
        func asked(_ p: MediaPlatform, _ q: String) -> String? {
            guard let u = p.url(for: q, webEngine: .google), let c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return nil }
            if let items = c.percentEncodedQueryItems { return items.count == 1 ? plain(items[0].value) : nil }
            let path = c.percentEncodedPath.components(separatedBy: "/search/")
            return path.count == 2 && !path[1].contains("/") ? path[1].removingPercentEncoding : nil
        }
        for q in ["R&B muziek", "C++ les", "AC/DC live", "50% korting", "wat=dit?", "naam #1", "日本 語", "a\\b", "“citaat” ‘x’"] {
            for p in MediaPlatform.allCases { XCTAssertEqual(asked(p, q), q, p.title) }
            for e in SearchEngine.allCases { XCTAssertEqual(e.url(for: q).flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems?.first?.value }?.replacingOccurrences(of: "+", with: " ").removingPercentEncoding, q, e.title) }
        }
    }
    func testFileNamesFitOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("v342-" + UUID().uuidString); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for raw in ["foto.jpg", "../../../weg.txt", "..", "", "a/b:c\\d.zip", String(repeating: "😀", count: 200) + ".mp4", String(repeating: "👨‍👩‍👧‍👦", count: 60) + ".mp4", String(repeating: "lang ", count: 80) + ".tar.gz", ".verborgen", "naam\n\u{0}\u{7}.pdf", "日本語".padding(toLength: 300, withPad: "語", startingAt: 0) + ".pdf"] {
            for _ in 0..<3 {
                let name = FileNames.unique(raw) { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
                let file = folder.appendingPathComponent(name)
                XCTAssertEqual(file.deletingLastPathComponent().standardizedFileURL.path, folder.standardizedFileURL.path); XCTAssertFalse(name.hasPrefix("."))
                XCTAssertNoThrow(try Data("x".utf8).write(to: file, options: .withoutOverwriting), String(raw.prefix(12)))
            }
        }
    }
}

/// Bladeren in één tab: zoeken in de pagina, stoppen, terug en vooruit, foutpagina, Boosts en Zap.
final class V342MacBrowsingTests: V342MacCase {
    private func page(_ server: MacPages, _ path: String = "/een") async -> (BrowserWorkspace, BrowserTab, WebSession) {
        let ws = workspace(); ws.addTab(url: server.url(path)); let tab = ws.selected
        await open(tab, server.url(path)); return (ws, tab, tab.session)
    }
    private func find(_ s: WebSession, _ text: String) async -> WebSession.FindState { await withCheckedContinuation { c in s.find(text) { c.resume(returning: $0) } } }
    private func next(_ s: WebSession, back: Bool = false) async -> WebSession.FindState {
        await withCheckedContinuation { c in back ? s.findPrevious { c.resume(returning: $0) } : s.findNext { c.resume(returning: $0) } }
    }
    private func go(_ s: WebSession, _ address: URL) async {
        s.load(address); await until(20, "pagina \(address.path)") { s.currentURL == address && !s.isLoading }
    }

    func testFindOnPage() async throws {
        let server = try MacPages(); defer { server.stop() }
        let (_, _, s) = await page(server)
        _ = await js(s, "document.body.innerHTML='<p id=a>Kat kat KAT</p><p id=t>İİİİ İstanbul kat</p><p id=q>zeg \"hoi\" \\\\ &lt;/scr'+'ipt&gt; 100% (a+b)</p><p style=\"display:none\">kat</p>';1")
        let before = await js(s, "document.body.textContent") as? String
        var f = await find(s, "kat"); XCTAssertEqual(f, .init(count: 4, index: 1), "ook na Turkse letters, en niet in verborgen tekst")
        let marked = await js(s, "[...document.querySelectorAll('mark')].map(m=>m.textContent).join()") as? String
        XCTAssertEqual(marked, "Kat,kat,KAT,kat")
        f = await next(s); XCTAssertEqual(f.index, 2); f = await next(s, back: true); f = await next(s, back: true); XCTAssertEqual(f.index, 4, "rond")
        for text in ["\"hoi\"", "\\", "</script>", "100%", "(a+b)"] { f = await find(s, text); XCTAssertEqual(f.count, 1, text) }
        f = await find(s, "bestaat niet\u{2028}'"); XCTAssertEqual(f, .init()); f = await next(s); XCTAssertEqual(f, .init())
        _ = await find(s, "kat"); s.clearFindHighlights(); try await Task.sleep(for: .milliseconds(200))
        let after = await js(s, "document.body.textContent+document.querySelectorAll('mark').length") as? String
        XCTAssertEqual(after, (before ?? "") + "0", "de pagina is weer precies zoals hij was")
    }
    func testBackForwardStopAndReload() async throws {
        let server = try MacPages(); defer { server.stop() }
        let (ws, tab, s) = await page(server)
        await go(s, server.url("/twee")); await go(s, server.url("/drie"))
        s.goBack(); await until(15, "terug") { s.currentURL?.path == "/twee" && !s.isLoading }
        XCTAssertTrue(s.canGoBack); XCTAssertTrue(s.canGoForward)
        s.goForward(); await until(15, "vooruit") { s.currentURL?.path == "/drie" && !s.isLoading }; XCTAssertFalse(s.canGoForward)
        s.load(server.url("/hang")); XCTAssertTrue(s.isLoading); try await Task.sleep(for: .milliseconds(700)); XCTAssertTrue(s.isLoading)
        s.stopLoading(); XCTAssertFalse(s.isLoading); try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(s.isLoading); XCTAssertEqual(s.webView.url?.path, "/drie", "de pagina die er stond blijft")
        _ = await js(s, "document.body.dataset.oud=1;1"); s.reload()
        await until(15, "vernieuwd") {
            guard !s.isLoading else { return false }
            return await self.js(s, "document.body.dataset.oud||'nieuw'") as? String == "nieuw"
        }
        s.goBack(); await until(15, "terug 1") { s.currentURL?.path == "/twee" && !s.isLoading }
        s.goBack(); await until(15, "terug 2") { s.currentURL?.path == "/een" && !s.isLoading }
        s.goBack(); XCTAssertFalse(ws.tabs.contains { $0.id == tab.id }, "terug op de eerste pagina sluit de tab")
    }
    func testZapEndsWithThePageAndCanBeUndone() async throws {
        let server = try MacPages(); defer { server.stop() }
        let (_, _, s) = await page(server)
        func shown(_ id: String) async -> Bool { (await js(s, "getComputedStyle(document.getElementById('\(id)')).display")) as? String == "block" }
        _ = await js(s, "document.body.insertAdjacentHTML('beforeend','<div id=reclame>Reclame</div><div id=tekst>Tekst</div>');1")
        s.startZap(); await until(5, "Zap aan") { s.isZapping }
        _ = await js(s, "document.getElementById('reclame').click();1")
        await until(5, "bewaard") { BoostStore.boost(for: s.currentURL)?.hiddenSelectors == ["#reclame"] }
        var ad = await shown("reclame"), text = await shown("tekst"); XCTAssertFalse(ad); XCTAssertTrue(text)
        s.undoZap(); await until(5, "terug") { await shown("reclame") }; XCTAssertNil(BoostStore.boost(for: s.currentURL))
        s.undoZap(); s.undoZap()
        _ = await js(s, "document.getElementById('reclame').click();1"); await until(5, "bewaard 2") { BoostStore.boost(for: s.currentURL) != nil }
        await go(s, server.url("/twee"))
        XCTAssertFalse(s.isZapping, "Zap hoort bij de pagina waar je hem aanzette; de balk bleef staan en de tab kon nooit meer slapen")
        _ = await js(s, "document.body.insertAdjacentHTML('beforeend','<div id=reclame>Reclame</div><div id=tekst>Tekst</div>');1")
        ad = await shown("reclame"); text = await shown("tekst"); XCTAssertFalse(ad, "Boost werkt ook op de volgende pagina"); XCTAssertTrue(text)
        BoostStore.saveAll([:]); await until(5, "Boost weg") { await shown("reclame") }
    }
    func testUnreachablePageCanBeReloadedOnceTheServerIsBack() async throws {
        var server = try MacPages(); let port = server.port
        let (_, _, s) = await page(server); server.stop(); try await Task.sleep(for: .milliseconds(300))
        s.load(server.url("/later")); await until(60, "melding") { !s.isLoading && s.notice != nil }
        XCTAssertNotEqual(s.webView.url?.path, "/later")
        server = try MacPages(port: port); defer { server.stop() }
        s.reload(); await until(20, "alsnog geladen") { s.currentURL?.path == "/later" && !s.isLoading }
        XCTAssertEqual(s.webView.title, "Pagina /later")
    }
}

/// Gewone downloads, met een server die halverwege wacht. Alles komt in een eigen tijdelijke map.
final class V342MacDownloadTests: V342MacCase {
    private var folder = URL(fileURLWithPath: "/"), normal: URL?
    private let downloads = FileDownloads.shared
    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("v342dl-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); normal = FileDownloads.testFolder; FileDownloads.testFolder = folder
    }
    override func tearDown() async throws {
        downloads.items.forEach(downloads.remove)
        FileDownloads.testFolder = normal; try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }
    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
    private func item(_ name: String) -> FileDownload? { downloads.items.first { $0.name.hasPrefix(name) } }
    /// Een geladen tab waarin een download loopt en op de helft wacht.
    private func start(_ ws: BrowserWorkspace, _ server: MacPages, _ name: String, privately: Bool = false) async -> BrowserTab {
        ws.addTab(url: server.url("/een"), privateMode: privately); let tab = ws.selected
        await open(tab, server.url("/een"))
        tab.session.load(server.url("/" + name))
        await until(15, "download begonnen") { item(name) != nil }
        return tab
    }

    func testDownloadArrivesWhole() async throws {
        let server = try MacPages(); defer { server.stop() }
        let ws = workspace(); _ = await start(ws, server, "traag1")
        XCTAssertEqual(item("traag1")?.state, .running); server.finishDownloads()
        await until(15, "klaar") { item("traag1")?.state == .done }
        XCTAssertEqual(files, ["traag1.zip"]); XCTAssertEqual(item("traag1")?.bytes, 200_000)
        ws.selected.session.load(server.url("/traag1")); await until(15, "nog een keer") { downloads.items.count == 2 }
        server.finishDownloads(); await until(15, "klaar 2") { downloads.running == 0 }
        XCTAssertEqual(files, ["traag1 2.zip", "traag1.zip"], "zelfde naam: het eerste bestand blijft staan")
    }
    func testCancelLeavesNothingBehind() async throws {
        let server = try MacPages(); defer { server.stop() }
        let ws = workspace(); _ = await start(ws, server, "traag2")
        downloads.cancel(try XCTUnwrap(item("traag2"))); server.finishDownloads()
        try await Task.sleep(for: .seconds(1)); XCTAssertEqual(files, []); XCTAssertTrue(downloads.items.isEmpty)
    }
    func testBrokenDownloadSaysSoAndLeavesNoHalfFile() async throws {
        let server = try MacPages(); defer { server.stop() }
        let ws = workspace(); _ = await start(ws, server, "traag3")
        server.finishDownloads(broken: true)
        await until(15, "mislukt") { item("traag3")?.state == .failed }
        XCTAssertNotNil(item("traag3")?.error); try await Task.sleep(for: .milliseconds(300)); XCTAssertEqual(files, [], "half bestand")
    }
    func testRetryWithoutConnectionKeepsTheDownloadInTheList() async throws {
        let server = try MacPages()
        let ws = workspace(); _ = await start(ws, server, "traag4")
        server.finishDownloads(broken: true); await until(15, "mislukt") { item("traag4")?.state == .failed }
        server.stop(); BrowserWorkspace.active = ws
        downloads.retry(try XCTUnwrap(item("traag4"))); try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(item("traag4")?.state, .failed, "nog steeds opnieuw te proberen")
        XCTAssertEqual(downloads.items.count, 1)
    }
    func testDownloadSurvivesClosingItsTab() async throws {
        let server = try MacPages(); defer { server.stop() }
        for privately in [false, true] {
            let ws = workspace(); let name = "traag5\(privately)"; let tab = await start(ws, server, name, privately: privately)
            ws.addTab(url: nil); ws.close(tab); try await Task.sleep(for: .seconds(1)); server.finishDownloads()
            await until(10, "klaar na sluiten, privé \(privately)") { item(name)?.state != .running }
            XCTAssertEqual(item(name)?.state, .done, "privé \(privately): \(item(name)?.error ?? "")")
        }
    }
    func testDownloadSurvivesSleep() async throws {
        let server = try MacPages(); defer { server.stop() }
        let ws = workspace(); let tab = await start(ws, server, "traag6"); ws.addTab(url: nil); tab.session.isVisibleTab = false
        await until(5, "rust") { !tab.session.isLoading }
        _ = await TabSleeper.shared.sleep(tab, in: ws, force: true); try await Task.sleep(for: .seconds(1)); server.finishDownloads()
        await until(10, "klaar") { item("traag6")?.state != .running }
        XCTAssertEqual(item("traag6")?.state, .done, item("traag6")?.error ?? "")
    }
    /// Een afgebroken download van gisteren, en jij hebt intussen zelf een goed bestand met die naam: opnieuw proberen mag dat nooit wissen.
    func testRetryNeverDeletesAnotherFileWithTheSameName() async throws {
        let server = try MacPages()
        let ws = workspace(); _ = await start(ws, server, "traag9"); server.finishDownloads()
        await until(15, "klaar") { item("traag9")?.state == .done }
        let goed = try XCTUnwrap(item("traag9")); XCTAssertEqual(files, ["traag9.zip"])
        server.stop(); BrowserWorkspace.active = ws
        downloads.retry(goed); await until(15, "mislukt") { item("traag9")?.state == .failed }
        XCTAssertEqual(files, ["traag9.zip"], "het bestand dat er al stond is weg")
    }
    func testPrivateDownloadIsNotRemembered() async throws {
        let server = try MacPages(); defer { server.stop() }
        let ws = workspace(); _ = await start(ws, server, "traag7geheim", privately: true); server.finishDownloads()
        await until(15, "klaar") { item("traag7")?.state == .done }
        XCTAssertEqual(files, ["traag7geheim.zip"])
        _ = await start(ws, server, "traag8gewoon"); server.finishDownloads(); await until(15, "klaar") { item("traag8")?.state == .done }
        let saved = UserDefaults.standard.data(forKey: "fileDownloadsV29").map { String(decoding: $0, as: UTF8.self) } ?? ""
        XCTAssertTrue(saved.contains("traag8gewoon")); XCTAssertFalse(saved.contains("traag7geheim"), "naam en adres van een privédownload worden bewaard")
    }
}

/// Kleine webserver op deze Mac.
final class MacPages {
    private let listener: NWListener, queue = DispatchQueue(label: "V342.pages")
    private var open: [NWConnection] = []
    /// Vastgehouden downloads (`/traag…`): pas verder als de test het zegt.
    private var waiting: [NWConnection] = []
    var port: NWEndpoint.Port { listener.port! }
    init(port: NWEndpoint.Port = .any) throws {
        let local = NWParameters.tcp; local.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)   // alleen deze Mac
        local.allowLocalEndpointReuse = true
        listener = try NWListener(using: local)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in guard let self else { return }; self.open.append(c); c.start(queue: self.queue); self.serve(c) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else { throw URLError(.cannotConnectToHost) }
    }
    private func serve(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, _ in
            guard let self, let data, let path = String(data: data, encoding: .utf8)?.split(separator: " ").dropFirst().first.map(String.init) else { return }
            if path.hasPrefix("/traag") {
                c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: application/zip\r\nContent-Disposition: attachment; filename=\"\(path.dropFirst()).zip\"\r\nContent-Length: 200000\r\nConnection: close\r\n\r\n".utf8) + Data(count: 100_000), completion: .idempotent)
                self.waiting.append(c)
            } else if path.hasPrefix("/film") {   // V34.3.1: een echt videobestand
                let film = Bundle(for: MacPages.self).url(forResource: "StilleFilmV3431", withExtension: "mp4").flatMap { try? Data(contentsOf: $0) } ?? Data()
                c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nContent-Length: \(film.count)\r\n\r\n".utf8) + film, completion: .idempotent)
            } else if path.hasPrefix("/weg") {
                c.send(content: Data("HTTP/1.1 404 Not Found\r\nContent-Type: text/plain\r\nContent-Length: 3\r\n\r\nweg".utf8), completion: .idempotent)
            } else if !path.contains("/hang") {
                let body = "<!doctype html><title>Pagina \(path)</title><body><p>pagina \(path)</p><input id=q>"
                c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8), completion: .idempotent)
            }
            if !done { self.serve(c) }
        }
    }
    /// De tweede helft sturen, of de verbinding verbreken.
    func finishDownloads(broken: Bool = false) {
        queue.sync { for c in waiting { if broken { c.cancel() } else { c.send(content: Data(count: 100_000), completion: .contentProcessed { _ in c.cancel() }) } }; waiting = [] }
    }
    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)\(path)")! }
    func stop() { queue.sync { open.forEach { $0.cancel() }; open = [] }; listener.cancel() }
}
#endif
