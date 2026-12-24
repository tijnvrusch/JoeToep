#if os(macOS)
import Network
import WebKit
import XCTest
@testable import JoeToep

/// V33 — een tab laten slapen geeft echt een proces terug, en hij komt terug waar je was. Met een eigen webserver.
@MainActor
final class V33SleepTests: XCTestCase {
    private final class Server {
        let listener: NWListener
        var base: String { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)" }
        init() throws {
            listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { c in
                c.start(queue: .global())
                c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                    let path = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                    let body = "<!doctype html><title>Pagina \(path)</title><body style='margin:0'><input id=naam name=naam><input id=q name=q><div style='height:6000px'>\(path)</div>"
                    c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8), completion: .contentProcessed { _ in c.cancel() })
                }
            }
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
            listener.start(queue: .global()); _ = ready.wait(timeout: .now() + 5)
        }
        deinit { listener.cancel() }
    }
    private var server: Server!, suite = "", window: NSWindow!
    override func setUp() async throws { server = try Server(); suite = "v33s-" + UUID().uuidString }
    override func tearDown() async throws { server = nil; window?.close(); window = nil; UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    private func workspace() -> BrowserWorkspace { BrowserWorkspace(store: TabSessionStore(defaults: UserDefaults(suiteName: suite)!)) }
    private func until(_ s: Double, _ what: String, _ ok: () async -> Bool) async {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if await ok() { return }; try? await Task.sleep(for: .milliseconds(40)) }
        XCTFail("duurde te lang: " + what)
    }
    private func js(_ s: WebSession, _ code: String) async -> Any? {
        await withCheckedContinuation { done in
            var sent = false
            s.webView.evaluateJavaScript(code) { v, _ in if !sent { sent = true; done.resume(returning: v) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if !sent { sent = true; done.resume(returning: nil) } }
        }
    }
    /// Een geladen tab die niet in beeld is, met twee bezochte pagina's.
    private func loaded(_ ws: BrowserWorkspace) async -> BrowserTab {
        ws.addTab(url: URL(string: server.base + "/een")!)
        let tab = ws.selected, s = tab.session
        s.webView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        window = NSWindow(contentRect: s.webView.frame, styleMask: [.titled], backing: .buffered, defer: false); window.isReleasedWhenClosed = false
        window.contentView?.addSubview(s.webView)
        s.start(with: AppSettings(defaults: UserDefaults(suiteName: suite)!).snapshot)
        await until(20, "eerste pagina") { s.currentURL?.path == "/een" && !s.isLoading && s.webView.title == "Pagina /een" }
        s.load(URL(string: server.base + "/twee")!)
        await until(20, "tweede pagina") { s.currentURL?.path == "/twee" && !s.isLoading && s.webView.title == "Pagina /twee" }
        ws.addTab(url: nil); s.isVisibleTab = false
        return tab
    }

    /// Een tab dempen mag de video zelf niet aanraken: YouTube onthoudt dat voor alle tabs.
    func testMutingATabLeavesThePlayerAlone() async {
        let ws = workspace(), s = await loaded(ws).session
        _ = await js(s, "document.body.appendChild(Object.assign(document.createElement('video'),{id:'v'}));1")
        s.setTabMuted(true)
        XCTAssertTrue(JTIsPageMuted(s.webView))
        let muted = await js(s, "document.getElementById('v').muted") as? Bool
        XCTAssertEqual(muted, false)
        s.load(URL(string: server.base + "/drie")!)
        await until(20, "derde pagina") { s.currentURL?.path == "/drie" && !s.isLoading }
        XCTAssertTrue(JTIsPageMuted(s.webView), "blijft gedempt op de volgende pagina")
        s.holdsPageAudio = true; s.applyPageMute(); s.holdsPageAudio = false; s.applyPageMute()
        XCTAssertTrue(JTIsPageMuted(s.webView), "het einde van de AirPods-aanloop heft jouw demping niet op")
        s.setTabMuted(false); XCTAssertFalse(JTIsPageMuted(s.webView))
    }

    func testSleepFreesTheProcessAndWakesAtTheSamePlace() async {
        let ws = workspace(), tab = await loaded(ws), s = tab.session
        _ = await js(s, "scrollTo(0,2400);1"); try? await Task.sleep(for: .milliseconds(400))
        let pid = JTWebProcessIdentifier(s.webView)
        XCTAssertGreaterThan(pid, 0); XCTAssertTrue(JTWebProcesses().contains { ($0["pid"] as? NSNumber)?.int32Value == pid })
        let slept = await TabSleeper.shared.sleep(tab, in: ws)
        XCTAssertTrue(slept)
        await until(10, "slaapt") { s.isAsleep }
        await until(10, "proces weg") { !JTWebProcesses().contains { ($0["pid"] as? NSNumber)?.int32Value == pid && !(($0["views"] as? [Any])?.isEmpty ?? true) } && kill(pid, 0) != 0 }
        XCTAssertEqual(tab.currentURL?.path, "/twee"); XCTAssertTrue(tab.title.contains("twee") || tab.fullTitle.contains("twee"), tab.title)
        let again = await TabSleeper.shared.sleep(tab, in: ws); XCTAssertFalse(again, "slaapt al")
        // Openen: zelfde pagina, geschiedenis en scrollpositie.
        s.recoverWebProcessIfNeeded()
        XCTAssertFalse(s.isAsleep)
        await until(20, "weer geladen") { !s.isLoading && s.webView.title == "Pagina /twee" }
        XCTAssertTrue(s.webView.canGoBack, "terug-geschiedenis bewaard")
        await until(10, "scrollpositie") { abs(((await self.js(s, "scrollY")) as? Double ?? 0) - 2400) < 5 }
    }
    func testHalfFilledFormStaysAwakeUnlessYouAsk() async {
        let ws = workspace(), tab = await loaded(ws), s = tab.session
        _ = await js(s, "document.getElementById('q').value='zoekterm';1")
        _ = await js(s, "document.getElementById('naam').value='Een lang verhaal';1")
        let polite = await TabSleeper.shared.sleep(tab, in: ws); XCTAssertFalse(polite); XCTAssertFalse(s.isAsleep)
        _ = await js(s, "document.getElementById('naam').value='';1")
        let search = await TabSleeper.shared.sleep(tab, in: ws); XCTAssertTrue(search, "een zoekveld telt niet als formulier")
    }
    func testSelectedTabNeverSleepsAndManyRoundsStayHealthy() async {
        let ws = workspace(), tab = await loaded(ws), s = tab.session
        let selected = await TabSleeper.shared.sleep(ws.selected, in: ws, force: true); XCTAssertFalse(selected)
        for round in 0..<8 {
            let ok = await TabSleeper.shared.sleep(tab, in: ws); XCTAssertTrue(ok, "ronde \(round)")
            await until(10, "slaapt \(round)") { s.isAsleep }
            s.wake()
            await until(20, "wakker \(round)") { !s.isLoading && s.webView.title == "Pagina /twee" && s.currentURL?.path == "/twee" }
        }
        XCTAssertFalse(s.needsProcessRecovery)
    }
    func testTaskManagerSeesTheTab() async {
        let ws = workspace(), tab = await loaded(ws)
        let m = TaskMonitor(); m.refresh(); try? await Task.sleep(for: .milliseconds(400)); m.refresh()
        let row = m.rows.first { $0.id == tab.id.uuidString }
        XCTAssertNotNil(row); XCTAssertGreaterThan(row?.memory ?? 0, 1_000_000); XCTAssertNotNil(row?.cpu); XCTAssertEqual(row?.canSleep, true)
        XCTAssertGreaterThan(m.rows.first { $0.id == "app" }?.memory ?? 0, 10_000_000)
        XCTAssertEqual(m.total, m.rows.reduce(0) { $0 + $1.memory })
    }
}
#endif
