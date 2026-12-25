import XCTest
@testable import JoeToep

/// V34.3 — "Voor later", de leesweergave en het voorlezen: alleen de regels, zonder scherm of opslag.
final class V343LogicTests: XCTestCase {
    typealias Dice = V34FuzzTests.Dice
    private let same: LaterList.Same = { $0.absoluteString.lowercased() == $1.absoluteString.lowercased() }
    private func url(_ n: String) -> URL { URL(string: "https://x.nl/\(n)")! }
    private func list(_ names: String...) -> LaterList { var l = LaterList(); for n in names { l.add(title: n, url: url(n), same: same) }; return l }
    private func names(_ l: LaterList) -> [String] { l.waiting.map(\.title) }

    // MARK: Voor later
    func testSavingKeepsTheOrderAndNothingTwice() {
        var l = list("a", "b", "c")
        XCTAssertEqual(names(l), ["a", "b", "c"], "wie het eerst bewaard is, is het eerst aan de beurt")
        XCTAssertFalse(l.add(title: "anders", url: url("B"), same: same)); XCTAssertEqual(names(l), ["a", "b", "c"])
        XCTAssertFalse(l.add(title: "bestand", url: URL(string: "file:///etc/hosts")!, same: same))
        XCTAssertFalse(l.add(title: "script", url: URL(string: "javascript:alert(1)")!, same: same)); XCTAssertEqual(l.items.count, 3)
    }
    func testOpenedItemsMoveDownAndCanComeBack() {
        var l = list("a", "b", "c"); let now = Date()
        l.setOpened(l.items[0].id, now); l.setOpened(l.items[2].id, now.addingTimeInterval(5))
        XCTAssertEqual(names(l), ["b"]); XCTAssertEqual(l.done.map(\.title), ["c", "a"], "laatst geopend bovenaan")
        XCTAssertTrue(l.add(title: "", url: url("a"), same: same), "opnieuw bewaren zet hem weer in de rij")
        XCTAssertEqual(names(l), ["b", "a"], "met zijn oude naam, achteraan")
        l.clearOpened(); XCTAssertEqual(l.items.count, 2)
    }
    func testOpenedItemsLeaveAfterAMonthWaitingOnesNever() {
        let now = Date(), long = now.addingTimeInterval(-400 * 86_400)
        var l = LaterList([LaterItem(title: "wacht", url: url("w"), added: long), LaterItem(title: "gezien", url: url("g"), added: long, opened: now.addingTimeInterval(-31 * 86_400)),
                           LaterItem(title: "net gezien", url: url("n"), added: long, opened: now.addingTimeInterval(-29 * 86_400))])
        l.trim(now: now); XCTAssertEqual(l.items.map(\.title), ["wacht", "net gezien"])
    }
    func testAFullListNeverDropsWhatYouStillWantToSee() {
        var l = LaterList((0..<LaterList.limit).map { LaterItem(title: "\($0)", url: url("\($0)"), opened: $0 < 3 ? Date().addingTimeInterval(Double($0)) : nil) })
        l.add(title: "nieuw", url: url("nieuw"), same: same)
        XCTAssertEqual(l.items.count, LaterList.limit); XCTAssertEqual(l.done.map(\.title), ["2", "1"], "de oudste geopende gaat eruit")
        for n in 0..<5 { l.add(title: "extra", url: url("extra\(n)"), same: same) }
        XCTAssertEqual(l.waiting.count, LaterList.limit - 3 + 6, "vol met alleen wachtende: dan liever iets te lang dan iets kwijt")
    }
    func testDraggingMatchesTheSystemList() {
        var d = Dice(state: 343)
        for _ in 0..<400 {
            var l = LaterList((0..<(1 + d.below(8))).map { LaterItem(title: "\($0)", url: url("\($0)"), opened: d.chance(25) ? Date() : nil) })
            var model = l.waiting.map(\.title); guard !model.isEmpty else { continue }
            let source = IndexSet((0..<model.count).filter { _ in d.chance(35) }), target = d.below(model.count + 1), done = l.done.map(\.id)
            // Zo doet SwiftUI het: wat je sleept landt vóór wat er op `target` stond.
            let moving = source.map { model[$0] }, anchor = model.enumerated().first { $0.offset >= target && !source.contains($0.offset) }?.element
            model.removeAll(where: moving.contains); model.insert(contentsOf: moving, at: anchor.flatMap(model.firstIndex) ?? model.count)
            l.moveWaiting(from: source, to: target)
            XCTAssertEqual(l.waiting.map(\.title), model); XCTAssertEqual(l.done.map(\.id), done)
        }
        var l = list("a", "b"); l.moveWaiting(from: IndexSet([7]), to: 90); XCTAssertEqual(names(l), ["a", "b"], "onzin verandert niets")
        l.moveWaiting(from: IndexSet([0, 9]), to: 90); XCTAssertEqual(names(l), ["b", "a"])
    }
    func testNextSkipsWhereYouAreAndWhatDoesNotFit() {
        var l = list("a", "b", "c")
        XCTAssertEqual(l.next(after: url("a"), same: same)?.title, "b"); XCTAssertEqual(l.next(after: nil, same: same)?.title, "a")
        XCTAssertEqual(l.next(after: url("a"), same: same) { $0.path == "/c" }?.title, "c")
        XCTAssertNil(l.next(after: url("a"), same: same) { _ in false })
        l.items.forEach { l.setOpened($0.id, Date()) }; XCTAssertNil(l.next(after: nil, same: same))
    }
    func testOnlyAPlainVideoContinuesWithTheList() {
        for (raw, goes) in [("https://www.youtube.com/watch?v=abc", true), ("https://m.youtube.com/watch?v=abc&t=5", true), ("https://www.youtube.com/watch?v=abc&list=PL1", false),
                            ("https://www.youtube.com/watch?v=abc&list=", true), ("https://www.youtube.com/shorts/abc", false), ("https://www.youtube.com/live/abc", false), ("https://www.youtube.com/", false)] {
            XCTAssertEqual(LaterPlayback.finishes(URL(string: raw)!), goes, raw)
        }
        let suite = "v343-" + UUID().uuidString, store = UserDefaults(suiteName: suite)!; defer { store.removePersistentDomain(forName: suite) }
        XCTAssertFalse(LaterPlayback.enabled(store), "staat uit tot je hem aanzet")
        store.set(true, forKey: LaterPlayback.key); XCTAssertTrue(LaterPlayback.enabled(store))
    }

    // MARK: Leesweergave
    func testReaderStyleStaysWithinItsBounds() {
        var s = ReaderStyle(); for _ in 0..<40 { s.grow(1) }
        XCTAssertEqual(s.size, 34); XCTAssertFalse(s.canGrow); for _ in 0..<40 { s.grow(-1) }
        XCTAssertEqual(s.size, 14); XCTAssertFalse(s.canShrink); XCTAssertTrue(s.canGrow)
        XCTAssertEqual(ReaderStyle(size: .nan).size, 19); XCTAssertEqual(ReaderStyle(size: .infinity).size, 19); XCTAssertEqual(ReaderStyle(size: -3).size, 14)
    }
    func testReaderStyleSurvivesARestartAndOddData() {
        let suite = "v343-" + UUID().uuidString, store = UserDefaults(suiteName: suite)!; defer { store.removePersistentDomain(forName: suite) }
        XCTAssertEqual(ReaderStyle.load(store), ReaderStyle())
        let mine = ReaderStyle(size: 25, theme: .sepia, font: .rounded); mine.save(store); XCTAssertEqual(ReaderStyle.load(store), mine)
        store.set(Data(#"{"size":27,"theme":"uit de toekomst","font":"sans"}"#.utf8), forKey: ReaderStyle.key)
        XCTAssertEqual(ReaderStyle.load(store), ReaderStyle(size: 27, theme: .auto, font: .sans), "één onbekende keuze kost niet de rest")
        store.set(Data("kapot".utf8), forKey: ReaderStyle.key); XCTAssertEqual(ReaderStyle.load(store), ReaderStyle())
        XCTAssertEqual(ReaderStyle(size: 21, theme: .dark, font: .sans).script, #"{size:21,theme:"dark",font:"sans"}"#)
    }

    // MARK: Voorlezen
    func testSpeedsGoRoundAndStayUnderstandable() {
        var rate = 1.0, seen: [String] = []
        for _ in ReadAloud.rates { seen.append(ReadAloud.label(rate)); rate = ReadAloud.nextRate(after: rate) }
        XCTAssertEqual(seen, ["1×", "1.25×", "1.5×", "1.75×", "2×", "0.75×"]); XCTAssertEqual(rate, 1)
        let engine = ReadAloud.rates.map(ReadAloud.engineRate)
        XCTAssertEqual(engine, engine.sorted()); XCTAssertEqual(ReadAloud.engineRate(1), 0.5); XCTAssertTrue(engine.allSatisfy { $0 > 0.3 && $0 < 0.7 })
    }
    func testContinuingStartsAtAWholeWord() {
        let text = "De snelle vos 🦊 springt"
        XCTAssertEqual(ReadAloud.rest(of: text, from: 5).text, "snelle vos 🦊 springt"); XCTAssertEqual(ReadAloud.rest(of: text, from: 5).skipped, 3)
        XCTAssertEqual(ReadAloud.rest(of: text, from: 0).text, text); XCTAssertEqual(ReadAloud.rest(of: text, from: 999).text, "")
        XCTAssertEqual(ReadAloud.rest(of: text, from: 15).text, "🦊 springt", "midden in een emoji")
    }
    func testContinuingNeverLosesOrRepeatsMoreThanAWord() {
        var d = Dice(state: 3430); let bits = ["a", "woord", " ", "  ", "👩‍👩‍👧", "é", "e\u{0301}", "🇳🇱", "日本", "\n", "-", "."]
        for _ in 0..<3000 {
            let text = (0..<d.below(12)).map { _ in bits[d.below(bits.count)] }.joined(), at = d.below(text.utf16.count + 4), rest = ReadAloud.rest(of: text, from: at)
            XCTAssertLessThanOrEqual(rest.skipped, max(at, 0)); XCTAssertEqual(rest.skipped + rest.text.utf16.count, text.utf16.count); XCTAssertTrue(text.hasSuffix(rest.text) || rest.text.isEmpty)
            if rest.skipped > 0, !rest.text.isEmpty { XCTAssertTrue(text.dropLast(rest.text.count).last?.isWhitespace ?? true, "begint midden in een woord: \(text.debugDescription) op \(at)") }
        }
    }
    func testTheVoiceSpeaksTheLanguageOfTheText() {
        let all = ["en-GB", "en-US", "nl-BE", "nl-NL", "zh-CN", "fr-CA"]
        XCTAssertEqual(ReadAloud.voiceLanguage(for: "nl", preferred: ["nl-NL", "en-US"], available: all), "nl-NL")
        XCTAssertEqual(ReadAloud.voiceLanguage(for: "nl", preferred: ["nl-BE"], available: all), "nl-BE", "jouw eigen streek")
        XCTAssertEqual(ReadAloud.voiceLanguage(for: "en", preferred: ["nl-NL"], available: all), "en-US"); XCTAssertEqual(ReadAloud.voiceLanguage(for: "en-GB", preferred: ["en-US"], available: all), "en-GB")
        XCTAssertEqual(ReadAloud.voiceLanguage(for: "zh-Hans", preferred: [], available: all), "zh-CN"); XCTAssertEqual(ReadAloud.voiceLanguage(for: "fr", preferred: [], available: all), "fr-CA", "wat er is")
        XCTAssertNil(ReadAloud.voiceLanguage(for: "xx", preferred: ["nl-NL"], available: all)); XCTAssertNil(ReadAloud.voiceLanguage(for: "", preferred: [], available: all))
    }
}
