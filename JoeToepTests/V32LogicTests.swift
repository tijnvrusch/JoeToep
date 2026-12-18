import XCTest
@testable import JoeToep

/// V32 — slim zoeken, adres aanvullen, rekenen en suggesties (pure logica).
final class V32LogicTests: XCTestCase {
    private func page(_ t: String, _ u: String, _ v: Double = 0) -> RankedPage { RankedPage(title: t, url: URL(string: u)!, visits: v) }

    func testWordsInAnyOrderAccentsAndTypos() {
        let p = page("Café Müller – Reserveren in Maastricht", "https://www.cafemuller.nl/reserveren")
        for q in ["maastricht cafe", "CAFÉ", "res maas", "muller", "mullre", "reservren", "maastrict"] { XCTAssertNotNil(CommandRanking.score(q, p), q) }
        for q in ["amsterdam", "cafe amsterdam", "xuller", "   "] { XCTAssertNil(CommandRanking.score(q, p), q) }
    }
    func testBetterMatchBeatsManyVisitsAndVisitsBreakTies() {
        let a = page("Otters", "https://zoo.nl/otters"), b = page("Nieuws", "https://nos.nl/otters-in-de-maas", 5000)
        XCTAssertEqual(CommandRanking.top("otters", in: [b, a], limit: 2).first, a)
        let often = page("GitHub", "https://github.com/a", 900), rare = page("GitHub", "https://github.com/b", 10)
        XCTAssertEqual(CommandRanking.top("git", in: [rare, often], limit: 1), [often])
    }
    func testRecentVisitsWeighMore() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertGreaterThan(CommandRanking.weight(of: now.addingTimeInterval(-3600), now: now), CommandRanking.weight(of: now.addingTimeInterval(-100 * 86400), now: now))
    }
    func testCompletionOnlyForSitesYouReallyVisit() {
        let s: [(host: String, visits: Double)] = [("github.com", 400), ("gitlab.com", 200), ("gist.example", 10)]
        XCTAssertEqual(CommandRanking.completion("git", sites: s), "github.com"); XCTAssertEqual(CommandRanking.completion("GitL", sites: s), "gitlab.com")
        for t in ["g", "gis", "github.com", "git hub", "https://git", "git/"] { XCTAssertNil(CommandRanking.completion(t, sites: s), t) }
        XCTAssertEqual(CommandRanking.bareHost(URL(string: "https://m.youtube.com/x")!), "youtube.com"); XCTAssertEqual(CommandRanking.bareHost(URL(string: "https://m.nl/")!), "m.nl")
    }
    func testMath() {
        let ok: [(String, String)] = [("12*8", "96"), ("12,5 * 8", "100"), ("(3+4)/2", "3.5"), ("15% van 80", "12"), ("2^10", "1024"), ("-3 + 5", "2"), ("1 / 3", "0.33333333"), ("24/7=", "3.42857143"), ("7 × 6 =", "42"), ("2^3^2", "512"), ("18 - 12 - 2", "4"), ("-2^2", "-4")]
        for (q, a) in ok { XCTAssertEqual(QuickMath.evaluate(q).map(QuickMath.format), a, q) }
        for q in ["", "12", "-5", "hallo", "18-12-2026", "06-12345678", "1.2.3", "18/12/2026", "24/7", "50/50", "1 / 0", "2+", "(3+4", "3**4", "((((", "c++", "24/7 winkel", String(repeating: "(", count: 79)] { XCTAssertNil(QuickMath.evaluate(q), q) }
    }
    func testSuggestionAnswersAreCleaned() {
        let d = Data(#"["ott",["ott","Otters","otters"," otter baby ","",5,"x","y"],[],{}]"#.utf8)
        XCTAssertEqual(SearchSuggestParser.parse(d, query: "ott", limit: 3), ["Otters", "otter baby", "x"])
        XCTAssertEqual(SearchSuggestParser.parse(Data("<html>".utf8), query: "a", limit: 3), [])
    }
    /// 3000 pagina's (de volle geschiedenis) moeten ruim binnen één toetsaanslag doorzocht zijn.
    func testFastEnoughForEveryKeystroke() {
        let pages = (0..<3000).map { page("Een pagina over onderwerp \($0) met een gewone titel", "https://site\($0 % 90).example/artikel/\($0)", Double($0 % 300)) }
        let start = Date(); for q in ["onderwerp 29", "titel pagna", "site12 artikel"] { _ = CommandRanking.top(q, in: pages, limit: 5) }
        let each = Date().timeIntervalSince(start) / 3
        print("V32 zoeken in 3000 pagina's: \(Int(each * 1000)) ms"); XCTAssertLessThan(each, 0.4)
    }
}
