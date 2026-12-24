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
        XCTAssertEqual(e.recent, ["he"], "bij: de rest is vergeten")
    }
    /// Autocorrectie en "spatie wordt leesteken": weg, terug, spatie weg, komma erbij, binnen een paar milliseconden.
    func testAutocorrectAndPunctuationBurst() {
        var e = TextEcho("")
        let burst = ["hwllo", "hwll", "hwl", "hw", "h", "", "hello", "hello ", "hello", "hello,", "hello, "]
        for t in burst { e.typed(t) }
        for late in burst.dropLast() { XCTAssertFalse(e.shouldWrite(late), late) }
        XCTAssertFalse(e.shouldWrite("hello, "))
    }
    func testRealOutsideChangesStillArrive() {
        var e = TextEcho("")
        e.typed("gi"); _ = e.shouldWrite("gi")
        XCTAssertTrue(e.shouldWrite("github.com"), "aanvullen")
        XCTAssertTrue(e.shouldWrite(""), "wissen met ×")
        e.typed("a"); XCTAssertTrue(e.shouldWrite("otters "), "suggestie overnemen")
        e.reset("x"); XCTAssertFalse(e.shouldWrite("x"))
    }
    func testClearingRightAfterTypingArrivesOnceTheFieldIsUpToDate() {
        var e = TextEcho("")
        e.typed("a"); XCTAssertFalse(e.shouldWrite("a")); XCTAssertTrue(e.shouldWrite(""))
    }
    func testLongTypingStaysSmall() {
        var e = TextEcho("")
        for i in 0..<5000 { e.typed("tekst \(i)") }
        XCTAssertLessThanOrEqual(e.recent.count, 80)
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
