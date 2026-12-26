import Combine
import Network
import WebKit
import XCTest
@testable import JoeToep

/// V34.1 — uitleg in een tab zonder pagina, en het focusfilter dat je per tab opzij kunt zetten.
@MainActor final class V341FeatureTests: XCTestCase {
    private func url(_ s: String) -> URL { URL(string: s)! }

    func testOpenAnywayOnlyLiftsTheChosenFilter() {
        let all = SettingsSnapshot.standard
        let short = url("https://www.youtube.com/shorts/abc"), post = url("https://www.youtube.com/@NASA/posts"), premium = url("https://www.youtube.com/premium")
        XCTAssertEqual(NavigationPolicy(settings: all).decision(for: short), .block(.shorts))
        let opened = all.allowing([.shorts])
        XCTAssertEqual(NavigationPolicy(settings: opened).decision(for: short), .allow)
        XCTAssertEqual(NavigationPolicy(settings: opened).decision(for: post), .block(.posts), "de rest blijft gefilterd")
        XCTAssertEqual(NavigationPolicy(settings: opened).decision(for: premium), .block(.premium))
        XCTAssertEqual(all.allowing([]), all)
        XCTAssertEqual(NavigationPolicy(settings: all.allowing([.shorts, .posts, .premium])).decision(for: post), .allow)
    }

    func testEveryProblemExplainsItselfAndOffersOneWayOut() {
        let kinds: [PageProblem.Kind] = [.filtered(.shorts), .filtered(.posts), .filtered(.premium), .offline, .stopped, .failed("The server didn’t answer.")]
        for kind in kinds {
            let p = PageProblem(kind: kind, url: url("https://www.youtube.com/@NASA/posts"))
            XCTAssertFalse(p.title.isEmpty); XCTAssertFalse(p.message.isEmpty); XCTAssertFalse(p.symbol.isEmpty)
            XCTAssertEqual(p.site, "youtube.com")
            if case .filtered = kind { XCTAssertEqual(p.action, "Open Anyway") } else { XCTAssertEqual(p.action, "Try Again") }
        }
        XCTAssertEqual(PageProblem(kind: .offline, url: url("http://wwwdc.example/x")).site, "wwwdc.example", "alleen een echte www. valt weg")
    }

    /// Een nieuwe tab met een tegengehouden adres bleef zwart.
    func testBlockedFirstPageExplainsInsteadOfStayingBlack() async throws {
        let session = WebSession(privateMode: true)
        defer { session.closeTab() }
        var settings = SettingsSnapshot.standard; settings.blockShortsNavigation = true
        session.restoredURL = url("https://www.youtube.com/shorts/abc")   // zo opent een link in een nieuwe tab
        session.start(with: settings)
        for _ in 0..<400 where session.problem == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(session.problem?.kind, .filtered(.shorts))
        XCTAssertFalse(session.isLoading); XCTAssertNil(session.notice, "één uitleg is genoeg")
        XCTAssertEqual(session.shownURL?.path, "/shorts/abc", "adres blijft zichtbaar")
    }

    func testUnreachableFirstPageOffersTryAgain() async throws {
        let session = WebSession(privateMode: true)
        defer { session.closeTab() }
        session.restoredURL = url("http://127.0.0.1:9/niets")   // deze poort weigert WebKit meteen
        session.start(with: .standard)
        for _ in 0..<400 where session.problem == nil { try await Task.sleep(for: .milliseconds(50)) }
        guard case .failed = session.problem?.kind else { return XCTFail("geen uitleg: \(String(describing: session.problem))") }
        var seen: [Bool] = []; let watch = session.$problem.dropFirst().sink { seen.append($0 != nil) }
        defer { watch.cancel() }
        session.resolveProblem()
        for _ in 0..<100 where seen.count < 2 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(seen, [false, true], "opnieuw proberen haalt de uitleg weg; lukt het weer niet, dan komt hij terug")
    }

    /// ✕ en laadbalk horen meteen te verschijnen en mogen nooit blijven hangen.
    func testLoadingStateStartsAtOnceAndAlwaysEnds() async throws {
        let server = try LocalPages(); defer { server.stop() }
        let session = WebSession(privateMode: true); defer { session.closeTab() }
        session.restoredURL = server.url("/een"); session.start(with: .standard)
        func settle(_ what: String) async throws {
            for _ in 0..<200 where session.isLoading { try await Task.sleep(for: .milliseconds(25)) }
            XCTAssertFalse(session.isLoading, what)
        }
        for _ in 0..<200 where session.currentURL == nil || session.isLoading { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(session.currentURL?.path, "/een")
        session.load(server.url("/twee")); XCTAssertTrue(session.isLoading, "meteen, niet pas na het antwoord")
        try await settle("gewone pagina"); XCTAssertEqual(session.currentURL?.path, "/twee")
        session.reload(); XCTAssertTrue(session.isLoading); try await settle("vernieuwen")
        // Naar een plek op dezelfde pagina: WebKit begint dan geen lading en meldt dus ook geen einde.
        session.load(URL(string: server.url("/twee").absoluteString + "#onder")!); try await settle("anker")
        // Stoppen terwijl de server niet antwoordt, en meteen na het openen.
        session.load(server.url("/hang")); try await Task.sleep(for: .milliseconds(300)); XCTAssertTrue(session.isLoading)
        session.stopLoading(); XCTAssertFalse(session.isLoading)
        session.load(server.url("/een")); session.stopLoading(); XCTAssertFalse(session.isLoading)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(session.isLoading); XCTAssertEqual(session.currentURL?.path, "/twee", "gestopt vóór het begin: er is niets geopend")
        // Iets anders openen terwijl de vorige pagina nog laadt: ✕ en laadbalk knipperen niet.
        session.load(server.url("/hang")); try await Task.sleep(for: .milliseconds(300))
        var states: [Bool] = []; let watch = session.$isLoading.dropFirst().sink { states.append($0) }
        session.load(server.url("/een")); try await settle("vervangen"); watch.cancel()
        XCTAssertEqual(session.currentURL?.path, "/een"); XCTAssertEqual(states.filter { !$0 }.count, 1, "\(states)")
        // Tegengehouden adres vanaf een gewone pagina: melding met een knop, geen eeuwige laadbalk.
        session.load(url("https://www.youtube.com/shorts/abc")); try await settle("tegengehouden")
        XCTAssertNil(session.problem); XCTAssertEqual(session.notice?.action, "Open Anyway")
    }

    func testWarmProcessRule() {
        XCTAssertTrue(WarmProcessRule.allowed(lowPower: false, background: false, sinceWarning: nil))
        XCTAssertFalse(WarmProcessRule.allowed(lowPower: true, background: false, sinceWarning: nil), "energiebesparing")
        XCTAssertFalse(WarmProcessRule.allowed(lowPower: false, background: true, sinceWarning: nil), "achtergrond")
        XCTAssertFalse(WarmProcessRule.allowed(lowPower: false, background: false, sinceWarning: 30), "net te weinig geheugen")
        XCTAssertTrue(WarmProcessRule.allowed(lowPower: false, background: false, sinceWarning: 121))
    }

    /// Filterupdates kwamen nooit aan: de gecompileerde lijst hield altijd dezelfde naam. Nu hoort er een vingerafdruk bij.
    func testFilterListsAreNamedAfterTheirContent() async throws {
        let failures = await ContentFilterController().prepare()
        XCTAssertEqual(failures, [])
        let id = ContentFilterController.definitionsID
        XCTAssertEqual(id.count, 12); XCTAssertTrue(id.allSatisfy(\.isHexDigit))
        let names = await withCheckedContinuation { done in WKContentRuleListStore.default().getAvailableContentRuleListIdentifiers { done.resume(returning: $0 ?? []) } }
        XCTAssertTrue(names.contains("JoeToep.filters.\(id).shorts"), "\(names)")
    }
}

/// Kleine webserver op deze Mac: elke pagina antwoordt meteen, `/hang` nooit.
private final class LocalPages {
    private let listener: NWListener
    private var open: [NWConnection] = []
    private let queue = DispatchQueue(label: "V341.pages")
    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            self.open.append(c); c.start(queue: self.queue); self.serve(c)
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else { throw URLError(.cannotConnectToHost) }
    }
    private func serve(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, _ in
            guard let data, let line = String(data: data, encoding: .utf8)?.components(separatedBy: "\r\n").first else { return }
            if !line.contains("/hang") {
                let body = "<!doctype html><title>\(line)</title><p style='height:3000px'>pagina</p><p id=onder>onder</p>"
                c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8), completion: .idempotent)
            }
            if !done { self?.serve(c) }
        }
    }
    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)\(path)")! }
    func stop() { queue.sync { open.forEach { $0.cancel() } }; listener.cancel() }
}
