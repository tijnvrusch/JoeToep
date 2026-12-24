import XCTest
@testable import JoeToep

/// V31 — pure regels: stil wachten op de AirPods en "Browse for Me".
final class V31LogicTests: XCTestCase {
    func testHoldOnlyWhileHeadphonesAreExpected() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var m = HeadphoneMemory()
        XCTAssertFalse(m.shouldHold(outputs: ["Speaker"], at: now), "nooit een koptelefoon gezien → nooit stil")
        m.note(outputs: ["BluetoothA2DPOutput"], at: now)
        XCTAssertTrue(m.shouldHold(outputs: ["Speaker"], at: now.addingTimeInterval(60)))
        XCTAssertFalse(m.shouldHold(outputs: ["BluetoothA2DPOutput"], at: now), "AirPods zijn er al")
        XCTAssertFalse(m.shouldHold(outputs: ["AirPlay"], at: now)); XCTAssertFalse(m.shouldHold(outputs: [], at: now))
        XCTAssertFalse(m.shouldHold(outputs: ["Speaker"], at: now.addingTimeInterval(3601)))
        m.note(outputs: ["Speaker"], at: now.addingTimeInterval(10)); XCTAssertEqual(m.lastSeen, now)
        m.missed(); XCTAssertFalse(m.shouldHold(outputs: ["Speaker"], at: now), "na één gemiste keer niet opnieuw wachten")
    }
    func testFinishedVideoStartsAgainFromTheBeginning() {
        XCTAssertEqual(ResumeRule.start(time: 120, duration: 300), 120)
        XCTAssertEqual(ResumeRule.start(time: 299.5, duration: 300), 0)
        XCTAssertEqual(ResumeRule.start(time: 100, duration: 300, ended: true), 0)
        XCTAssertEqual(ResumeRule.start(time: 4000, duration: nil), 4000, "livestream")
        XCTAssertEqual(ResumeRule.start(time: 3, duration: 3), 3)
    }
    #if canImport(WebKit) && !SWIFT_PACKAGE
    @MainActor func testResumeAddressDropsAnOldTimeWhenTheVideoStartsOver() {
        let old = URL(string: "https://m.youtube.com/watch?v=abc&t=11s")!
        XCTAssertEqual(WebSession.resumeURL(old, at: 0).absoluteString, "https://m.youtube.com/watch?v=abc")
        XCTAssertEqual(WebSession.resumeURL(old, at: 42).absoluteString, "https://m.youtube.com/watch?v=abc&t=42s")
        XCTAssertEqual(WebSession.resumeURL(old, at: nil), old, "gedeelde link met tijd blijft zoals hij is")
    }
    #endif
    func testRingLogKeepsTheLastLines() {
        var log = RingLog(limit: 3)
        for i in 1...5 { log.add("regel \(i)") }
        XCTAssertEqual(log.lines.count, 3); XCTAssertTrue(log.lines[0].hasSuffix("regel 3")); XCTAssertTrue(log.lines[2].hasSuffix("regel 5"))
    }

    private let results = """
    <div><a rel="nofollow" class="result__a" href="https://duckduckgo.com/y.js?ad_domain=shop.com&u3=x">Ad</a></div>
    <div><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.otters.org%2Fhands%3Fa%3D1&amp;rut=abc">Why <b>otters</b> don&#x27;t drift</a>
    <a class="result__snippet" href="x"><b>Otters</b> hold hands &amp; kelp.</a></div>
    <div><a class="result__a" href="https://otters.org/second">Same site</a></div>
    <div><a class="result__a" href="https://m.youtube.com/watch?v=1">Video</a></div>
    <div><a class="result__a" href="javascript:alert(1)">Bad</a></div>
    <div><a class="result__a" href="https://zoo.example/otter">Zoo</a><a class="result__snippet">Zoo text.</a></div>
    """
    func testResultsAreParsedAndFiltered() {
        let hits = BrowseForMe.hits(fromResults: results)
        XCTAssertEqual(hits.map(\.url.absoluteString), ["https://www.otters.org/hands?a=1", "https://zoo.example/otter"])
        XCTAssertEqual(hits[0].title, "Why otters don't drift"); XCTAssertEqual(hits[0].snippet, "Otters hold hands & kelp.")
        XCTAssertTrue(BrowseForMe.hits(fromResults: "").isEmpty); XCTAssertTrue(BrowseForMe.hits(fromResults: "class=\"result__a\"").isEmpty)
        XCTAssertEqual(BrowseForMe.searchURL("c++ & co")?.absoluteString, "https://html.duckduckgo.com/html/?q=c%2B%2B%20%26%20co")
    }
    func testPageTextSkipsMenusAndScripts() {
        let html = """
        <html><head><title lang="en">Sea &amp; otters</title><style>p{color:red}</style></head><body><nav><p>Home about contact login register now</p></nav>
        <script>var p = "<p>this is script text that should never show</p>";</script>
        <p>Sea otters hold hands so that they do not drift apart.</p><ul><li>They also wrap themselves in kelp while sleeping.</li><li>Short</li></ul>
        <footer><p>Copyright notice with more than five words here</p></footer></body></html>
        """
        let page = BrowseForMe.page(fromHTML: html, url: URL(string: "https://zoo.example")!)
        XCTAssertEqual(page.title, "Sea & otters")
        XCTAssertEqual(page.text, "Sea otters hold hands so that they do not drift apart.\nThey also wrap themselves in kelp while sleeping.")
    }
    func testReportMixesSourcesWithoutRepeating() {
        func source(_ n: Int, _ text: String) -> BrowseForMe.Source {
            let url = URL(string: "https://s\(n).example")!
            return .init(hit: .init(title: "S\(n)", url: url, snippet: "In zoo \(n) visitors love watching otters hold paws near the glass."), page: text.isEmpty ? nil : PageContent(title: "S\(n)", url: url, text: text))
        }
        let report = BrowseForMe.report(query: "why do otters hold hands", sources: [
            source(0, "Otters hold hands so they do not drift apart while sleeping. The zoo opens at nine in the morning every day."),
            source(1, "Otters hold hands so they do not drift apart while sleeping. Mothers hold the hands of pups to teach them to float."),
            source(2, "")])
        XCTAssertTrue(report.lead.contains("drift apart"))
        XCTAssertEqual(report.points.filter { $0.text.contains("drift apart") }.count, 0, "dezelfde zin niet twee keer")
        XCTAssertTrue(report.points.contains { $0.source == 2 }, "een pagina die niet laadde telt mee met het fragment")
        XCTAssertTrue(BrowseForMe.report(query: "x", sources: []).lead.isEmpty)
        XCTAssertFalse(BrowseForMe.relevant("Audi, Volkswagen to hold board meetings on US plant next week", to: "why do sea otters hold hands"))
        XCTAssertFalse(BrowseForMe.relevant("Do sea otters hold paws in the wild?", to: "why do sea otters hold hands"))
        XCTAssertTrue(BrowseForMe.relevant("Sea otters hold paws to stay together.", to: "why do sea otters hold hands"))
    }
    func testDecodeAndHugePagesStayFast() {
        XCTAssertEqual(BrowseForMe.decode("&#8217;&#x41;&amp;lt;&#99999999;"), "’A&lt;&#99999999;")
        let html = String(repeating: "<div><p>Otters hold hands while sleeping in the cold water.</p><script>x</script>", count: 6000)
        let start = Date(); _ = BrowseForMe.page(fromHTML: html, url: URL(string: "https://a.example")!)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
