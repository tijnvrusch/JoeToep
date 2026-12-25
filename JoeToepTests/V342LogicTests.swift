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
}
