import XCTest
@testable import JoeToep

/// V29 — pure logica (draait ook op Linux).
final class V29LogicTests: XCTestCase {
    private func u(_ s: String) -> URL { URL(string: s)! }

    func testSiteNames() {
        XCTAssertEqual(SiteName.site(u("https://m.youtube.com/watch?v=1")), "youtube.com")
        XCTAssertEqual(SiteName.site(u("https://news.bbc.co.uk/x")), "bbc.co.uk")
        XCTAssertEqual(SiteName.site(u("http://192.168.1.10/a")), "192.168.1.10")
        XCTAssertEqual(SiteName.site(u("http://localhost:3000")), "localhost")
        XCTAssertNil(SiteName.site(u("about:blank")))
        XCTAssertEqual(SiteName.label("youtube.com"), "YouTube")
        XCTAssertEqual(SiteName.label("nos.nl"), "Nos")
        XCTAssertEqual(SiteName.pageKey(u("https://Example.com/a/#x")), SiteName.pageKey(u("https://example.com/a")))
        XCTAssertNotEqual(SiteName.pageKey(u("https://example.com/a?b=1")), SiteName.pageKey(u("https://example.com/a")))
        XCTAssertEqual(SiteName.pageKey(u("https://example.com/")), SiteName.pageKey(u("https://example.com")))
    }
    func testTidyGroupsOnlySitesWithSeveralTabs() {
        let tabs = ["https://a.com/1", "https://b.com", "https://www.a.com/2", "about:blank", "https://c.com/1", "https://c.com/2"].map { TidyTab(id: UUID(), url: u($0)) }
        let groups = TidyLogic.groups(tabs)
        XCTAssertEqual(groups.map(\.site), ["a.com", "c.com"])
        XCTAssertEqual(groups[0].ids, [tabs[0].id, tabs[2].id])
    }
    func testDuplicatesKeepCurrentOrNewest() {
        let old = TidyTab(id: UUID(), url: u("https://a.com/x#1"), lastActive: Date(timeIntervalSince1970: 1))
        let new = TidyTab(id: UUID(), url: u("https://a.com/x"), lastActive: Date(timeIntervalSince1970: 2))
        let other = TidyTab(id: UUID(), url: u("https://a.com/y"))
        XCTAssertEqual(TidyLogic.duplicates([old, new, other], keep: nil), [old.id])
        XCTAssertEqual(TidyLogic.duplicates([old, new, other], keep: old.id), [new.id])
        XCTAssertEqual(TidyLogic.duplicates([other], keep: nil), [])
    }
    func testSiteRulesMostSpecificWins() {
        let a = UUID(), b = UUID()
        let rules = [SiteRule(site: "youtube.com", spaceID: a), SiteRule(site: "music.youtube.com", spaceID: b)]
        XCTAssertEqual(SiteRules.space(for: u("https://music.youtube.com/x"), in: rules), b)
        XCTAssertEqual(SiteRules.space(for: u("https://www.youtube.com/x"), in: rules), a)
        XCTAssertNil(SiteRules.space(for: u("https://notyoutube.com"), in: rules))
        XCTAssertEqual(SiteRules.clean(" https://www.NOS.nl/nieuws "), "nos.nl")
        XCTAssertEqual(SiteRules.clean("nos.nl"), "nos.nl")
    }
    func testSearchShortcuts() {
        let list = SearchShortcuts.defaults
        let hit = SearchShortcuts.match("W sea otters & more", in: list)
        XCTAssertEqual(hit?.shortcut.name, "Wikipedia"); XCTAssertEqual(hit?.query, "sea otters & more")
        XCTAssertEqual(hit?.shortcut.url(for: "a&b c")?.absoluteString, "https://en.wikipedia.org/w/index.php?search=a%26b%20c")
        XCTAssertNil(SearchShortcuts.match("w", in: list)); XCTAssertNil(SearchShortcuts.match("w  ", in: list))
        XCTAssertNil(SearchShortcuts.match("what is this", in: list))
        XCTAssertNil(SearchShortcut(keyword: "x", name: "", template: "https://x.com").url(for: "a"), "zonder %s geen adres")
        XCTAssertNil(SearchShortcut(keyword: "x", name: "", template: "javascript:%s").url(for: "a"))
    }
    func testMarkdownEscapesBrackets() {
        XCTAssertEqual(LinkFormat.markdown(title: "A [b]", url: u("https://e.org/x_(y)")), "[A \\[b\\]](https://e.org/x_%28y%29)")
        XCTAssertEqual(LinkFormat.markdown(title: " ", url: u("https://e.org/")), "[e.org](https://e.org/)")
    }
    func testNotesUpdateAndDisappearWhenEmpty() {
        var notes = PageNotes.setting("one", title: "A", url: u("https://a.com/#x"), in: [])
        notes = PageNotes.setting("two", title: "A", url: u("https://a.com"), in: notes)
        XCTAssertEqual(notes.map(\.text), ["two"])
        XCTAssertTrue(PageNotes.setting("  ", title: "A", url: u("https://a.com/"), in: notes).isEmpty)
    }
    func testBarSwipe() {
        XCTAssertEqual(BarSwipe.decide(dx: -70, dy: 5, predictedX: -80), .nextTab)
        XCTAssertEqual(BarSwipe.decide(dx: 20, dy: 2, predictedX: 200), .previousTab)
        XCTAssertEqual(BarSwipe.decide(dx: 10, dy: -60, predictedX: 10), .overview)
        XCTAssertEqual(BarSwipe.decide(dx: 2, dy: -18, predictedX: 4, predictedY: -120), .overview)
        XCTAssertEqual(BarSwipe.decide(dx: 15, dy: 5, predictedX: 20), .none)
        XCTAssertEqual(BarSwipe.decide(dx: 5, dy: 80, predictedX: 5), .none)
    }
    func testSpaceSwipe() {
        var s = SpaceSwipe()
        s.track(dx: -30, dy: 2); XCTAssertEqual(s.finish(), 0, "te kort: terugveren")
        XCTAssertEqual(s.finish(velocityX: -900), 1, "kort maar snel: toch wisselen")
        s.track(dx: -60, dy: 0); XCTAssertTrue(s.passedThreshold); XCTAssertEqual(s.finish(), 1)
        var back = SpaceSwipe(); back.track(dx: 90, dy: 5); XCTAssertEqual(back.finish(), -1)
        var diagonal = SpaceSwipe(); diagonal.track(dx: -90, dy: -120); XCTAssertEqual(diagonal.finish(), 0, "schuin scrollen is geen wissel"); XCTAssertEqual(diagonal.offset, 0)
        XCTAssertLessThan(SpaceSwipe.rubber(10_000, limit: 110), 110, "nooit verder dan de grens")
        XCTAssertEqual(SpaceSwipe.rubber(-50, limit: 110), -SpaceSwipe.rubber(50, limit: 110), accuracy: 0.0001)
        XCTAssertGreaterThan(SpaceSwipe.rubber(40, limit: 110), 20, "begint bijna 1-op-1")
    }
    func testSpacePagerSwipe() {   // V29.3
        var s = SpaceSwipe(); s.pageWidth = 250; s.threshold = SpaceSwipe.pageThreshold(250)
        s.track(dx: -100, dy: 3)
        XCTAssertEqual(s.offset, -100, "binnen een pagina precies met je vingers mee")
        XCTAssertEqual(s.finish(), 1, "voorbij de drempel")
        XCTAssertEqual(s.finish(velocityX: 900), 0, "terugzwaaien = blijven")
        var flick = SpaceSwipe(); flick.pageWidth = 250; flick.threshold = 70; flick.track(dx: -30, dy: 0)
        XCTAssertEqual(flick.finish(velocityX: -1000), 1, "kort maar snel geveegd")
        XCTAssertEqual(flick.finish(velocityX: -100), 0, "kort en langzaam")
        XCTAssertEqual(flick.finish(velocityX: -600), 1, "korte flick zoals op de iPhone")
        var far = SpaceSwipe(); far.pageWidth = 250; far.track(dx: 600, dy: 0)
        XCTAssertGreaterThan(far.offset, 250); XCTAssertLessThan(far.offset, 250 + 36, "voorbij een pagina stroef")
        XCTAssertEqual(far.finish(), -1)
        XCTAssertEqual(SpaceSwipe.pageThreshold(1000), 120); XCTAssertEqual(SpaceSwipe.pageThreshold(100), 56)
        XCTAssertEqual(SpaceSwipe.springVelocity(-800, remaining: 100), 8, accuracy: 0.001)
        XCTAssertEqual(SpaceSwipe.springVelocity(300, remaining: -150), 2, accuracy: 0.001)
        XCTAssertEqual(SpaceSwipe.springVelocity(800, remaining: 100), 0, "tegen de richting in: geen duw")
        XCTAssertEqual(SpaceSwipe.springVelocity(-5000, remaining: 10), 30, "begrensd")
        XCTAssertEqual(SpaceSwipe.springVelocity(-500, remaining: 0), 0)
    }
    func testFileNames() {
        XCTAssertEqual(FileNames.unique("a.pdf") { _ in false }, "a.pdf")
        XCTAssertEqual(FileNames.unique("a.pdf") { ["a.pdf", "a 2.pdf"].contains($0) }, "a 3.pdf")
        XCTAssertEqual(FileNames.unique("../../etc/passwd") { _ in false }, "-..-etc-passwd")
        XCTAssertEqual(FileNames.unique("") { _ in false }, "download")
        XCTAssertLessThanOrEqual(FileNames.unique(String(repeating: "x", count: 400) + ".zip") { _ in false }.count, 150)
    }
    func testOlderSavedTabsStillDecode() throws {
        let json = #"{"id":"6F1B0E0A-0000-4000-8000-000000000001","url":"https://a.com","pinned":true}"#
        let tab = try JSONDecoder().decode(SavedBrowserTab.self, from: Data(json.utf8))
        XCTAssertNil(tab.customTitle); XCTAssertNil(tab.pinnedURL)
    }
}
