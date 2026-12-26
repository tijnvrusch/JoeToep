import XCTest
#if os(iOS)
import UIKit

/// V34.3 — op de iPhone: sluiten ongedaan maken, meerdere tabs kiezen, vasthouden op +, voor later, de leesweergave en voorlezen (met een stille stem).
final class V343PhoneTests: V341Robot {
    private let stilleStem = ["-testQuietVoiceV343", "YES", "-laterV343", "<data></data>"]
    /// Genoeg tijd om de knop te bekijken, ook als één blik op GitHub seconden duurt. De echte zes seconden: `testOngedaanMakenVerdwijntVanzelf`.
    private let ruimeTijd = ["-testUndoSecondsV343", "60"]
    @MainActor private var ongedaan: XCUIElement { app.buttons["tabGrid.undo"].firstMatch }
    /// Midden op de knop. XCUITest zelf wijkt soms uit naar een hoek, omdat de balk onder het overzicht in de schermboom blijft staan.
    @MainActor private func tik(_ e: XCUIElement) { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: e.frame.midX, dy: e.frame.midY)).tap() }
    @MainActor private func overzicht() { tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop") }
    @MainActor private func namen() -> [String] {
        // In één opname lezen: kaart voor kaart gaat mis als er net een aan het verdwijnen is.
        func zoek(_ s: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] { (s.identifier == "tabGrid.card" ? [s] : []) + s.children.flatMap(zoek) }
        guard let alles = try? app.snapshot() else { return [] }
        return zoek(alles).sorted { ($0.frame.minY.rounded(), $0.frame.minX) < ($1.frame.minY.rounded(), $1.frame.minX) }.map(\.label)
    }
    @MainActor private func sluit(_ naam: String) { app.buttons["Close " + naam].firstMatch.tap(); wacht("\(naam) hoort weg te gaan") { !kaart(naam).exists } }
    /// Kiest een regel uit het paginamenu, en scrolt ernaartoe als dat nodig is.
    @MainActor private func menu(_ regel: String, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["phone.menu"].tap()
        let lijst = app.descendants(matching: .any)["phone.menu.list"].firstMatch, knop = app.buttons[regel].firstMatch
        XCTAssertTrue(lijst.waitForExistence(timeout: 5), file: file, line: line)
        for _ in 0..<8 where !(knop.exists && knop.isHittable && knop.frame.maxY < app.frame.maxY - 30) { lijst.swipeUp(velocity: 700) }
        XCTAssertTrue(knop.exists, "\(regel) hoort in het menu te staan", file: file, line: line); knop.tap()
        wacht("Het menu hoort dicht te gaan", file: file, line: line) { !lijst.exists }
    }
    @MainActor private var later: XCUIElementQuery { app.buttons.matching(identifier: "later.row") }
    @MainActor private func opent(_ naam: String, _ na: String, file: StaticString = #filePath, line: UInt = #line) {
        wacht("\(na) hoort \(naam) er te staan", tot: 20, file: file, line: line) { kop(naam).exists && scherm() == .pagina }
    }

    /// V34.3.1: Site Settings noemt de site, ook na een tabwissel, en "Pause Everything" legt een film op een gewone site stil.
    @MainActor func testSiteInstellingenEnAllesPauzeren() throws {
        try start(["FilmA", "Appel"], gekozen: 1)
        menu("Site Settings"); wacht("Het paneel hoort de site te noemen") { app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'appel.localhost'")).firstMatch.exists }
        for _ in 0..<4 where !app.buttons["Clear Data for This Site…"].exists { app.swipeUp() }   // onderaan de lijst
        XCTAssertTrue(app.buttons["Clear Data for This Site…"].exists); app.buttons["Done"].firstMatch.tap()
        wacht("Het paneel hoort dicht te gaan") { !app.buttons["Clear Data for This Site…"].exists }
        overzicht(); kaart("FilmA").tap(); opent("FilmA", "Na het kiezen van de kaart")
        app.webViews.buttons["Speel"].firstMatch.tap(); wacht("De film hoort te spelen", tot: 20) { (server.film("FilmA").last?.tijd ?? 0) > 0.5 }
        menu("Pause Everything"); wacht("De film hoort te stoppen", tot: 10) { server.film("FilmA").last?.speelt == false }
    }

    // MARK: Tab-overzicht

    @MainActor func testSluitenOngedaanMaken() throws {
        try start(["Appel", "Banaan", "Citroen", "Druif"], gekozen: 1, extra: ruimeTijd)
        overzicht(); let voor = namen(); XCTAssertEqual(voor.count, 4)
        sluit("Banaan"); wacht("Ongedaan maken hoort te verschijnen") { ongedaan.exists }; XCTAssertTrue(app.staticTexts["Tab closed"].exists)
        sluit("Druif"); wacht("Twee tegelijk") { app.staticTexts["2 tabs closed"].exists }; plaat("ongedaan")
        ongedaan.tap(); wacht("Alles hoort precies terug te staan (\(voor))") { namen() == voor }
        wacht("De knop hoort weg te gaan") { !ongedaan.exists }
        klaarknop.tap(); staatVoor("Banaan", "Na ongedaan maken", tot: 20)
        reageert("Banaan", "Na ongedaan maken")
    }
    @MainActor func testOngedaanMakenVerdwijntVanzelf() throws {
        try start(["Appel", "Banaan"]); overzicht(); app.buttons["Close Banaan"].firstMatch.tap(); wacht("de knop") { ongedaan.exists }
        wacht("Na een tel of zes hoort hij te verdwijnen", tot: 20) { !ongedaan.exists }
        XCTAssertEqual(namen(), ["Appel"]); klaarknop.tap(); staatVoor("Appel", "Daarna")
    }
    @MainActor func testVegenOmTeSluitenIsOokTerugTeHalen() throws {
        try start(["Appel", "Banaan", "Citroen", "Druif"], ruimtes: [0, 0, 0, 1], extra: ruimeTijd); overzicht(); let voor = namen()
        let k = kaart("Banaan").frame, y = k.midY; var v = Vinger(); v.sleep(CGPoint(x: k.midX, y: y), [(CGPoint(x: k.midX - 150, y: y), 0.2)]); try v.speel()
        wacht("Wegvegen sluit") { !kaart("Banaan").exists }
        XCTAssertTrue(kaart("Appel").exists && kaart("Appel").isHittable, "je blijft in dezelfde Space"); wacht("de knop") { ongedaan.exists }; ongedaan.tap(); wacht("en ongedaan maken haalt hem terug") { namen() == voor }
    }
    @MainActor func testMeerdereTabsKiezenEnSluiten() throws {
        try start(["Appel", "Banaan", "Citroen", "Druif"], extra: ruimeTijd); overzicht(); let voor = namen()
        app.buttons["Tab actions"].tap(); app.buttons["Select Tabs"].firstMatch.tap()
        let telling = app.staticTexts["tabGrid.selected"].firstMatch; XCTAssertTrue(telling.waitForExistence(timeout: 5)); XCTAssertFalse(app.buttons["Close Appel"].exists, "tijdens het kiezen geen kruisjes")
        kaart(op: "Banaan").tap(); kaart(op: "Druif").tap(); wacht("Twee gekozen") { telling.label == "2 selected" }
        kaart(op: "Druif").tap(); wacht("Eentje weer uit") { telling.label == "1 selected" }; kaart(op: "Druif").tap(); plaat("kiezen")
        // Een tik net naast een knop doet niets, ook niet op de balk eronder.
        let naast = app.buttons["tabGrid.closeSelected"].frame; app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: naast.maxX + 20, dy: naast.midY)).tap(); XCTAssertFalse(app.descendants(matching: .any)["phone.menu.list"].exists || app.textFields["commandBar.field"].exists)
        // Vegen op een kaart sluit nu niets.
        let k = kaart(op: "Citroen").frame; var v = Vinger(); v.sleep(CGPoint(x: k.midX, y: k.midY), [(CGPoint(x: k.midX - 140, y: k.midY), 0.2)]); try v.speel(); XCTAssertEqual(kaarten.count, 4)
        tik(app.buttons["tabGrid.closeSelected"]); wacht("Die twee hoort hij te sluiten") { namen() == ["Appel", "Citroen"] }
        wacht("In één keer terug") { app.staticTexts["2 tabs closed"].exists }; ongedaan.tap(); wacht("Weer alle vier") { namen() == voor }
        app.buttons["Tab actions"].tap(); app.buttons["Select Tabs"].firstMatch.tap(); app.buttons["tabGrid.selectAll"].tap(); wacht("Alles gekozen") { telling.label == "4 selected" }
        app.buttons["tabGrid.selectAll"].tap(); wacht("Niets gekozen") { telling.label == "Select Tabs" }; app.buttons["tabGrid.selectDone"].tap()
        wacht("Terug in het gewone overzicht") { klaarknop.exists }; klaarknop.tap(); staatVoor("Appel", "Daarna")
    }
    /// Tijdens het kiezen heeft een kaart geen kruisje; dan op naam zoeken.
    @MainActor private func kaart(op naam: String) -> XCUIElement { kaarten.matching(NSPredicate(format: "label == %@", naam)).firstMatch }
    @MainActor func testVasthoudenOpPlusToontWatJePasSloot() throws {
        try start(["Appel", "Banaan", "Citroen"]); overzicht(); sluit("Citroen"); sluit("Banaan")
        let plus = app.buttons["tabGrid.new"].firstMatch; plus.press(forDuration: 1)
        let regel = app.buttons["Citroen"].firstMatch; XCTAssertTrue(regel.waitForExistence(timeout: 5)); plaat("plus"); regel.tap()
        opent("Citroen", "Na de keuze"); XCTAssertEqual(tabsknop.label, "2 tabs")
        plus_blijft_gewoon()
    }
    @MainActor private func plus_blijft_gewoon() {
        overzicht(); app.buttons["tabGrid.new"].tap(); wacht("Een gewone tik opent nog steeds een nieuwe tab") { app.textFields["commandBar.field"].exists || tabsknop.label == "3 tabs" }
    }

    // MARK: Voor later

    @MainActor func testPaginaBewarenEnLaterOpenen() throws {
        try start(["Appel", "Banaan"], extra: stilleStem)
        menu("Save for Later"); wacht("Een melding") { app.staticTexts["Saved for later"].exists }
        tabsknop.tap(); verwacht(.overzicht, "overzicht"); kaart("Banaan").tap(); staatVoor("Banaan", "Na de wissel", tot: 20)
        menu("Later"); XCTAssertTrue(later.firstMatch.waitForExistence(timeout: 5)); XCTAssertEqual(later.count, 1); XCTAssertTrue(later.firstMatch.label.contains("Appel")); plaat("later")
        later.firstMatch.tap(); opent("Appel", "Na een tik in Later")
        menu("Later"); wacht("Hij staat nu bij Opened") { later.count == 1 && app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Opened'")).firstMatch.exists }
    }
    @MainActor func testBewarenMetOngedaanMaken() throws {
        try start(["Appel"], extra: stilleStem); menu("Save for Later"); let knop = app.buttons["notice.action"].firstMatch
        XCTAssertTrue(knop.waitForExistence(timeout: 5)); knop.tap(); menu("Later"); XCTAssertTrue(app.staticTexts["Nothing saved for later"].waitForExistence(timeout: 5))
    }
    @MainActor func testLinkVasthoudenEnBewaren() throws {
        try start(["Appel"], extra: stilleStem); app.webViews.links["volgende"].firstMatch.press(forDuration: 1.2)
        let bewaar = app.buttons["Save for Later"].firstMatch; XCTAssertTrue(bewaar.waitForExistence(timeout: 8)); plaat("link"); bewaar.tap()
        wacht("Een melding") { app.staticTexts["Saved for later"].exists }; staatVoor("Appel", "Je blijft op de pagina")
        menu("Later"); XCTAssertTrue(later.firstMatch.waitForExistence(timeout: 5)); XCTAssertTrue(later.firstMatch.label.contains("volgende"), "de naam van de link: \(later.firstMatch.label)")
        later.firstMatch.tap(); opent("Vervolg", "Na een tik")
    }
    @MainActor func testKiezenBewarenEnOpruimen() throws {
        try start(["Appel", "Banaan", "Citroen"], extra: stilleStem); overzicht(); app.buttons["Tab actions"].tap(); app.buttons["Select Tabs"].firstMatch.tap()
        plaat("kiezen0"); kaart(op: "Banaan").tap(); plaat("kiezen1"); kaart(op: "Citroen").tap(); plaat("kiezen2"); wacht("Twee gekozen") { app.staticTexts["tabGrid.selected"].firstMatch.label == "2 selected" }
        tik(app.buttons["tabGrid.saveSelected"]); wacht("Bewaard en opgeruimd") { namen() == ["Appel"] }
        klaarknop.tap(); staatVoor("Appel", "Daarna"); menu("Later"); wacht("Allebei in de lijst") { later.count == 2 }
    }

    // MARK: Lezen en voorlezen

    @MainActor private var lezer: XCUIElement { app.buttons["reader.close"].firstMatch }
    @MainActor private var luister: XCUIElement { app.buttons["reader.listen"].firstMatch }
    @MainActor func testLeesweergaveAanpassen() throws {
        try start(["Artikel", "Banaan"], extra: stilleStem); menu("Reader View")
        XCTAssertTrue(lezer.waitForExistence(timeout: 8)); wacht("Het artikel zelf") { app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'min read'")).firstMatch.exists }; plaat("lezer")
        app.buttons["reader.look"].tap(); let maat = app.staticTexts["reader.size"].firstMatch; XCTAssertTrue(maat.waitForExistence(timeout: 5))
        // De keuze van een vorige keer staat er nog: eerst helemaal klein.
        let kleiner = app.buttons["reader.smaller"]; for _ in 0..<12 where kleiner.isEnabled { kleiner.tap() }; wacht("Kleiner kan niet") { maat.label == "Text size 14" && !kleiner.isEnabled }
        app.buttons["reader.larger"].tap(); app.buttons["reader.larger"].tap(); wacht("Twee stapjes groter") { maat.label == "Text size 18" }
        app.buttons["reader.theme.dark"].tap(); wacht("Donker gekozen") { app.buttons["reader.theme.dark"].isSelected }; plaat("opmaak")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap(); wacht("Het venstertje dicht") { !maat.exists }
        wacht("De pagina zelf is donker") { let f = foto(); return f.filter { $0 < 60 }.count > f.count * 6 / 10 }; plaat("donker")
        lezer.tap(); wacht("Dicht") { !lezer.exists }; staatVoor("Artikel", "Na het sluiten")
        menu("Reader View"); XCTAssertTrue(lezer.waitForExistence(timeout: 8)); app.buttons["reader.look"].tap(); wacht("Je keuze is onthouden") { maat.exists && maat.label == "Text size 18" }
    }
    @MainActor func testGeenArtikelLegtHetUit() throws {
        try start(["Appel"], extra: stilleStem); menu("Reader View"); wacht("Uitleg") { app.staticTexts["No article found"].exists }; XCTAssertFalse(lezer.exists); staatVoor("Appel", "Daarna")
    }
    @MainActor func testVoorlezenPauzerenEnStoppen() throws {
        // Het tempo van een vorige keer wordt onthouden; hier vast beginnen op gewoon.
        try start(["Artikel", "Banaan"], extra: stilleStem + ["-readerVoiceRateV343", "1"]); XCTAssertFalse(app.buttons["phone.media"].exists, "zonder geluid geen mediaknop")
        menu("Read Aloud"); wacht("Hij leest voor", tot: 12) { luister.exists && luister.label == "Pause reading" }; plaat("voorlezen")
        wacht("De mediaknop hoort erbij") { app.buttons["phone.media"].exists }
        luister.tap(); wacht("Pauze") { luister.label == "Continue reading" }; luister.tap(); wacht("Verder") { luister.label == "Pause reading" }
        app.buttons["reader.next"].tap(); app.buttons["reader.next"].tap(); app.buttons["reader.previous"].tap(); app.buttons["reader.speed"].tap(); wacht("Sneller") { app.buttons["reader.speed"].value as? String == "1.25×" }
        XCTAssertEqual(luister.label, "Pause reading", "en hij leest gewoon door")
        app.buttons["phone.media"].tap(); wacht("In het mediapaneel") { app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Reading aloud'")).firstMatch.exists }; plaat("mediapaneel")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        lezer.tap(); wacht("Sluiten stopt het voorlezen") { !lezer.exists && !app.buttons["phone.media"].exists }; staatVoor("Artikel", "Daarna")
    }
    @MainActor func testVoorlezenLooptDoorInEenAndereTabEnStoptMetSluiten() throws {
        try start(["Artikel", "Banaan"], extra: stilleStem); menu("Read Aloud"); wacht("Hij leest voor", tot: 12) { luister.exists && luister.label == "Pause reading" }
        overzicht(); kaart("Banaan").tap(); staatVoor("Banaan", "Na de wissel", tot: 20); XCTAssertTrue(app.buttons["phone.media"].exists, "voorlezen loopt door"); XCTAssertFalse(lezer.exists && lezer.isHittable, "de knoppen horen bij het artikel")
        menu("Pause Everything"); overzicht(); kaart("Artikel").tap(); wacht("Terug bij het artikel", tot: 15) { luister.exists && luister.label == "Continue reading" }
        overzicht(); sluit("Artikel"); klaarknop.tap(); staatVoor("Banaan", "Daarna", tot: 20); wacht("Tab dicht = stil") { !app.buttons["phone.media"].exists }
    }
    @MainActor func testAnderePaginaSluitDeLezer() throws {
        try start(["Artikel"], extra: stilleStem); menu("Read Aloud"); wacht("Hij leest voor", tot: 12) { luister.exists && luister.label == "Pause reading" }
        // De pagina staat er twee keer (het artikel ligt eroverheen); tik op de link die je ziet.
        guard let link = app.webViews.links.matching(identifier: "verder").allElementsBoundByIndex.first(where: \.isHittable) else { return XCTFail("de link hoort in het artikel te staan") }
        link.tap(); opent("Vervolg", "Na een link in het artikel"); wacht("De knoppen horen weg te zijn") { !lezer.exists && !app.buttons["phone.media"].exists }
        menu("Reader View"); wacht("en hier is geen artikel") { app.staticTexts["No article found"].exists }
    }
}
#endif
