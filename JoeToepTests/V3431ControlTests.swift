#if os(macOS)
import Network
import WebKit
import XCTest
@testable import JoeToep

/// V34.3.1 — de bediening van JoeToep (snelheidsknoppen en -toetsen, Watch, widgets) op een gewone website en op een
/// nagemaakte YouTube-pagina, in de echte webweergave. De pagina's spelen stilte: je hoort er niets van.
final class V3431ControlTests: V342MacCase {
    /// Een minuut beeld met een stil geluidsspoor. Als blob, want in een `data:`-adres kan WebKit niet spoelen.
    private static let film: String = {
        let data = Bundle(for: V3431ControlTests.self).url(forResource: "StilleFilmV3431", withExtension: "mp4").flatMap { try? Data(contentsOf: $0) } ?? Data()
        return "URL.createObjectURL(new Blob([Uint8Array.from(atob('\(data.base64EncodedString())'),c=>c.charCodeAt(0))],{type:'video/mp4'}))"
    }()
    /// Geen SponsorBlock: die vraagt echte gegevens op, en "aaaaaaaaaaa" heeft daar een intro die de test zou overslaan.
    override var snapshot: SettingsSnapshot { var s = super.snapshot; s.sponsorBlock.enabled = false; return s }
    private var desk: BrowserWorkspace?
    override func tearDown() async throws { desk = nil; try await super.tearDown() }
    private func site(_ body: String) async throws -> WebSession {
        let server = try MacPages(); addTeardownBlock { server.stop() }
        let ws = workspace(); desk = ws; ws.addTab(url: server.url("/site")); let tab = ws.selected
        await open(tab, server.url("/site"))
        let s = tab.session
        // In een venster van vier punten in de hoek: WebKit laadt en spoelt geen video in een pagina die nergens te zien is.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 4, height: 4), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.ignoresMouseEvents = true; window.level = .statusBar; window.isExcludedFromWindowsMenu = true
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 4, height: 4)); window.contentView?.addSubview(s.webView); window.orderFrontRegardless()
        addTeardownBlock { @MainActor in s.closeTab(); window.contentView = nil; window.close() }
        _ = await js(s, "document.body.innerHTML=`\(body)`;1")
        return s
    }
    /// Een gewone site met een spelende video. De app krijgt daar geen berichten van, dus we vragen het de pagina zelf.
    private func playing(_ body: String = "<video id=v loop style='width:400px;height:200px'></video>") async throws -> WebSession {
        let s = try await site(body)
        _ = await js(s, "{const film=\(Self.film);for(const m of document.querySelectorAll('video,audio'))m.src=film}v.play().catch(()=>{});1")
        // V34.4: op GitHub's Mac (geen videokaart) sluit WebKit soms zijn vastgelopen videoproces; de video is dan dood. Opnieuw laden, hooguit vier keer.
        // Lukt dat niet, dan meteen stoppen: doorwachten kostte vier minuten, en dan kwam de herkansing nooit aan de beurt.
        for _ in 1...4 {
            let end = Date().addingTimeInterval(12)
            while Date() < end { if await number(s, "v.currentTime") > 0 { return s }; try await Task.sleep(for: .milliseconds(100)) }
            _ = await js(s, "for(const m of document.querySelectorAll('video,audio'))m.load();v.play().catch(()=>{});1")
        }
        struct VideoDoesNotStart: Error {}
        throw VideoDoesNotStart()
    }
    /// YouTube zonder YouTube: hetzelfde adres en dezelfde speler-opdrachten. Net als de echte kent hij geen snelheid boven 2×.
    private func youtube() async throws -> WebSession {
        let s = try await site("")
        let html = """
        <!doctype html><title>Video</title><body><div id=movie_player class=html5-video-player><video id=v class=html5-main-video loop style='width:640px;height:360px'></video></div><script>
        var said=1; const p=document.getElementById('movie_player'), v=document.getElementById('v'); v.src=\(Self.film);
        Object.assign(p,{seekTo:t=>{v.currentTime=t},getCurrentTime:()=>v.currentTime,getDuration:()=>v.duration,playVideo:()=>v.play(),pauseVideo:()=>v.pause(),
          getPlaybackRate:()=>said,setPlaybackRate:r=>{said=Math.min(2,Math.max(.25,r));v.playbackRate=said}});</script>
        """
        let address = URL(string: "https://www.youtube.com/watch?v=aaaaaaaaaaa")!
        s.webView.loadSimulatedRequest(URLRequest(url: address), responseHTML: html)
        await until(15, "nagemaakte YouTube") { await self.js(s, "Boolean(window.JoeToepControls&&document.getElementById('movie_player')?.seekTo)") as? Bool == true }
        _ = await js(s, "v.play().catch(()=>{});1"); await until(45, "de app ziet hem spelen") { let t = await self.number(s, "v.currentTime"); return s.isPlaying && t > 0 }
        return s
    }
    private func number(_ s: WebSession, _ code: String) async -> Double { await js(s, code) as? Double ?? -1 }
    private func runs(_ s: WebSession, _ id: String = "v") async -> Bool { await js(s, "!\(id).paused") as? Bool == true }

    // MARK: Een gewone site
    func testPlayAndPauseWorkOnEverySite() async throws {
        let s = try await playing()
        s.remoteToggle(); await until(20, "pauze") { await !self.runs(s) }
        s.remoteToggle(); await until(20, "weer spelen") { await self.runs(s) }
        s.remoteToggleIfPaused(); try await Task.sleep(for: .milliseconds(300)); let still = await runs(s); XCTAssertTrue(still, "wat al speelt, blijft spelen")
        s.remoteToggle(); await until(20, "pauze") { await !self.runs(s) }
        s.remoteToggleIfPaused(); await until(20, "alleen starten") { await self.runs(s) }
    }
    func testSkippingStaysInsideTheVideo() async throws {
        let s = try await playing(); s.remoteToggle(); await until(20, "pauze") { await !self.runs(s) }
        s.remoteSeek(by: 10); await until(20, "10 verder") { await self.number(s, "v.currentTime") >= 10 }
        s.remoteSeek(by: -500); await until(20, "begin") { await self.number(s, "v.currentTime") == 0 }
        s.remoteSeek(by: 500); await until(20, "eind") { await self.number(s, "v.currentTime") > 55 }
        let end = await number(s, "v.currentTime"); XCTAssertLessThanOrEqual(end, 60.1)
    }
    func testSpeedWorksOnEverySite() async throws {
        let s = try await playing()
        s.setPlaybackRate(1.5); await until(20, "1,5×") { await self.number(s, "v.playbackRate") == 1.5 }; XCTAssertEqual(s.playbackRate, 1.5)
        s.adjustPlaybackRate(by: 0.05); await until(20, "1,55×") { await self.number(s, "v.playbackRate") == 1.55 }; XCTAssertEqual(s.playbackRate, 1.55, accuracy: 0.001)
        s.setPlaybackRate(0.25); s.adjustPlaybackRate(by: -0.25); await until(20, "laagste stand, niet terug naar 1×") { await self.number(s, "v.playbackRate") == 0.1 && s.playbackRate == 0.1 }
        s.setPlaybackRate(1.55)
        for expected in [1.75, 2, 2.5, 3, 4, 4] { s.stepPlaybackRate(1); await until(20, "Watch: \(expected)×") { await self.number(s, "v.playbackRate") == expected && s.playbackRate == expected } }
        s.stepPlaybackRate(-1); await until(20, "Watch: langzamer") { s.playbackRate == 3 }
        s.stepPlaybackRate(0); await until(20, "Watch: gewoon") { s.playbackRate == 1 }
        _ = await js(s, "v.playbackRate=2;1"); s.adjustPlaybackRate(by: 0.25); await until(20, "verder vanaf wat de site koos") { s.playbackRate == 2.25 }
    }
    func testWithoutAVideoTheSpeedIsNotInvented() async throws {
        let s = try await site("<p>alleen tekst</p>")
        s.setPlaybackRate(2); await until(20, "terug naar 1×") { s.playbackRate == 1 }
        for _ in 0..<5 { s.adjustPlaybackRate(by: 0.25) }; await until(20, "weer terug naar 1×") { s.playbackRate == 1 }
        s.stepPlaybackRate(1); s.remoteToggle(); s.remoteSeek(by: 10); s.remoteToggleIfPaused(); try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(s.playbackRate, 1); XCTAssertFalse(s.isPlaying)
    }
    func testTheVideoWithSoundIsTheOneYouControl() async throws {
        let s = try await playing("<video id=hero muted loop style='width:900px;height:500px'></video><video id=v loop style='width:200px;height:100px'></video>")
        _ = await js(s, "hero.play().catch(()=>{});1"); await until(20, "beide spelen") { let a = await self.runs(s), b = await self.runs(s, "hero"); return a && b }
        s.remoteToggle(); await until(20, "de video met geluid stopt") { await !self.runs(s) }
        let hero = await runs(s, "hero"); XCTAssertTrue(hero, "het stille achtergrondfilmpje blijft lopen")
    }
    func testAnotherTabPausesThisSiteWithoutPictureInPicture() async throws {
        let s = try await playing(); _ = await js(s, "delete window.JoeToepWebPiP;1")
        s.pauseForTabSwitch(); await until(20, "pauze") { await !self.runs(s) }
    }

    /// Opdrachten van de Watch, een widget of een ander apparaat komen bij de tab die je ziet, ook als die geen YouTube is.
    func testWatchAndWidgetCommandsReachEverySite() async throws {
        let s = try await playing(), ws = try XCTUnwrap(desk); BrowserWorkspace.active = ws
        func ask(_ kind: SyncCommand.Kind, _ value: Double? = nil) { ws.perform(SyncCommand(kind: kind, target: "test", url: nil, value: value)) }
        ask(.pause); await until(20, "pauze van een ander apparaat") { await !self.runs(s) }; ask(.pause); try await Task.sleep(for: .milliseconds(200)); let still = await runs(s); XCTAssertFalse(still)
        let at = await number(s, "v.currentTime"); ask(.seek, 20); await until(20, "20 verder") { abs(await self.number(s, "v.currentTime") - at - 20) < 0.3 }
        ask(.rate, 1); await until(20, "sneller") { s.playbackRate == 1.25 }; ask(.rate, 0); await until(20, "gewoon") { s.playbackRate == 1 }
        ask(.toggle); await until(20, "weer spelen") { await self.runs(s) }
        let widget = WidgetBridge.shared
        widget.perform(WidgetCommand(action: .pause)); await until(20, "widget: pauze") { await !self.runs(s) }
        widget.perform(WidgetCommand(action: .play)); await until(20, "widget: spelen") { await self.runs(s) }
        widget.perform(WidgetCommand(action: .playPause)); await until(20, "widget: wisselen") { await !self.runs(s) }
        let from = await number(s, "v.currentTime"); widget.perform(WidgetCommand(action: .skipForward30)); await until(20, "widget: 30 verder") { abs(await self.number(s, "v.currentTime") - from - 30) < 0.3 }
        widget.perform(WidgetCommand(action: .skipBack)); await until(20, "widget: 10 terug") { abs(await self.number(s, "v.currentTime") - from - 20) < 0.3 }
        let tabs = ws.tabs.count; widget.perform(WidgetCommand(action: .open, url: url("/nieuw"))); XCTAssertEqual(ws.tabs.count, tabs + 1); XCTAssertEqual(ws.selected.currentURL, url("/nieuw"))
    }
    func testMusicWithoutPictureStopsToo() async throws {
        let s = try await playing("<audio id=v loop controls></audio>")
        s.pauseForTabSwitch(); try await Task.sleep(for: .milliseconds(300)); let on = await runs(s); XCTAssertTrue(on, "muziek mag doorspelen in een andere tab")
        s.pauseForRemotePlayback(); await until(20, "pauze van een ander apparaat") { await !self.runs(s) }
        s.remoteToggle(); await until(20, "weer spelen") { await self.runs(s) }; s.stepPlaybackRate(1); await until(20, "sneller") { s.playbackRate == 1.25 }
        // Naar een andere pagina: de oude snelheid blijft niet in beeld staan.
        _ = await js(s, "location.href='/volgende';1"); await until(20, "volgende pagina") { s.currentURL?.path == "/volgende" && !s.isLoading }; XCTAssertEqual(s.playbackRate, 1)
    }
    private func press(_ key: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags) throws {
        NSApp.postEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                                                      characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: key)), atStart: false)
    }
    /// ⌥. en ⌥, (klein), met ⇧ (middel), met ⌃ (groot) en ⌥0, in de echte app-lus.
    func testSpeedKeysWorkOnEverySiteAndOnYouTube() async throws {
        setting(["speedStepSmallV191": 0.05, "speedStepMediumV191": 0.25, "speedStepLargeV191": 0.5]); MacNavigationMonitor.shared.install()
        for tube in [false, true] {
            let s = tube ? try await youtube() : try await playing(); BrowserWorkspace.active = desk
            try press(47, ".", .option); await until(20, "⌥.") { await self.number(s, "v.playbackRate") == 1.05 }
            try press(47, ".", [.option, .shift]); await until(20, "⌥⇧.") { await self.number(s, "v.playbackRate") == 1.3 }
            try press(47, ".", [.option, .control]); await until(20, "⌃⌥.") { await self.number(s, "v.playbackRate") == 1.8 }
            try press(43, ",", .option); try press(43, ",", .option); await until(20, "2× ⌥,") { await self.number(s, "v.playbackRate") == 1.7 }
            try press(47, ".", [.option, .command]); try press(29, "0", .option); await until(20, "⌥0") { await self.number(s, "v.playbackRate") == 1 }; XCTAssertEqual(s.playbackRate, 1)
        }
    }

    // MARK: YouTube
    /// Twee vingers opzij over de video = spoelen. Ook nadat je een tab sloot terwijl je nog veegde.
    func testTrackpadScrubbingSurvivesAClosedTab() async throws {
        setting(["nativeGesturesV191": true, "scrubInlineV192": true, "gestureModeV191": "continuous", "seekPerPointTrackpadV191": 0.05, "axisLockPointsV191": 3.0, "invertTrackpadXV191": false, "ignoreMomentumV191": true])
        func swipe(_ dx: Int32, _ dy: Int32 = 0, phase: Int64 = 2, momentum: Int64 = 0) throws -> NSEvent {
            let e = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0))
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1); e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase); e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return try XCTUnwrap(NSEvent(cgEvent: e))
        }
        let scrubber = GestureScrubber.shared
        do {   // vegen en in dezelfde tel de tab weg
            let ws = BrowserWorkspace(store: TabSessionStore(defaults: UserDefaults(suiteName: suite + ".weg")!)); BrowserWorkspace.active = ws; ws.addTab(url: URL(string: "https://www.youtube.com/watch?v=aaaaaaaaaaa")!)
            for _ in 0..<4 { _ = scrubber.handle(try swipe(-20)) }
        }
        let s = try await youtube(); BrowserWorkspace.active = desk; s.remoteToggle(); await until(20, "pauze") { !s.isPlaying }
        s.remoteSeek(by: 30); await until(20, "midden in de video") { await self.number(s, "v.currentTime") >= 30 }
        await until(20, "adres bekend") { NavigationPolicy.isPlaybackPage(s.currentURL) }; try await Task.sleep(for: .milliseconds(500))
        let from = await number(s, "v.currentTime"); XCTAssertFalse(scrubber.handle(try swipe(0, 30, phase: 1)), "omhoog scrolt gewoon de pagina"); try await Task.sleep(for: .milliseconds(300))
        var taken = false; for i in 0..<10 { taken = scrubber.handle(try swipe(20, phase: i == 0 ? 1 : 2)) }
        XCTAssertTrue(taken); XCTAssertEqual(scrubber.lastDevice, .trackpad); XCTAssertTrue(scrubber.handle(try swipe(40, phase: 0, momentum: 2)), "uitloop telt niet mee")
        await until(20, "ongeveer 10 seconden gespoeld") { let moved = abs(await self.number(s, "v.currentTime") - from); return moved > 3 && moved <= 10.5 }
    }
    func testYouTubeSpeedDoesNotGetStuckAboveTwo() async throws {
        let s = try await youtube()
        for expected in [1.25, 1.5, 1.75, 2, 2.5, 3, 4, 4] { s.stepPlaybackRate(1); await until(20, "\(expected)×") { await self.number(s, "v.playbackRate") == expected && s.playbackRate == expected } }
        for expected in [3, 2.5, 2, 1.75] { s.stepPlaybackRate(-1); await until(20, "terug naar \(expected)×") { await self.number(s, "v.playbackRate") == expected && s.playbackRate == expected } }
    }
    func testTheShownSpeedFollowsYouTubesOwnMenu() async throws {
        let s = try await youtube()
        _ = await js(s, "p.setPlaybackRate(1.75);1"); await until(20, "in YouTube's menu 1,75× gekozen") { s.playbackRate == 1.75 }
        s.adjustPlaybackRate(by: 0.05); await until(20, "verder vanaf 1,75×") { await self.number(s, "v.playbackRate") == 1.8 }
        try await Task.sleep(for: .milliseconds(300))
        _ = await js(s, "v.playbackRate=16;1"); try await Task.sleep(for: .milliseconds(400)); XCTAssertEqual(s.playbackRate, 1.8, accuracy: 0.001, "doorgespoelde reclame telt niet")
        _ = await js(s, "p.setPlaybackRate(1);1"); await until(20, "weer gewoon") { s.playbackRate == 1 }
    }
    func testQuickTapsNeverLoseAStep() async throws {
        let s = try await youtube()
        for i in 0..<20 { s.adjustPlaybackRate(by: 0.05); if i % 3 == 0 { try await Task.sleep(for: .milliseconds(8)) } }
        XCTAssertEqual(s.playbackRate, 2, accuracy: 0.001); await until(20, "alle stappen") { await self.number(s, "v.playbackRate") == 2 }
        try await Task.sleep(for: .milliseconds(300)); XCTAssertEqual(s.playbackRate, 2, accuracy: 0.001, "ook na alle meldingen van de pagina")
        for _ in 0..<60 { s.adjustPlaybackRate(by: -0.05) }; await until(20, "niet onder 0,1×") { await self.number(s, "v.playbackRate") == 0.1 && s.playbackRate == 0.1 }
    }
    func testPauseAndSkipGoThroughYouTubesPlayer() async throws {
        let s = try await youtube()
        s.remoteToggle(); await until(20, "pauze") { !s.isPlaying }; s.remoteToggle(); await until(20, "spelen") { s.isPlaying }
        s.remoteToggle(); await until(20, "pauze") { !s.isPlaying }
        let from = await number(s, "v.currentTime")
        s.remoteSeek(by: 20); await until(20, "20 verder") { abs(await self.number(s, "v.currentTime") - from - 20) < 0.3 }
        s.remoteSeek(by: -10); await until(20, "10 terug") { abs(await self.number(s, "v.currentTime") - from - 10) < 0.3 }
    }
}

/// V34.3.1 — het systeem sluit een pagina (te weinig geheugen, of WebKits videoproces dat vastloopt). De tab hoort vanzelf terug te komen,
/// of uit te leggen waarom hij leeg is. Hier stoppen we het echte webproces.
final class V3431RecoveryTests: V342MacCase {
    private var recovers = true
    override func setUp() async throws { try await super.setUp(); continueAfterFailure = false }
    override var snapshot: SettingsSnapshot { var s = super.snapshot; s.recoverWebProcess = recovers; return s }
    private var desk: BrowserWorkspace?
    override func tearDown() async throws { desk = nil; try await super.tearDown() }
    private func page(visible: Bool = true) async throws -> WebSession {
        let server = try MacPages(); addTeardownBlock { server.stop() }
        let ws = workspace(); desk = ws; ws.addTab(url: server.url("/hier")); let tab = ws.selected
        await open(tab, server.url("/hier"))
        let s = tab.session; addTeardownBlock { @MainActor in s.closeTab() }
        s.applicationDidActivate(); s.isVisibleTab = visible
        return s
    }
    /// Stopt het webproces en wacht tot JoeToep dat weet.
    private func stopPage(_ s: WebSession, line: UInt = #line) async {
        _ = await js(s, "window.oud=1"); let pid = JTWebProcessIdentifier(s.webView); guard pid > 1 else { return XCTFail("geen webproces", line: line) }
        XCTAssertTrue(JTRestartWebContent(s.webView), line: line)   // zelfde weg als WebKit neemt wanneer zijn videoproces vastloopt
        await until(20, "het oude proces is weg", line: line) { JTWebProcessIdentifier(s.webView) != pid }
    }
    private func isBack(_ s: WebSession) async -> Bool { await js(s, "window.oud===undefined&&document.title") as? String == "Pagina /hier" }

    func testAVisiblePageComesBackByItselfAndExplainsTheThirdTime() async throws {
        let s = try await page()
        for time in 1...2 { await stopPage(s); await until(20, "keer \(time): vanzelf terug") { await self.isBack(s) }; XCTAssertNil(s.problem) }
        await stopPage(s)
        await until(20, "uitleg in plaats van een leeg vlak") { s.problem?.kind == .stopped }
        XCTAssertEqual(s.problem?.url.path, "/hier"); XCTAssertFalse(s.hasPage); XCTAssertFalse(s.isLoading)
        s.resolveProblem(); await until(20, "terug met de knop") { await self.isBack(s) }; XCTAssertNil(s.problem); XCTAssertTrue(s.hasPage)
        await stopPage(s); await until(20, "na de knop herstelt hij weer vanzelf") { await self.isBack(s) }
    }
    func testAHiddenPageComesBackWhenYouLookAtIt() async throws {
        let s = try await page(visible: false)
        await stopPage(s); await until(20, "wacht op je") { s.needsProcessRecovery }
        try await Task.sleep(for: .milliseconds(500)); let early = await isBack(s); XCTAssertFalse(early, "een verborgen tab laadt niet stiekem"); XCTAssertNil(s.problem)
        s.isVisibleTab = true; s.recoverWebProcessIfNeeded(); await until(20, "terug zodra je kijkt") { await self.isBack(s) }; XCTAssertFalse(s.needsProcessRecovery)
    }
    func testAHiddenPageThatKeepsStoppingExplainsItself() async throws {
        let s = try await page()
        for _ in 1...3 { s.isVisibleTab = true; s.recoverWebProcessIfNeeded(); await until(20, "terug") { await self.isBack(s) }; s.isVisibleTab = false; await stopPage(s); await until(20, "wacht op je") { s.needsProcessRecovery } }
        s.isVisibleTab = true; s.recoverWebProcessIfNeeded(); await until(20, "derde keer") { await self.isBack(s) }
        s.isVisibleTab = false; await stopPage(s); await until(20, "wacht op je") { s.needsProcessRecovery }
        s.isVisibleTab = true; s.recoverWebProcessIfNeeded(); XCTAssertEqual(s.problem?.kind, .stopped, "geen eindeloos herladen"); XCTAssertFalse(s.needsProcessRecovery)
    }
    func testWithRecoveryOffTheTabStillExplainsItself() async throws {
        recovers = false; let s = try await page(visible: false)
        await stopPage(s); await until(20, "uitleg") { s.problem?.kind == .stopped }
        s.isVisibleTab = true; s.recoverWebProcessIfNeeded(); XCTAssertEqual(s.problem?.kind, .stopped)
        s.resolveProblem(); await until(20, "terug met de knop") { await self.isBack(s) }; XCTAssertNil(s.problem)
    }
}
#endif
