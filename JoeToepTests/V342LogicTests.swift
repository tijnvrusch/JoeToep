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
}
