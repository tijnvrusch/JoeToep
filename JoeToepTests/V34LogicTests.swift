import XCTest
@testable import JoeToep

/// V34 — tekstveld zonder letterverlies, minispeler en voortgang (pure logica).
final class V34LogicTests: XCTestCase {
    /// Precies de volgorde die op de iPhone een letter kostte: een late hertekening met oudere tekst.
    func testLateRendersNeverOverwriteTyping() {
        var e = TextEcho("")
        e.typed("h")
        XCTAssertFalse(e.shouldWrite(""), "oude, lege tekst mag de h niet wissen")
        e.typed("he"); XCTAssertFalse(e.shouldWrite("h"))
        XCTAssertFalse(e.shouldWrite("he"))
        XCTAssertFalse(e.shouldWrite("h"), "ook niet als de nieuwste al een keer terugkwam")
    }
    /// Autocorrectie en "spatie wordt leesteken": weg, terug, spatie weg, komma erbij, binnen een paar milliseconden.
    func testAutocorrectAndPunctuationBurst() {
        var e = TextEcho("")
        let burst = ["hwllo", "hwll", "hwl", "hw", "h", "", "hello", "hello ", "hello", "hello,", "hello, "]
        for t in burst { e.typed(t) }
        for late in burst.dropLast() { XCTAssertFalse(e.shouldWrite(late), late) }
        XCTAssertFalse(e.shouldWrite("hello, "))
    }
    /// Spatie weg en weer terug: de oude "hallo " is gelijk aan de nieuwste. Daarna kwam "hallo" alsnog, en die wiste de spatie.
    func testSameTextTwiceDoesNotForgetWhatIsOld() {
        var e = TextEcho("")
        for t in ["hallo ", "hallo", "hallo "] { e.typed(t) }
        XCTAssertFalse(e.shouldWrite("hallo ")); XCTAssertFalse(e.shouldWrite("hallo")); XCTAssertFalse(e.shouldWrite("hallo "))
    }
    func testRealOutsideChangesStillArrive() {
        var e = TextEcho("", now: 0)
        e.typed("gi", now: 5); _ = e.shouldWrite("gi", now: 5)
        XCTAssertTrue(e.shouldWrite("github.com", now: 5.1), "aanvullen")
        XCTAssertTrue(e.shouldWrite("", now: 9), "wissen met ×")
        e.typed("a", now: 9.1); XCTAssertTrue(e.shouldWrite("otters ", now: 9.2), "suggestie overnemen")
        e.reset("x", now: 9.3); XCTAssertFalse(e.shouldWrite("x", now: 9.3))
    }
    func testClearingRightAfterTypingArrivesOnceTheFieldIsUpToDate() {
        var e = TextEcho("", now: 0)
        e.typed("a", now: 10); XCTAssertFalse(e.shouldWrite("a", now: 10.1))
        XCTAssertFalse(e.shouldWrite("", now: 10.2), "lijkt op een oude hertekening; het veld kijkt 0,12 s later zelf")
        XCTAssertTrue(e.shouldWrite("", now: 12), "na een rustig moment meteen")
    }
    func testLongTypingStaysSmall() {
        var e = TextEcho("")
        for i in 0..<5000 { e.typed("tekst \(i)") }
        XCTAssertLessThanOrEqual(e.recent.count, 300)
        e.typed("rust", now: TextEcho.clock + 60); e.typed("klaar", now: TextEcho.clock + 120); XCTAssertLessThanOrEqual(e.recent.count, 2, "oude tekst wordt opgeruimd")
        e = TextEcho(""); for i in 0..<5000 { e.typed("tekst \(i)") }
        XCTAssertFalse(e.shouldWrite("tekst 4990"))
    }

    func testMiniPlayerShowsAnotherTabOnly() {
        let a = UUID(), b = UUID(), c = UUID()
        XCTAssertNil(MiniPlayerRule.pick(playing: [a], last: nil, selected: a), "die zie je al")
        XCTAssertEqual(MiniPlayerRule.pick(playing: [a], last: nil, selected: b), a)
        XCTAssertEqual(MiniPlayerRule.pick(playing: [a, b], last: nil, selected: a), b)
        XCTAssertEqual(MiniPlayerRule.pick(playing: [], last: a, selected: b), a, "blijft staan na pauze")
        XCTAssertNil(MiniPlayerRule.pick(playing: [], last: a, selected: a))
        XCTAssertNil(MiniPlayerRule.pick(playing: [c], last: a, selected: c), "nieuwe video in beeld: oude weg")
    }
    func testFractionNeverLeavesTheBar() {
        XCTAssertEqual(MediaClock.fraction(30, of: 120), 0.25)
        XCTAssertEqual(MediaClock.fraction(500, of: 120), 1); XCTAssertEqual(MediaClock.fraction(-5, of: 120), 0)
        for bad in [0, -1, Double.nan, .infinity] { XCTAssertEqual(MediaClock.fraction(5, of: bad), 0) }
        XCTAssertEqual(MediaClock.fraction(.nan, of: 10), 0)
    }
}
