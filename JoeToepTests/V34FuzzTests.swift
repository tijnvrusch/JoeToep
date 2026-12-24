import XCTest
@testable import JoeToep

/// V34 — duizenden willekeurige invoeren met een vast begingetal, zodat een fout altijd te herhalen is.
final class V34FuzzTests: XCTestCase {
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15; var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func chance(_ percent: Int) -> Bool { below(100) < percent }
    }
    private static let bits = ["a", "e", "Z", "é", "ß", "İ", "ı", "👩‍👩‍👧", "🇳🇱", "\u{0301}", "\u{200B}", "\u{202E}", " ", "  ", "\n", "\0", "\"", "'", "<", ">", "&", "&amp;", "&#x1F600;", "&#99999999999;",
        "<p>", "</p>", "<script>", "<title>", "/", "//", ":", ".", "..", ",", "?", "#", "%", "%2", "%zz", "@", "=", "+", "-", "*", "^", "(", ")", "0", "7", "9999999999999999999", "1e999", "NaN", "-0",
        "http://", "https://", "youtube.com", "www.", "watch?v=", "aqz-KE-bpKQ", "日本語", "عربي", "[", "]", "{", "}", "|", "\\", "##", "###", "||", "^$", "~"]
    private func text(_ d: inout Dice, _ most: Int = 14) -> String { (0..<d.below(most + 1)).map { _ in Self.bits[d.below(Self.bits.count)] }.joined() }

    /// Het tekstveld zoals het echt werkt: hertekeningen komen te laat, dubbel of in groepjes binnen.
    /// Wat je typt mag nooit veranderen, en na een rustig moment zijn veld en app altijd gelijk.
    func testTextFieldNeverLosesALetter() {
        for seed in 0..<3000 {
            var d = Dice(state: UInt64(seed)), echo = TextEcho(""), field = "", app = "", late: [String] = []
            for _ in 0..<60 {
                switch d.below(10) {
                case 0..<5:   // typen, wissen, of een woord vervangen zoals autocorrectie doet
                    let keys = d.chance(30) ? 1 + d.below(6) : 1
                    for _ in 0..<keys {
                        if d.chance(30), !field.isEmpty { field.removeLast() } else { field += ["a", "b", " ", ",", "é"][d.below(5)] }
                        echo.typed(field); app = field; late.append(app)
                    }
                default:      // een hertekening, soms slaat hij er een paar over
                    guard !late.isEmpty else { continue }
                    let shown = late.remove(at: 0); if d.chance(30), !late.isEmpty { late.removeFirst() }
                    let before = field
                    if echo.shouldWrite(shown) { field = shown }
                    XCTAssertEqual(field, before, "begingetal \(seed): letter kwijt")
                }
            }
            for shown in late where echo.shouldWrite(shown) { field = shown }
            XCTAssertEqual(field, app, "begingetal \(seed)")
        }
    }
    /// Met wissen, aanvullen en suggesties ertussendoor, inclusief het vangnet na een rustig moment.
    func testOutsideChangesAlwaysWinInTheEnd() {
        for seed in 0..<3000 {
            var d = Dice(state: UInt64(seed) &+ 77_000), echo = TextEcho(""), field = "", app = "", late: [String] = []
            for _ in 0..<60 {
                switch d.below(10) {
                case 0..<4: field += ["a", "b", " "][d.below(3)]; echo.typed(field); app = field; late.append(app)
                case 4: app = ["", "github.com", "otters", "a", "ab"][d.below(5)]; late.append(app)
                default: if !late.isEmpty { let shown = late.removeFirst(); if echo.shouldWrite(shown) { field = shown } }
                }
            }
            for shown in late where echo.shouldWrite(shown) { field = shown }
            if field != app { echo.reset(app); field = app }   // CommandTextField.checkLater
            XCTAssertEqual(field, app)
            field += "x"; echo.typed(field); app = field
            XCTAssertFalse(echo.shouldWrite(app)); XCTAssertEqual(field, app, "begingetal \(seed): daarna gewoon verder typen")
        }
    }
    func testParsersSurviveAnything() {
        var d = Dice(state: 34)
        let page = URL(string: "https://example.com/a?b=c")!
        for _ in 0..<6000 {
            let a = text(&d), b = text(&d, 5)
            if let v = QuickMath.evaluate(a) { XCTAssertTrue(v.isFinite); _ = QuickMath.format(v) }
            _ = QuickMath.format(Double(bitPattern: d.next()))
            _ = CommandRanking.score(b, RankedPage(title: a, url: URL(string: a) ?? page, visits: 1)); _ = CommandRanking.oneTypo(a, b)
            _ = CommandRanking.completion(b, sites: [(a, 1), ("github.com", 2)])
            _ = SearchSuggestParser.parse(Data(a.utf8), query: b, limit: 5)
            _ = BrowseForMe.decode(a); _ = BrowseForMe.plain(a); _ = BrowseForMe.target(a); _ = BrowseForMe.searchURL(a)
            _ = BrowseForMe.hits(fromResults: a); _ = BrowseForMe.page(fromHTML: a, url: page)
            _ = SiteName.pageKey(URL(string: a)); _ = SiteName.site(URL(string: a)); _ = SiteRules.clean(a)
            _ = ExperimentalFilterParser.selectors(from: a); _ = try? ExperimentalFilterParser.rulesJSON(from: a)
            XCTAssertFalse(FileNames.unique(a) { _ in false }.contains("/"), "bestandsnaam uit \(a.debugDescription)")
            _ = LinkFormat.markdown(title: a, url: page); _ = SearchShortcuts.match(a, in: SearchShortcuts.load(UserDefaults(suiteName: "v34-fuzz")!))
        }
    }
    func testClocksAndSizesSurviveAnyNumber() {
        var d = Dice(state: 59)
        let odd: [Double] = [0, -0.0, -1, 1, .nan, .infinity, -.infinity, 1e300, -1e300, .greatestFiniteMagnitude, .leastNonzeroMagnitude, 1e18, 9.3e18, 359999, 86399.999]
        for i in 0..<8000 {
            let a = i < odd.count * odd.count ? odd[i / odd.count] : Double(bitPattern: d.next()), b = i < odd.count * odd.count ? odd[i % odd.count] : Double(bitPattern: d.next())
            XCTAssertFalse(MediaClock.text(a).isEmpty && a.isFinite && a >= 1 && a < 1e6)
            let f = MediaClock.fraction(a, of: b); XCTAssertTrue(f >= 0 && f <= 1, "\(a) van \(b) = \(f)")
            _ = ResumeRule.start(time: a, duration: b); _ = ByteText.megabytes(d.next())
            _ = SpaceSwipe.rubber(a, limit: abs(b)); _ = BarSwipe.decide(dx: a, dy: b, predictedX: b, predictedY: a)
        }
    }
    func testMiniPlayerNeverShowsTheTabYouAreLookingAt() {
        var d = Dice(state: 5); let ids = (0..<6).map { _ in UUID() }
        for _ in 0..<5000 {
            let playing = ids.filter { _ in d.chance(30) }, selected = ids[d.below(6)], last = d.chance(60) ? ids[d.below(6)] : nil
            let shown = MiniPlayerRule.pick(playing: playing, last: last, selected: selected)
            XCTAssertNotEqual(shown, selected)
            if playing.contains(where: { $0 != selected }) { XCTAssertTrue(playing.contains(shown!), "iets wat speelt gaat voor") }
        }
    }
}
