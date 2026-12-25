#if os(macOS)
import Network
import WebKit
import XCTest
import MediaPlayer
@testable import JoeToep

/// V34.3 — voor later, ongedaan maken, leesweergave en voorlezen in de echte app-onderdelen (met een stille stem).
@MainActor
final class V343FeatureTests: XCTestCase {
    private final class Mute: SpeechEngine {
        var finished: ((Int) -> Void)?, progressed: ((Int, Int) -> Void)?
        var said: [(text: String, token: Int, rate: Float, language: String?)] = [], pauses = 0, stops = 0, canResume = true
        func speak(_ text: String, token: Int, rate: Float, language: String?) { said.append((text, token, rate, language)) }
        func pause() { pauses += 1 }
        func resume() -> Bool { canResume }
        func stop() { stops += 1 }
        func done() { if let last = said.last { finished?(last.token) } }
    }
    private var suite = "", groupsBefore: [TabGroup] = [], activeBefore: BrowserWorkspace?
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    private let a = URL(string: "https://www.youtube.com/watch?v=aaaaaaaaaaa")!, b = URL(string: "https://www.youtube.com/watch?v=bbbbbbbbbbb")!
    override func setUp() async throws {
        suite = "v343-" + UUID().uuidString; groupsBefore = TabGroupStore.load(); activeBefore = BrowserWorkspace.active; clearLater()
    }
    override func tearDown() async throws {
        clearLater(); UserDefaults.standard.removeObject(forKey: LaterPlayback.key); UserDefaults.standard.removeObject(forKey: ReadAloud.rateKey); UserDefaults.standard.removeObject(forKey: ReaderStyle.key)
        TabGroupStore.save(groupsBefore); BrowserWorkspace.active = activeBefore; defaults.removePersistentDomain(forName: suite)
    }
    private func clearLater() { let l = BrowserLibrary.shared; l.later.items.forEach(l.removeLater) }
    private func workspace(_ paths: String...) -> BrowserWorkspace {
        let ws = BrowserWorkspace(store: TabSessionStore(defaults: defaults))
        for p in paths { ws.addTab(url: page(p)) }
        if !paths.isEmpty, let first = ws.tabs.first, first.currentURL == nil || first.session.showsNewTabPage { ws.close(first, remember: false) }
        return ws
    }
    private func page(_ p: String) -> URL { URL(string: "http://127.0.0.1:9/\(p)")! }
    private func order(_ ws: BrowserWorkspace) -> [String] { ws.tabs.map { $0.currentURL?.lastPathComponent ?? "leeg" } }
    private func tab(_ ws: BrowserWorkspace, _ p: String) -> BrowserTab { ws.tabs.first { $0.currentURL?.lastPathComponent == p }! }
    private func until(_ s: Double, _ what: String, file: StaticString = #filePath, line: UInt = #line, _ ok: () async -> Bool) async {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if await ok() { return }; try? await Task.sleep(for: .milliseconds(30)) }
        XCTFail("duurde te lang: " + what, file: file, line: line)
    }

    // MARK: Voor later
    func testSavedPagesSurviveARestart() {
        let first = BrowserLibrary(defaults: defaults)
        XCTAssertTrue(first.saveForLater(title: "Eerste", url: URL(string: "https://www.youtube.com/watch?v=aaaaaaaaaaa&t=90s")))
        XCTAssertFalse(first.saveForLater(title: "Zelfde video", url: URL(string: "https://youtu.be/aaaaaaaaaaa?si=volgcode")), "dezelfde video met een ander adres")
        let short = BrowserLibrary.fullAddress(URL(string: "https://youtu.be/bbbbbbbbbbb?t=9&list=PL1")!)
        XCTAssertEqual(short.absoluteString, "https://www.youtube.com/watch?v=bbbbbbbbbbb&t=9&list=PL1"); XCTAssertTrue(NavigationPolicy.isPlaybackPage(short))
        XCTAssertEqual(BrowserLibrary.fullAddress(URL(string: "https://youtu.be/")!).absoluteString, "https://youtu.be/")
        XCTAssertTrue(first.saveForLater(title: "", url: page("lezen"))); XCTAssertFalse(first.saveForLater(title: "x", url: nil))
        first.setLater(first.later.items[1], opened: true); first.flush()
        let next = BrowserLibrary(defaults: defaults)
        XCTAssertEqual(next.later.waiting.map(\.title), ["Eerste"]); XCTAssertEqual(next.later.done.count, 1)
        XCTAssertNil(next.later.waiting.first.flatMap { URLComponents(url: $0.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "t" } }, "zonder het tijdstip van toen")
        XCTAssertTrue(next.isSavedForLater(a)); XCTAssertFalse(next.isSavedForLater(page("lezen")), "al geopend"); XCTAssertFalse(next.isSavedForLater(b))
    }
    func testOneBrokenItemKeepsTheOthers() {
        let one = #"{"id":"\#(UUID())","title":"goed","url":"https://x.nl/","added":1}"#
        defaults.set(Data("[\(one),{\"id\":5},{\"title\":\"zonder adres\"}]".utf8), forKey: "laterV343")
        XCTAssertEqual(BrowserLibrary(defaults: defaults).later.items.map(\.title), ["goed"])
    }
    func testSaveAndCloseTidiesUpAndCanBeUndone() {
        let ws = workspace("een", "twee", "drie"); ws.addTab(url: nil)
        let closed = ws.undoable { XCTAssertEqual(ws.saveForLaterAndClose(ws.tabs.filter { $0.currentURL?.lastPathComponent != "twee" }), 2) }
        XCTAssertEqual(order(ws).filter { $0 != "leeg" }, ["twee"]); XCTAssertEqual(BrowserLibrary.shared.later.waiting.map(\.url), [page("een"), page("drie")])
        XCTAssertEqual(closed?.count, 2); ws.restore(closed!); XCTAssertEqual(order(ws).filter { $0 != "leeg" }, ["een", "twee", "drie"])
    }
    func testAFinishedVideoContinuesWithTheNextOne() {
        let library = BrowserLibrary.shared, ws = workspace(); ws.addTab(url: a); let tab = ws.selected
        library.saveForLater(title: "A", url: a); library.saveForLater(title: "Artikel", url: page("lezen")); library.saveForLater(title: "B", url: b)
        ws.videoFinished(in: tab)
        XCTAssertEqual(library.later.waiting.map(\.title), ["Artikel", "B"], "gezien is gezien"); XCTAssertEqual(tab.currentURL, a, "de schakelaar staat uit: niets gaat vanzelf")
        UserDefaults.standard.set(true, forKey: LaterPlayback.key)
        ws.videoFinished(in: tab)
        XCTAssertEqual(tab.session.notice?.title, "Playing next"); XCTAssertEqual(tab.session.notice?.message, "B", "een artikel speelt niet af"); XCTAssertEqual(library.later.waiting.map(\.title), ["Artikel"])
        XCTAssertEqual(ws.tabs.filter { $0.currentURL != nil }.count, 1, "in dezelfde tab")
        tab.session.dismissNotice(); ws.videoFinished(in: tab); XCTAssertNil(tab.session.notice, "de lijst is op")
    }
    func testPlaylistsAndPrivateTabsStayAsTheyAre() {
        let library = BrowserLibrary.shared, ws = workspace(); UserDefaults.standard.set(true, forKey: LaterPlayback.key); library.saveForLater(title: "B", url: b)
        ws.addTab(url: URL(string: a.absoluteString + "&list=PL1")!); ws.videoFinished(in: ws.selected)
        ws.addTab(url: a, privateMode: true); ws.videoFinished(in: ws.selected)
        ws.addTab(url: a); MediaExtras.shared.toggleLoop(on: ws.selected.session); ws.videoFinished(in: ws.selected)
        XCTAssertEqual(library.later.waiting.map(\.title), ["B"])
        ws.addTab(url: b, privateMode: true); ws.videoFinished(in: ws.selected); XCTAssertEqual(library.later.waiting.map(\.title), ["B"], "privé gekeken laat geen spoor na")
    }
    func testTheNewTabPageShowsItNextToContinueWatching() {
        let suite = self.suite + "-layout", store = UserDefaults(suiteName: suite)!; defer { store.removePersistentDomain(forName: suite) }
        var layout = NewTabLayout(); layout.items.removeAll { $0.section == .later }; layout.items.reverse(); layout.normalize()
        let sections = layout.items.map(\.section)
        XCTAssertEqual(sections.filter { $0 == .later }.count, 1)
        XCTAssertEqual(sections.firstIndex(of: .later), sections.firstIndex(of: .continueWatching)! + 1, "ook als je de volgorde zelf veranderde")
        XCTAssertEqual(Set(sections), Set(NewTabSection.allCases))
    }

    // MARK: Ongedaan maken
    func testUndoPutsTheTabBackWhereItWas() {
        let ws = workspace("een", "twee", "drie", "vier"); ws.select(tab(ws, "twee")); let id = ws.selectedID
        let batch = ws.undoable { ws.close(ws.selected) }
        XCTAssertEqual(order(ws), ["een", "drie", "vier"]); XCTAssertEqual(ws.restore(batch!), 1)
        XCTAssertEqual(order(ws), ["een", "twee", "drie", "vier"]); XCTAssertEqual(ws.selectedID, id, "en hij is weer de gekozen tab")
        XCTAssertFalse(ws.closedTabs.contains { $0.id == id }); XCTAssertEqual(ws.restore(batch!), 0, "een tweede keer doet niets")
        XCTAssertNil(ws.undoable {}); ws.addTab(url: page("geheim"), privateMode: true); XCTAssertNil(ws.undoable { ws.close(ws.selected) }, "van een privétab wordt niets bewaard")
    }
    func testAnyMixOfClosingComesBackExactly() {
        var d = V34FuzzTests.Dice(state: 34_3)
        for round in 0..<25 {
            defaults.removePersistentDomain(forName: suite)
            let ws = workspace("a", "b", "c", "d", "e", "f"); var log = ""; for t in ws.tabs where d.chance(30) { ws.togglePin(t) }
            ws.select(ws.tabs[d.below(ws.tabs.count)]); let before = ws.tabs.map(\.id), chosen = ws.selectedID, pinned = ws.tabs.map(\.pinned), names = order(ws)
            var batches: [BrowserWorkspace.ClosedBatch] = []
            for _ in 0..<(1 + d.below(4)) {
                let all = d.chance(20), picks = ws.tabs.filter { _ in all || d.chance(35) }
                if let batch = ws.undoable({ ws.close(picks) }) { batches.append(batch) }
                log += " → \(order(ws))"
            }
            batches.reversed().forEach { ws.restore($0) }
            let how = "ronde \(round): \(names)\(log) → \(order(ws))"
            XCTAssertTrue(ws.tabs.map(\.id) == before && ws.tabs.map(\.pinned) == pinned && ws.selectedID == chosen, how)
        }
    }
    func testAnEmptyTabYouAlreadyHadStays() {
        let ws = workspace("een"); ws.addTab(url: nil); let empty = ws.selectedID; ws.select(ws.tabs[0])
        let batch = ws.undoable { ws.close(ws.selected) }; XCTAssertEqual(ws.selectedID, empty); ws.restore(batch!)
        XCTAssertEqual(order(ws), ["een", "leeg"]); XCTAssertTrue(ws.tabs.contains { $0.id == empty })
    }
    func testClosingEverythingCanBeUndone() {
        let ws = workspace("een", "twee", "drie"), before = ws.tabs.map(\.id)
        let batch = ws.undoable { ws.close(ws.tabs) }
        XCTAssertEqual(order(ws), ["leeg"]); XCTAssertEqual(batch?.count, 3, "ook de laatste"); ws.restore(batch!); XCTAssertEqual(ws.tabs.map(\.id), before)
    }
    func testClosingAWholeSpaceComesBackWithoutAnEmptyTab() throws {
        try XCTSkipUnless(V26Prefs.spacesEnabled())
        let before = SpaceStore.load(), active = SpaceStore.loadActive(); defer { SpaceStore.save(before); if let active { SpaceStore.saveActive(active) } }
        let ws = workspace("thuis"); let home = ws.activeSpaceID; let work = ws.addSpace()!.id; ws.switchSpace(to: work)
        ws.addTab(url: page("werk")); ws.tabs.filter { ws.spaceID(of: $0) == work && $0.currentURL == nil }.forEach { ws.close($0, remember: false) }
        XCTAssertEqual(ws.visibleTabs.map { $0.currentURL?.lastPathComponent }, ["werk"])
        let batch = ws.undoable { ws.close(ws.selected) }
        ws.restore(try XCTUnwrap(batch))
        XCTAssertEqual(ws.visibleTabs.map { $0.currentURL?.lastPathComponent }, ["werk"], "de lege tab die in de plaats kwam is weer weg"); XCTAssertEqual(ws.activeSpaceID, work); XCTAssertNotEqual(home, work)
    }
    func testMovingSeveralTabsKeepsYouHere() throws {
        try XCTSkipUnless(V26Prefs.spacesEnabled())
        let before = SpaceStore.load(), active = SpaceStore.loadActive(); defer { SpaceStore.save(before); if let active { SpaceStore.saveActive(active) } }
        let ws = workspace("een", "twee", "drie"), home = ws.activeSpaceID, other = ws.addSpace()!.id; ws.switchSpace(to: home)
        ws.select(tab(ws, "twee")); ws.moveTabs([tab(ws, "een"), tab(ws, "twee")], toSpace: other)
        XCTAssertEqual(ws.activeSpaceID, home); XCTAssertEqual(ws.selected.currentURL?.lastPathComponent, "drie")
        XCTAssertEqual(ws.tabs(space: other).compactMap { $0.currentURL?.lastPathComponent }, ["een", "twee"])
    }

    // MARK: Voorlezen
    private func reading(_ parts: [String] = ["Dit is de eerste alinea van het verhaal.", "Dit is de tweede alinea.", "En dit is de laatste."], from: Int = 0) -> (ReaderVoice, Mute, WebSession, () -> [Int]) {
        let engine = Mute(), voice = ReaderVoice(engine: engine), session = WebSession(privateMode: true); var marks: [Int] = []
        voice.mark = { marks.append($1) }; voice.start(parts, from: from, title: "Verhaal", in: session)
        return (voice, engine, session, { marks })
    }
    func testReadsParagraphByParagraphAndStopsAtTheEnd() {
        let (voice, engine, session, marks) = reading()
        XCTAssertEqual(voice.state, .speaking); XCTAssertTrue(voice.reads(session)); XCTAssertEqual(engine.said.last?.language, "nl", "de taal van de tekst")
        engine.done(); engine.done(); XCTAssertEqual(voice.index, 2); engine.done()
        XCTAssertEqual(voice.state, .idle); XCTAssertEqual(engine.said.count, 3); XCTAssertEqual(marks(), [0, 1, 2, -1]); session.closeTab()
    }
    func testOldAnswersFromTheVoiceChangeNothing() {
        let (voice, engine, session, _) = reading(); let old = engine.said[0].token
        voice.jump(to: 2); engine.finished?(old); engine.progressed?(old, 900); XCTAssertEqual(voice.index, 2, "die alinea was al afgebroken")
        voice.jump(to: 99); voice.jump(to: -1); XCTAssertEqual(voice.index, 2)
        voice.pause(); engine.done(); XCTAssertEqual(voice.state, .paused, "op pauze gaat hij niet vanzelf verder")
        voice.stop(); engine.done(); XCTAssertEqual(voice.state, .idle); XCTAssertFalse(voice.reads(session)); session.closeTab()
    }
    func testANewSpeedContinuesAtTheSameWord() {
        let (voice, engine, session, _) = reading(); engine.progressed?(engine.said.last!.token, 14)
        voice.setRate(1.5); XCTAssertEqual(engine.said.last?.text, "eerste alinea van het verhaal."); XCTAssertEqual(engine.said.last?.rate, ReadAloud.engineRate(1.5))
        engine.progressed?(engine.said.last!.token, 7); voice.setRate(2); XCTAssertEqual(engine.said.last?.text, "alinea van het verhaal.", "ook na een tweede keer")
        voice.pause(); let count = engine.said.count; engine.canResume = false; voice.setRate(1); XCTAssertEqual(engine.said.count, count, "op pauze blijft het stil")
        voice.resume(); XCTAssertEqual(engine.said.last?.text, "alinea van het verhaal."); XCTAssertEqual(engine.said.last?.rate, 0.5); voice.stop(); session.closeTab()
    }
    func testNextAndPreviousWorkLikeMusic() {
        let (voice, engine, session, _) = reading(from: 1); engine.progressed?(engine.said.last!.token, 60)
        voice.skip(-1); XCTAssertEqual(voice.index, 1, "eerst terug naar het begin van deze alinea"); voice.skip(-1); XCTAssertEqual(voice.index, 0); voice.skip(-1); XCTAssertEqual(voice.index, 0)
        voice.skip(1); voice.skip(1); XCTAssertEqual(voice.index, 2); voice.skip(1); XCTAssertEqual(voice.state, .idle, "na de laatste is het klaar"); session.closeTab()
    }
    /// Met de echte stem van Apple, op volume nul.
    func testTheRealVoiceReadsOnByItself() async throws {
        UserDefaults.standard.set(true, forKey: "testQuietVoiceV343"); defer { UserDefaults.standard.removeObject(forKey: "testQuietVoiceV343") }
        let voice = ReaderVoice(engine: AppleSpeech()), session = WebSession(privateMode: true); defer { voice.stop(); session.closeTab() }
        voice.start(["Dit is een.", "Dit is twee.", "Dit is drie, en dat is een iets langere zin om te pauzeren.", "Klaar."], title: "", in: session)
        let end = Date().addingTimeInterval(20)
        while voice.index == 0, voice.isActive, Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        try XCTSkipIf(voice.index == 0, "Deze Mac heeft geen stem of geluid")
        await until(20, "derde zin") { voice.index == 2 }
        voice.pause(); try await Task.sleep(for: .seconds(2)); XCTAssertEqual(voice.index, 2); XCTAssertEqual(voice.state, .paused)
        voice.resume(); voice.setRate(2); await until(30, "tot het eind") { voice.state == .idle }
    }
    /// Snel achter elkaar op knoppen drukken: de echte stem blijft nooit hangen, en op pauze is het echt stil.
    func testTheRealVoiceNeverGetsStuck() async throws {
        UserDefaults.standard.set(true, forKey: "testQuietVoiceV343"); defer { UserDefaults.standard.removeObject(forKey: "testQuietVoiceV343") }
        let session = WebSession(privateMode: true); defer { session.closeTab() }
        func rest(_ ms: Int) async throws { if ms > 0 { try await Task.sleep(for: .milliseconds(ms)) } }
        let taps: [(String, (ReaderVoice, Int) async throws -> Void)] = [
            ("pauze, tempo, verder", { v, g in v.pause(); try await rest(g); v.setRate(2); try await rest(g); v.resume() }),
            ("pauze, verder, tempo", { v, g in v.pause(); try await rest(g); v.resume(); v.setRate(2) }),
            ("pauze, volgende", { v, g in v.pause(); try await rest(g); v.jump(to: 1) }),
            ("pauze, verder, pauze, verder", { v, g in v.pause(); try await rest(g); v.resume(); try await rest(g); v.pause(); try await rest(g); v.resume() })]
        for (name, tap) in taps { for gap in [0, 40] {
            let voice = ReaderVoice(engine: AppleSpeech()); defer { voice.stop() }; voice.setRate(2)
            voice.start(["Dit is de eerste zin.", "Twee.", "Drie."], title: "", in: session); try await rest(500)
            try await tap(voice, gap); let end = Date().addingTimeInterval(15)
            while voice.isActive, Date() < end { try await rest(20) }
            XCTAssertEqual(voice.state, .idle, "\(name) met \(gap) ms ertussen: bleef hangen op alinea \(voice.index)")
        } }
    }
    func testPauseIsReallyQuietAndNextSkipsTheOldLine() async throws {
        UserDefaults.standard.set(true, forKey: "testQuietVoiceV343"); defer { UserDefaults.standard.removeObject(forKey: "testQuietVoiceV343") }
        func rest(_ ms: Int) async throws { if ms > 0 { try await Task.sleep(for: .milliseconds(ms)) } }
        let long = "Dit is een zin die best een poosje doorgaat, zodat je hem kunt horen."
        for (gap, twice) in [(0, false), (40, false), (300, false), (600, true), (900, true)] {
            let engine = AppleSpeech(); var heard = 0; engine.progressed = { _, _ in heard += 1 }
            engine.speak(long, token: 1, rate: 0.5, language: "nl"); try await rest(gap); engine.pause()
            if twice { _ = engine.resume(); engine.pause() }
            try await rest(400); let before = heard; try await rest(1200)
            XCTAssertEqual(heard, before, "pauze \(gap) ms na het begin: hij praat door"); engine.stop()
        }
        for gap in [0, 40, 600] {
            let engine = AppleSpeech(); var heard: [Int] = []; engine.progressed = { token, _ in heard.append(token) }
            engine.speak(long, token: 1, rate: 0.5, language: "nl"); try await rest(gap); engine.stop(); engine.speak(long, token: 2, rate: 0.5, language: "nl")
            let start = heard.count; let end = Date().addingTimeInterval(8)
            while !heard.contains(2), Date() < end { try await rest(20) }
            XCTAssertTrue(heard.contains(2), "\(gap) ms: de nieuwe alinea hoort te komen"); XCTAssertFalse(heard.dropFirst(start + 1).contains(1), "\(gap) ms: de oude alinea hoort weg te zijn"); engine.stop()
        }
    }
    /// Wat het vergrendelscherm laat zien: meteen de titel, bij pauze stil, bij een privétab geen titel, na afloop niets.
    func testTheLockScreenFollowsTheVoice() {
        UserDefaults.standard.set(true, forKey: "testQuietVoiceV343"); defer { UserDefaults.standard.removeObject(forKey: "testQuietVoiceV343") }
        func shown(_ key: String) -> Any? { MPNowPlayingInfoCenter.default().nowPlayingInfo?[key] }
        let voice = ReaderVoice(), open = WebSession(), hidden = WebSession(privateMode: true); defer { voice.stop(); open.closeTab(); hidden.closeTab() }
        voice.start(["Een lange eerste alinea die nog wel even duurt.", "Twee."], title: "Mijn artikel", in: open)
        XCTAssertEqual(shown(MPMediaItemPropertyTitle) as? String, "Mijn artikel"); XCTAssertEqual(shown(MPNowPlayingInfoPropertyPlaybackRate) as? Double, 1)
        voice.pause(); XCTAssertEqual(shown(MPNowPlayingInfoPropertyPlaybackRate) as? Double, 0)
        voice.start(["Een lange eerste alinea die nog wel even duurt.", "Twee."], title: "Geheim", in: hidden)
        XCTAssertEqual(shown(MPMediaItemPropertyTitle) as? String, "JoeToep")
        voice.stop(); XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
    }
    /// Voorproefjes op YouTube's startpagina: stil in een verborgen tab en onder de nieuwe-tab-pagina; Peek heeft geen tabweergave en doet niet mee.
    func testPreviewsOnlyPlayInATabYouSee() {
        let s = WebSession(privateMode: true); defer { s.closeTab() }
        XCTAssertFalse(s.holdsPreviews, "Peek"); s.isVisibleTab = true; XCTAssertFalse(s.holdsPreviews)
        s.isVisibleTab = false; XCTAssertTrue(s.holdsPreviews); s.isVisibleTab = true; XCTAssertFalse(s.holdsPreviews)
        s.showsNewTabPage = true; XCTAssertTrue(s.holdsPreviews); s.isVisibleTab = false; s.showsNewTabPage = false; XCTAssertTrue(s.holdsPreviews)
        s.isVisibleTab = true; XCTAssertFalse(s.holdsPreviews)
    }
    func testStrangeInputIsHarmless() {
        let (voice, engine, session, _) = reading(["", "", "tekst", ""], from: 99); XCTAssertEqual(voice.state, .idle); XCTAssertTrue(engine.said.isEmpty)
        voice.start([], title: "", in: session); XCTAssertEqual(voice.state, .idle)
        voice.start(["", "tekst"], title: "", in: session); XCTAssertEqual(engine.said.map(\.text), ["tekst"], "lege alinea's overgeslagen")
        voice.pause(); voice.pause(); voice.resume(); voice.resume(); voice.toggle(); XCTAssertEqual(voice.state, .paused); voice.stop(); voice.stop(); voice.resume(); XCTAssertEqual(voice.state, .idle); session.closeTab()
    }
    func testAnyOrderOfButtonsKeepsItConsistent() {
        var d = V34FuzzTests.Dice(state: 99); let parts = (0..<9).map { "Alinea nummer \($0) met wat woorden erin." }
        for _ in 0..<60 {
            let (voice, engine, session, _) = reading(parts, from: d.below(9))
            for _ in 0..<40 {
                switch d.below(9) {
                case 0: voice.pause(); case 1: voice.resume(); case 2: voice.toggle(); case 3: voice.skip(1); case 4: voice.skip(-1)
                case 5: voice.setRate(ReadAloud.rates[d.below(6)]); case 6: engine.done(); case 7: engine.progressed?(engine.said.last?.token ?? 0, d.below(50)); default: voice.jump(to: d.below(12))
                }
                XCTAssertTrue(voice.isActive ? voice.parts.indices.contains(voice.index) && voice.reads(session) : voice.parts.isEmpty)
                if voice.state == .speaking { XCTAssertTrue(parts[voice.index].hasSuffix(engine.said.last!.text), "hij zegt wat er oplicht") }
            }
            voice.stop(); session.closeTab()
        }
    }

    // MARK: Leesweergave in een echte webpagina
    private let story = "<title>Titel</title><h1>De titel</h1><nav>" + String(repeating: "menu ", count: 60) + "</nav><article>" +
        (1...6).map { "<p id=p\($0) class=x style='color:red'>Alinea \($0). " + String(repeating: "Een zin met genoeg woorden erin. ", count: 8) + "</p>" }.joined() + "<video autoplay src=x></video></article>"
    /// Elke verbinding krijgt deze pagina; `/kort` is er een zonder artikel.
    private func serve(_ html: String) throws -> NWListener {
        let listener = try NWListener(using: .tcp, on: .any), ready = DispatchSemaphore(value: 0), queue = DispatchQueue(label: "V343.server")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { c in
            c.start(queue: queue)
            c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                let short = String(decoding: data ?? Data(), as: UTF8.self).hasPrefix("GET /kort"), body = "<!doctype html><meta charset=utf-8>" + (short ? "<p>kort" : html)
                c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
        listener.start(queue: queue); guard ready.wait(timeout: .now() + 5) == .success else { throw URLError(.cannotConnectToHost) }
        addTeardownBlock { listener.cancel() }
        return listener
    }
    private func open(_ html: String) async throws -> WebSession {
        let port = try serve(html).port!.rawValue, s = WebSession(privateMode: true)
        s.restoredURL = URL(string: "http://127.0.0.1:\(port)/artikel"); s.start(with: .standard)
        await until(20, "laden") { s.hasPage && !s.isLoading && s.currentURL?.path == "/artikel" }
        return s
    }
    private func ask(_ s: WebSession, _ code: String) async -> Any? {
        await withCheckedContinuation { done in s.webView.evaluateJavaScript(code, in: nil, in: WebSession.bridgeWorld) { done.resume(returning: try? $0.get()) } }
    }
    func testReaderOpensOnAStrictSiteWithItsOwnLook() async throws {
        let s = try await open("<meta http-equiv=Content-Security-Policy content=\"default-src 'none'; style-src 'none'; script-src 'none'\">" + story); defer { s.closeTab() }
        ReaderStyle(size: 27, theme: .sepia, font: .sans).save(); s.toggleReader(); await until(5, "open") { s.isReaderActive }
        let look = await ask(s, "(() => { const r = document.getElementById('joetoep-reader'), c = getComputedStyle(r); return [c.position, c.fontSize, c.backgroundColor, r.querySelectorAll('p').length, r.querySelectorAll('video,nav,[id],[class]:not(.jt-about),[style]').length].join('|') })()") as? String
        XCTAssertEqual(look, "fixed|27px|rgb(246, 236, 217)|6|0", "de opmaak geldt ook als de site eigen stijlen verbiedt")
        s.applyReaderStyle(ReaderStyle(size: 15, theme: .dark)); await until(3, "nieuwe opmaak") { await self.ask(s, "getComputedStyle(document.getElementById('joetoep-reader')).fontSize") as? String == "15px" }
        s.closeReader(); await until(3, "dicht") { !s.isReaderActive }
        let left = await ask(s, "document.getElementById('joetoep-reader') === null && document.documentElement.style.overflow === ''") as? Bool; XCTAssertEqual(left, true)
    }
    func testEscapeAndANewPageCloseItForTheButtonsToo() async throws {
        let s = try await open(story); defer { s.closeTab() }
        s.toggleReader(); await until(5, "open") { s.isReaderActive }
        _ = await ask(s, "window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true })); 1")
        await until(3, "Esc") { !s.isReaderActive }
        s.toggleReader(); await until(5, "weer open") { s.isReaderActive }
        s.load(URL(string: "/kort", relativeTo: s.currentURL)!.absoluteURL); await until(10, "nieuwe pagina") { !s.isReaderActive }
        await until(10, "klaar met laden") { !s.isLoading }
        var told: Bool?; s.toggleReader { told = $0 }; await until(5, "geen artikel") { told != nil }
        XCTAssertEqual(told, false); XCTAssertEqual(s.notice?.title, "No article found")
    }
    func testParagraphsLightUpWhileListening() async throws {
        let s = try await open(story); defer { s.closeTab() }
        s.toggleReader(); await until(5, "open") { s.isReaderActive }
        let texts = await ask(s, "JoeToepReader.texts()") as? [String]
        XCTAssertEqual(texts?.count, 7); XCTAssertEqual(texts?.first, "De titel"); XCTAssertTrue(texts?.dropFirst().first?.hasPrefix("Alinea 1.") == true)
        let engine = Mute(), voice = ReaderVoice(engine: engine); voice.start(texts ?? [], from: 2, title: "t", in: s)
        await until(3, "oplichten") { (await self.ask(s, "document.querySelector('#joetoep-reader [data-jt-now]')?.textContent.slice(0, 9)") as? String) == "Alinea 2." }
        voice.stop(); await until(3, "weer weg") { (await self.ask(s, "document.querySelectorAll('[data-jt-now]').length") as? Int) == 0 }
    }
}
#endif
