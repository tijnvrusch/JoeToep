import XCTest
@testable import JoeToep

/// V34.2 — bewaarde gegevens en rekenlogica: niets kwijtraken, ook niet als er één onderdeel kapot is.
final class V342LogicTests: XCTestCase {
    typealias Dice = V34FuzzTests.Dice
    private var suite = "", store: UserDefaults!
    override func setUp() { suite = "v342l-" + UUID().uuidString; store = UserDefaults(suiteName: suite)! }
    override func tearDown() { store.removePersistentDomain(forName: suite) }
    private func put(_ json: String, _ key: String) { store.set(Data(json.utf8), forKey: key) }
    private let a = "11111111-1111-4111-8111-111111111111", b = "22222222-2222-4222-8222-222222222222", c = "33333333-3333-4333-8333-333333333333"

    // MARK: 1 — één kapot onderdeel sleept de rest niet mee
    @MainActor func testOneBrokenTabKeepsTheOthers() {
        put(#"{"selectedID":"\#(c)","tabs":[{"id":"\#(a)","url":"https://nos.nl/"},{"id":"\#(b)","url":"","pinned":true},{"id":"\#(c)","url":"https://tweakers.net/","time":12}]}"#, "browserTabsV10")
        let back = TabSessionStore(defaults: store).restore()
        XCTAssertEqual(back?.tabs.compactMap { $0.url?.host }, ["nos.nl", "tweakers.net"])
        XCTAssertEqual(back?.selectedID.uuidString, c)
        put(#"[{"id":"\#(a)","url":"https://nos.nl/"},{"id":"kapot","url":"https://x.nl"},{"id":"\#(c)","url":"https://tweakers.net/"}]"#, "closedTabsV29")
        XCTAssertEqual(TabSessionStore(defaults: store).loadClosed().count, 2)
    }
    @MainActor func testMissingSelectionKeepsTheTabs() {
        put(#"{"tabs":[{"id":"\#(a)","url":"https://nos.nl/"},{"id":"\#(b)","url":"https://tweakers.net/"}]}"#, "browserTabsV10")
        let back = TabSessionStore(defaults: store).restore()
        XCTAssertEqual(back?.tabs.count, 2); XCTAssertEqual(back?.selectedID.uuidString, a)
    }
    func testOneBrokenItemKeepsTheOtherSpacesBoostsNotesAndRules() {
        put(#"[{"id":"\#(a)","name":"Thuis","symbol":"house.fill","color":"blue"},{"id":"\#(b)","name":5},{"id":"\#(c)","name":"Werk","symbol":"star.fill","color":"red"}]"#, SpaceStore.key)
        XCTAssertEqual(SpaceStore.load(store).map(\.name), ["Thuis", "Werk"])

        var good = SiteBoost(site: "nos.nl"); good.customCSS = "body{color:red}"
        BoostStore.saveAll(["nos.nl": good], store)
        var all = try! JSONSerialization.jsonObject(with: store.data(forKey: BoostStore.key)!) as! [String: Any]
        var newer = all["nos.nl"] as! [String: Any]; newer["site"] = "x.nl"; newer["font"] = "uit een nieuwere versie"; all["x.nl"] = newer
        store.set(try! JSONSerialization.data(withJSONObject: all), forKey: BoostStore.key)
        XCTAssertEqual(BoostStore.loadAll(store)["nos.nl"]?.customCSS, "body{color:red}")

        put(#"[{"id":"https://nos.nl","title":"NOS","url":"https://nos.nl/","text":"bewaar mij","changed":1},{"id":"x","title":"","url":"","text":"kapot","changed":2}]"#, PageNotes.key)
        XCTAssertEqual(PageNotes.load(store).map(\.text), ["bewaar mij"])
        put(#"[{"id":"\#(a)","site":"nos.nl","spaceID":"\#(b)"},{"id":"\#(b)","site":"x.nl"}]"#, SiteRules.key)
        XCTAssertEqual(SiteRules.load(store).map(\.site), ["nos.nl"])
        put(#"[{"id":"\#(a)","keyword":"q","name":"Mijn","template":"https://x.nl/%s"},{"keyword":"z"}]"#, SearchShortcuts.key)
        XCTAssertEqual(SearchShortcuts.load(store).map(\.keyword), ["q"])
    }

    // MARK: 2 — verlopen tabs zijn terug te halen
    @MainActor func testExpiredTabsGoToRecentlyClosed() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), old = now.addingTimeInterval(-3 * 86_400)
        func tab(_ id: String, _ host: String, _ last: Date) -> SavedBrowserTab { SavedBrowserTab(id: UUID(uuidString: id)!, url: URL(string: "https://\(host)/")!, lastActive: last) }
        let first = TabSessionStore(defaults: store)
        first.saveClosed([SavedBrowserTab(url: URL(string: "https://eerder.nl/")!)])
        first.save(SavedTabSession(tabs: [tab(a, "nu.nl", now), tab(b, "oud.nl", old), tab(c, "ouder.nl", old.addingTimeInterval(-60))], selectedID: UUID(uuidString: a)!), window: UUID())
        let next = TabSessionStore(defaults: store)
        XCTAssertEqual(next.restore(lifetime: 2 * 86_400, now: now)?.tabs.compactMap { $0.url?.host }, ["nu.nl"])
        XCTAssertEqual(next.loadClosed().compactMap { $0.url?.host }, ["oud.nl", "ouder.nl", "eerder.nl"], "net als tabs die tijdens het gebruik verlopen")
    }

    // MARK: 3 — volgcodes weghalen laat de rest van het adres heel
    func testCleaningAnAddressKeepsTheRestAsItWas() {
        for (raw, clean) in [("https://x.nl/?sig=a%2Bb%2Fc%3D%3D&utm_source=mail", "https://x.nl/?sig=a%2Bb%2Fc%3D%3D"),
                             ("https://www.google.com/search?q=C%2B%2B&gclid=1", "https://www.google.com/search?q=C%2B%2B"),
                             ("https://x.nl/?u=https%3A%2F%2Fy.nl%2F%3Fa%3D1%26b%3D2&fbclid=9#kop", "https://x.nl/?u=https%3A%2F%2Fy.nl%2F%3Fa%3D1%26b%3D2#kop"),
                             ("https://x.nl/?utm_medium=a", "https://x.nl/"), ("https://x.nl/?a+b=1", "https://x.nl/?a+b=1")] {
            XCTAssertEqual(TrackingParameters.clean(URL(string: raw)!).absoluteString, clean)
        }
    }

    // MARK: 4 — meest bezocht: het adres klopt ook zonder https en met een poort
    func testMostVisitedKeepsPortAndPlainHTTP() {
        let urls = ["http://192.168.1.1/start", "http://192.168.1.1/wifi", "http://localhost:3000/a", "https://www.nos.nl/x", "http://nos.nl/oud", "https://nas.local:5001/"].map { URL(string: $0)! }
        XCTAssertEqual(NewTabLogic.topSites(urls, limit: 9).map(\.absoluteString), ["http://192.168.1.1", "https://nos.nl", "http://localhost:3000", "https://nas.local:5001"])
    }

    // MARK: 5 — een bestandsnaam past altijd op de schijf
    func testLongFileNamesFitOnDisk() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite); defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for text in ["é", "e\u{301}", "日本語", "👩‍👩‍👧", "ab "] {
            let raw = String(repeating: text, count: 149 / text.count) + ".pdf"
            var taken = Set<String>()
            for _ in 0..<12 {
                let name = FileNames.unique(raw) { taken.contains($0) }
                XCTAssertLessThanOrEqual(name.decomposedStringWithCanonicalMapping.utf16.count, 255, text); XCTAssertTrue(name.hasSuffix(".pdf"), name)
                XCTAssertTrue(taken.insert(name).inserted)
                #if canImport(Darwin)   // Linux telt bytes
                XCTAssertNoThrow(try Data([1]).write(to: dir.appendingPathComponent(name)), text)
                #endif
            }
        }
    }

    // MARK: 6 — beschadigde, halve en heel grote gegevens: altijd starten, nooit crashen
    @MainActor func testDamagedDataNeverStopsTheApp() throws {
        var d = Dice(state: 3420)
        let id = UUID(), space = BrowserSpace(name: "Werk ünï 👩‍👩‍👧", symbol: "star.fill", color: "red")
        let session = SavedTabSession(tabs: (0..<4).map { SavedBrowserTab(id: $0 == 0 ? id : UUID(), url: URL(string: "https://nos.nl/\($0)?q=%22")!, time: 12.5, lastActive: Date(timeIntervalSince1970: 9), pinned: true, title: "\"\\ עברית \u{202E}") }, selectedID: id)
        var boost = SiteBoost(site: "nos.nl"); boost.customCSS = "a{}"
        let good: [(String, Data)] = try [("browserTabsV10", JSONEncoder().encode(session)), ("closedTabsV29", JSONEncoder().encode(session.tabs)), (SpaceStore.key, JSONEncoder().encode([space, space])),
            (BoostStore.key, JSONEncoder().encode(["nos.nl": boost])), (PageNotes.key, JSONEncoder().encode([PageNote(id: "x", title: "t", url: URL(string: "https://nos.nl")!, text: "x", changed: Date())])),
            (SiteRules.key, JSONEncoder().encode([SiteRule(site: "nos.nl", spaceID: id)])), (SearchShortcuts.key, JSONEncoder().encode(SearchShortcuts.defaults)), (SponsorBlockSettings.storageKey, JSONEncoder().encode(SponsorBlockSettings()))]
        for round in 0..<400 {
            for (key, data) in good {
                var bytes = [UInt8](data)
                for _ in 0..<(1 + d.below(4)) where !bytes.isEmpty {
                    let at = d.below(bytes.count)
                    switch d.below(4) {
                    case 0: bytes[at] = UInt8(d.below(256))
                    case 1: bytes.removeSubrange(at..<min(bytes.count, at + 1 + d.below(30)))
                    case 2: bytes = Array(bytes.prefix(at))
                    default: bytes.insert(contentsOf: Array(["null", "1e999", "-1", "\"\"", "[]", "{}", "\u{0}", "99999999999999999999"][d.below(8)].utf8), at: at)
                    }
                }
                store.set(Data(bytes), forKey: key)
            }
            let tabs = TabSessionStore(defaults: store), why = "begingetal 3420, ronde \(round)"
            if let back = tabs.restore(lifetime: 3600, now: Date(timeIntervalSince1970: 1e9)) {
                XCTAssertTrue(back.tabs.contains { $0.id == back.selectedID }, why); XCTAssertEqual(Set(back.tabs.map(\.id)).count, back.tabs.count, why)
                tabs.save(back, window: UUID()); XCTAssertNotNil(TabSessionStore(defaults: store).restore(), why)
            }
            _ = tabs.loadClosed(); _ = PageNotes.load(store); _ = SiteRules.load(store); _ = SearchShortcuts.load(store); _ = SponsorBlockSettings.stored(store).activeCategories
            let spaces = SpaceStore.load(store); XCTAssertFalse(spaces.isEmpty, why); XCTAssertEqual(Set(spaces.map(\.id)).count, spaces.count, why)
            for (_, b) in BoostStore.loadAll(store) { _ = b.stylesheet }
        }
    }
    @MainActor func testThousandsOfTabsSurviveARestart() {
        let tabs = (0..<5000).map { SavedBrowserTab(url: URL(string: "https://nos.nl/\($0)")!, title: String(repeating: "日本 👩‍👩‍👧 ", count: 20)) }
        let begin = Date()
        TabSessionStore(defaults: store).save(SavedTabSession(tabs: tabs, selectedID: tabs[4999].id), window: UUID())
        let back = TabSessionStore(defaults: store).restore()
        XCTAssertEqual(back?.tabs, tabs); XCTAssertEqual(back?.selectedID, tabs[4999].id); XCTAssertLessThan(Date().timeIntervalSince(begin), 5)
    }

    // MARK: 7 — rekenwerk met onmogelijke getallen
    private let odd: [Double] = [0, -0.0, -1, 1, 0.5, .nan, .infinity, -.infinity, 1e300, -1e300, .leastNonzeroMagnitude, 402, 874]
    func testOverviewAndSplitStayInRange() {
        var d = Dice(state: 3421)
        let page = OverviewPose(x: 201, y: 437, width: 402, height: 874, radius: 55)
        for i in 0..<6000 {
            func n() -> Double { d.chance(20) ? odd[d.below(odd.count)] : Double(d.below(400_000)) / 100 - 2000 }
            let a = n(), b = n(), c = n(), why = "begingetal 3421, nr. \(i): \(a) \(b) \(c)"
            let s = OverviewMath.scale(up: a); XCTAssertTrue(s > 0.4 && s <= 1, why); XCTAssertGreaterThanOrEqual(OverviewMath.rise(up: a), 0, why)
            XCTAssertLessThanOrEqual(OverviewMath.slope(up: a), 0, why)
            _ = OverviewMath.axis(dx: a, dy: b); _ = OverviewMath.opens(up: a, speed: b); _ = OverviewMath.fill(page, page: OverviewPose(width: a, height: b))
            if a.isFinite, abs(a) < 1e6, b.isFinite, abs(b) < 1e6, c.isFinite {
                for spring in [OverviewSpring.open, .release, .close, .back] {
                    let flight = OverviewFlight(from: OverviewMath.dragged(page, up: a, dx: b), to: page, velocity: OverviewMath.velocity(page, up: a, speed: c, side: b), spring: spring.paced(c))
                    XCTAssertTrue(flight.duration > 0 && flight.duration <= 5, why); XCTAssertLessThan(flight.pose(at: 20).distance(to: page), 1, why)
                }
            }
            let f = SplitLayout.fraction(start: a, translation: b, total: c); XCTAssertTrue(f >= 0.2 && f <= 0.8, why)
            for way in [SplitLayout.Arrangement.sideBySide, .stacked, .single] where b.isFinite && c.isFinite && b >= 0 && c >= 0 {
                let r = SplitLayout.frames(width: b, height: c, fraction: a, arrangement: way, gap: 8)
                XCTAssertTrue([r.first, r.second].allSatisfy { $0.width >= 0 && $0.height >= 0 }, why)
            }
        }
    }
    func testLoadingBarStaysOnItsTrack() {
        for seed in 0..<400 {
            var d = Dice(state: UInt64(seed) &+ 3422), t = Double(d.below(1000)), bar = d.chance(30) ? LoadProgress(joining: Double(d.below(100)) / 100, at: t) : LoadProgress(at: t), last = 0.0
            for _ in 0..<40 {
                t += d.chance(20) ? 0 : Double(d.below(900)) / 1000
                switch d.below(12) {
                case 0..<7: bar.report(d.chance(25) ? odd[d.below(odd.count)] : Double(d.below(101)) / 100, at: d.chance(15) ? t - 1 : t)
                case 7: bar.end(at: t, rocket: d.chance(50))
                case 8: if bar.goOn(at: t) { last = min(last, bar.value(at: t)) }
                default: break
                }
                let v = bar.value(at: t), o = bar.opacity(at: t)
                XCTAssertTrue(v >= last - 1e-6 && v <= 1 + 1e-9, "begingetal \(seed): \(last) → \(v)"); XCTAssertTrue(o >= 0 && o <= 1, "begingetal \(seed)"); last = v
            }
            let ticks = LoadProgress.ticks(from: t, to: bar.over ?? t); XCTAssertEqual(ticks.first, t); XCTAssertFalse(ticks.contains { !$0.isFinite })
        }
    }

    // MARK: 8 — slapen, overnemen en meten als de klok verspringt
    func testOnlyAllowedTabsSleepWhateverTheClockDoes() {
        for seed in 0..<2000 {
            var d = Dice(state: UInt64(seed) &+ 3423)
            let now = Date(timeIntervalSince1970: 1_798_761_600 + Double(d.below(7200) - 3600))   // rond de jaarwisseling
            let all = (0..<8).map { _ in SleepCandidate(id: UUID(), lastActive: now.addingTimeInterval(Double(d.below(40_000)) - 30_000), site: ["nos.nl", "x.nl", nil][d.below(3)], loaded: d.chance(80), asleep: d.chance(15),
                                                       visible: d.chance(15), busy: d.chance(15), pinned: d.chance(20), isPrivate: d.chance(15)) }
            let delay = SleepDelay.allCases[d.below(6)], pressure = [MemoryPressure.normal, .warning, .critical][d.below(3)]
            let picked = SleepRules.due(all, delay: delay, pressure: pressure, exceptions: ["x.nl"], now: now)
            let tabs = picked.map { id in all.first { $0.id == id }! }
            for t in tabs {
                XCTAssertTrue(t.loaded && !t.asleep && !t.visible && !t.busy && !t.isPrivate && t.site != "x.nl", "begingetal \(seed)")
                XCTAssertLessThanOrEqual(t.lastActive, now, "begingetal \(seed): klok teruggezet, dan nog niet slapen")
                if t.pinned { XCTAssertEqual(pressure, .critical, "begingetal \(seed)") }
            }
            XCTAssertEqual(tabs.map(\.lastActive), tabs.map(\.lastActive).sorted(), "begingetal \(seed)")
        }
        var meter = CPUMeter(); let t = Date(timeIntervalSince1970: 5000)
        _ = meter.percent(pid: 1, seconds: 10, now: t)
        XCTAssertNil(meter.percent(pid: 1, seconds: 11, now: t.addingTimeInterval(-3600)), "klok terug: geen onzin tonen")
        XCTAssertEqual(meter.percent(pid: 1, seconds: 12, now: t.addingTimeInterval(-3598))!, 50, accuracy: 0.01)
        XCTAssertFalse(TakeoverRules.activationMayTakeOver(wasInBackground: true, sinceUnlock: 2, sinceInterruption: nil))
        XCTAssertTrue(TakeoverRules.activationMayTakeOver(wasInBackground: true, sinceUnlock: -5, sinceInterruption: -5))
        XCTAssertEqual(CommandRanking.weight(of: t.addingTimeInterval(9999), now: t), 100, "bezoek uit de toekomst telt als nieuw")
    }

    // MARK: 9 — YouTube-pagina's die halverwege ophouden of raar zijn
    func testDamagedFeedNeverCrashes() {
        var d = Dice(state: 3424)
        let item = #"{"videoRenderer":{"videoId":"aqz-KE-bpKQ","title":{"runs":[{"text":"Bünny \\"q\\" } {"}]},"ownerText":{"simpleText":"日本"},"lengthText":{"simpleText":"9:56"}}}"#
        let page = "<html><script>var ytInitialData = {\"a\":[" + [item, item.replacingOccurrences(of: "aqz-KE-bpKQ", with: "BBBBBBBBBBB")].joined(separator: ",") + "]};</script>"
        XCTAssertEqual(YouTubeFeedParser.videos(fromHTML: page).map(\.id), ["aqz-KE-bpKQ", "BBBBBBBBBBB"])
        for i in 0..<3000 {
            var bytes = [UInt8](page.utf8)
            for _ in 0..<(1 + d.below(5)) where !bytes.isEmpty {
                let at = d.below(bytes.count)
                switch d.below(3) { case 0: bytes[at] = UInt8(d.below(256)); case 1: bytes.removeSubrange(at..<min(bytes.count, at + d.below(40))); default: bytes = Array(bytes.prefix(at + 1)) }
            }
            let list = YouTubeFeedParser.videos(fromHTML: String(decoding: bytes, as: UTF8.self))
            XCTAssertEqual(Set(list.map(\.id)).count, list.count, "begingetal 3424, nr. \(i)")
            for v in list { XCTAssertEqual(v.url.host, "www.youtube.com"); _ = v.thumbnail; XCTAssertEqual(FeedVideo(plist: v.plist), v) }
        }
        for deep in ["[", "{\"a\":"] { XCTAssertTrue(YouTubeFeedParser.videos(fromHTML: "ytInitialData = {\"a\":" + String(repeating: deep, count: 60_000)).isEmpty) }
        let closed = String(repeating: "[", count: 60_000) + String(repeating: "]", count: 60_000)
        XCTAssertTrue(YouTubeFeedParser.videos(fromHTML: "ytInitialData = {\"a\":" + closed + "}").isEmpty)
    }
}
