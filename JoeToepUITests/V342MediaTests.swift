import XCTest
#if os(iOS)
import UIKit

// V34.2 — afspelen op de iPhone: loopt een video door als hij hoort door te lopen, en blijft hij stil als hij stil hoort te zijn?
// Twee soorten pagina's:
//  • een gewone website met een video (`Film…` uit de Proefserver). Die pagina meldt zelf aan de testserver hoe het met haar video
//    staat, dus een test weet het ook als de tab verborgen, op de achtergrond of gesloten is;
//  • de ingebouwde proefspeler, die JoeToep behandelt als een YouTube-video (volledig scherm bij draaien, minispeler, mediapaneel).
// Alle video's zijn stil.

final class V342MediaTests: V341Robot {

    // MARK: - Gewone website

    /// Speelt hij echt? De tijd moet na dit moment verder lopen.
    @MainActor private func speelt(_ naam: String, _ na: String, tot: TimeInterval = 6, file: StaticString = #filePath, line: UInt = #line) {
        let toen = server.film(naam).last?.klok ?? 0, tijd = server.film(naam).last?.tijd ?? 0
        wacht("\(na) hoort \(naam) te spelen (laatst gemeld: \(stand(naam)))", tot: tot, file: file, line: line) {
            guard let nu = server.film(naam).last else { return false }
            return nu.speelt && nu.klok > toen && nu.tijd != tijd
        }
    }
    /// Staat hij echt stil? Ook een tel later nog.
    @MainActor private func stil(_ naam: String, _ na: String, file: StaticString = #filePath, line: UInt = #line) {
        var vorige = -1.0, sinds = Date()
        wacht("\(na) hoort \(naam) stil te staan (laatst gemeld: \(stand(naam)))", tot: 6, file: file, line: line) {
            let tijd = server.film(naam).last?.tijd ?? 0
            if tijd != vorige { vorige = tijd; sinds = Date() }
            return Date().timeIntervalSince(sinds) > 1.3
        }
    }
    @MainActor private func stand(_ naam: String) -> String { server.film(naam).last.map { "\($0.speelt ? "speelt" : "stil") op \($0.tijd)" } ?? "niets" }
    @MainActor private func knop(_ naam: String) -> XCUIElement { app.webViews.buttons[naam].firstMatch }
    @MainActor private func startFilm(_ naam: String, file: StaticString = #filePath, line: UInt = #line) { knop("Speel").tap(); speelt(naam, "Na een tik op Speel", tot: naFilm, file: file, line: line) }
    /// Zo lang mag de volgende pagina na een film op zich laten wachten. JoeToep vraagt hem binnen een tiende tel op, maar op de virtuele Mac
    /// van GitHub (geen echt geluid of beeld) loopt WebKits grafische proces soms vast door de film ("became unresponsive, terminating it").
    /// Tot WebKit dat herstart heeft, tekent geen enkele pagina; dat duurde daar zeven tellen en langer.
    private let naFilm: TimeInterval = 30
    /// Hoe lang de film sinds `klok` langer stilstond dan de wandelklok: een gat in beeld én geluid.
    private func gat(_ naam: String, sinds klok: Double) -> Double {
        let deel = server.film(naam).filter { $0.klok >= klok }
        return zip(deel, deel.dropFirst()).map { ($1.klok - $0.klok) - ($1.tijd - $0.tijd) }.max() ?? .infinity
    }
    @MainActor private func opzij(_ dx: CGFloat) throws {
        let pil = midden(adres); var vinger = Vinger()
        vinger.sleep(CGPoint(x: pil.x - dx / 2, y: pil.y), [(CGPoint(x: pil.x + dx / 2, y: pil.y), 0.15)]); try vinger.speel()
    }
    /// ✕ op een kaart, pas als de kaart stilligt (tijdens de vlucht naar het overzicht ligt ✕ nog ergens anders).
    @MainActor private func sluitKaart(_ naam: String, file: StaticString = #filePath, line: UInt = #line) {
        let kruis = app.buttons["Close " + naam].firstMatch; var vorige = CGRect.null
        wacht("De kaart van \(naam) hoort stil te liggen", file: file, line: line) {
            guard kruis.exists, kruis.isHittable else { return false }
            let nu = kruis.frame; defer { vorige = nu }; return nu == vorige
        }
        kruis.tap()
    }
    /// Het verloop van de laatste meldingen, voor in een foutmelding.
    private func verloop(_ naam: String) -> String {
        let lijst = server.film(naam), eerste = lijst.first?.klok ?? 0
        return "\(server.geladen(naam))x geladen; " + lijst.suffix(14).map { String(format: "%.1fs:%@%.2f(%@)", $0.klok - eerste, $0.speelt ? "▶" : "❚❚", $0.tijd, $0.wat) }.joined(separator: " ")
    }
    @MainActor private func evenWeg(_ seconden: TimeInterval) {
        XCUIDevice.shared.press(.home)
        _ = app.wait(for: .runningBackground, timeout: 5)
        RunLoop.current.run(until: Date().addingTimeInterval(seconden))
        app.activate(); XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }

    /// Het overzicht laat de pagina krimpen en hangt een levend spiegelbeeld neer; de video mag daar niets van merken.
    @MainActor func testFilmLooptDoorTerwijlHetOverzichtOpenEnDichtGaat() throws {
        try start(["FilmA", "Appel"]); startFilm("FilmA")
        let begin = Date().timeIntervalSince1970
        for ronde in 1...4 {
            try omhoog(90, in: 0.09); verwacht(.overzicht, "Ronde \(ronde): na omhoog vegen")
            speelt("FilmA", "Ronde \(ronde): met het overzicht open")
            klaarknop.tap(); staatVoor("FilmA", "Ronde \(ronde): na Done")
        }
        speelt("FilmA", "Na vier keer open en dicht")
        XCTAssertLessThan(gat("FilmA", sinds: begin), 0.35, "de film hoort zonder gat door te lopen")
    }
    /// Eén video tegelijk, en een video die stil staat blijft stil tot jij hem weer start.
    /// Of film A bij het wisselen zelf al stopt of doorspeelt, laat deze test open; zodra film B speelt, hoort A stil te zijn.
    @MainActor func testWisselenTussenTweeFilms() throws {
        try start(["FilmA", "FilmB"]); startFilm("FilmA")
        try opzij(-150); staatVoor("FilmB", "Na opzij vegen", tot: naFilm)
        startFilm("FilmB"); stil("FilmA", "Terwijl de andere film speelt")
        try opzij(150); staatVoor("FilmA", "Na terugvegen")
        stil("FilmB", "Na terugvegen"); stil("FilmA", "Na terugvegen")
        startFilm("FilmA")
    }
    @MainActor func testEenTabSluitenStoptDeFilm() throws {
        try start(["FilmA", "FilmB", "Appel"]); startFilm("FilmA")
        try openOverzicht(); sluitKaart("FilmA")
        stil("FilmA", "Na het sluiten van de tab in het overzicht")
        if klaarknop.exists { klaarknop.tap() }
        rust("Na het sluiten")
        wacht("Er horen twee tabs over te zijn") { tabsknop.label == "2 tabs" }
        stil("FilmA", "Terug op de pagina")
    }
    /// De laatste tab dichtdoen maakt een lege tab; de film moet dan ook weg zijn.
    @MainActor func testDeLaatsteTabSluitenStoptDeFilm() throws {
        try start(["FilmA"]); startFilm("FilmA")
        try openOverzicht(); sluitKaart("FilmA")
        stil("FilmA", "Na het sluiten van de laatste tab")
    }
    /// V34.2.1: zonder (of met traag) internet blijft de oude pagina staan tot de startpagina er is; de film hoort dan toch meteen stil te zijn.
    @MainActor private func laatsteTabWeg(_ hoe: () throws -> Void) throws {
        try start(["FilmA"], extra: ["-testHomeV3421", "http://192.0.2.1/"])   // dit adres bestaat nergens en antwoordt nooit
        startFilm("FilmA"); try hoe()
        stil("FilmA", "Terwijl de startpagina op zich laat wachten")
    }
    @MainActor func testDeLaatsteTabSluitenZonderInternetStoptDeFilm() throws { try laatsteTabWeg { try openOverzicht(); sluitKaart("FilmA") } }
    @MainActor func testTerugUitDeLaatsteTabZonderInternetStoptDeFilm() throws { try laatsteTabWeg { try XCTUnwrap(app.buttons.matching(NSPredicate(format: "label == %@", "Back")).allElementsBoundByIndex.first { $0.isHittable }).tap() } }
    @MainActor func testPauzeBlijftPauze() throws {
        try start(["FilmA", "Appel"], extra: ["-portraitLockForRotationV15", "NO"]); startFilm("FilmA")
        wacht("De film hoort een eind op weg te zijn", tot: 15) { (server.film("FilmA").last?.tijd ?? 0) > 3 }
        knop("Stop").tap(); stil("FilmA", "Na Stop")
        let tijd = server.film("FilmA").last!.tijd
        func nogSteeds(_ na: String, line: UInt = #line) {
            stil("FilmA", na, line: line)
            XCTAssertEqual(server.film("FilmA").last!.tijd, tijd, accuracy: 0.3, "\(na): hij hoort op dezelfde plek te staan. Verloop: \(verloop("FilmA"))", line: line)
        }
        try openOverzicht(); klaarknop.tap(); staatVoor("FilmA", "Na Done"); nogSteeds("Na het overzicht")
        try opzij(-150); staatVoor("Appel", "Na opzij vegen", tot: naFilm); try opzij(150); staatVoor("FilmA", "Na terugvegen", tot: naFilm); nogSteeds("Na een tabwissel")
        XCUIDevice.shared.orientation = .landscapeLeft; wacht("Het scherm hoort te draaien") { app.frame.width > app.frame.height }
        XCUIDevice.shared.orientation = .portrait; wacht("Het scherm hoort terug te draaien") { app.frame.width < app.frame.height }
        nogSteeds("Na draaien")
        evenWeg(2); nogSteeds("Na terugkeer in de app")
    }
    @MainActor func testFilmSpeeltNaTerugkeerInDeApp() throws {
        try start(["FilmA", "Appel"]); startFilm("FilmA")
        evenWeg(3)
        staatVoor("FilmA", "Na terugkeer in de app")
        speelt("FilmA", "Na terugkeer in de app")
    }
    @MainActor func testAfgelopenFilmBegintNietOpnieuw() throws {
        try start(["FilmA", "Appel"])
        // V34.4: Appel eerst laden. Op de Mac van GitHub kwam een verse pagina vlak na een afgelopen film pas na 28 tellen of later (zie `naFilm`);
        // deze test gaat over de film. Een verse pagina laden na een film toetsen `testWisselenTussenTweeFilms` en `testPauzeBlijftPauze`.
        try opzij(-150); staatVoor("Appel", "Vooraf", tot: naFilm); try opzij(150); staatVoor("FilmA", "Vooraf terug", tot: naFilm)
        startFilm("FilmA"); knop("Eind").tap()
        wacht("De film hoort af te lopen", tot: 15) { server.film("FilmA").last?.klaar == true }
        try openOverzicht(); klaarknop.tap(); staatVoor("FilmA", "Na Done"); stil("FilmA", "Na het overzicht")
        try opzij(-150); staatVoor("Appel", "Na opzij vegen", tot: naFilm); try opzij(150); staatVoor("FilmA", "Na terugvegen", tot: naFilm)
        evenWeg(2); stil("FilmA", "Na alles")
        XCTAssertTrue(server.film("FilmA").last!.klaar, "de film hoort afgelopen te blijven")
        startFilm("FilmA")
    }
    /// De slaaptimer hoort alles te stoppen wat geluid maakt, ook een video op een gewone website.
    @MainActor func testSlaaptimerStoptEenFilmOpEenGewoneWebsite() throws {
        try start(["FilmA", "Appel"], extra: ["-sleepMinuteV342", "0.3"]); startFilm("FilmA")
        adres.tap()
        let veld = app.textFields["commandBar.field"].firstMatch
        XCTAssertTrue(veld.waitForExistence(timeout: 5)); veld.typeText("sleep timer")
        let rij = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Sleep Timer (30 min)'")).firstMatch
        XCTAssertTrue(rij.waitForExistence(timeout: 5), "de opdracht hoort in de zoekbalk te staan"); rij.tap()
        speelt("FilmA", "Vlak na het zetten van de slaaptimer")
        wacht("De slaaptimer (9 tellen) hoort de film te stoppen; \(stand("FilmA"))", tot: 20) { server.film("FilmA").last?.speelt == false }
        stil("FilmA", "Na de slaaptimer")
    }
    @MainActor func testKapotteFilmHoudtNietsTegen() throws {
        try start(["FilmKapot", "FilmB"])
        wacht("De pagina hoort te melden dat de film niet laadt") { server.film("FilmKapot").last?.kapot == true }
        knop("Speel").tap()
        reageert("FilmKapot", "Na Speel op een kapotte film")
        try opzij(-150); staatVoor("FilmB", "Na opzij vegen", tot: naFilm); startFilm("FilmB")
    }

    // MARK: - Ingebouwde proefspeler (gedraagt zich als YouTube)

    /// `fs=1 pip=0 play=1`: wat JoeToep zelf denkt dat de zichtbare tab doet.
    /// De stand van de tab die je ziet. Een verborgen tab ligt een stukje opzij; de robot ziet hem ook (VoiceOver niet).
    @MainActor private var proef: String {
        let alle = app.staticTexts.matching(identifier: "debug.state").allElementsBoundByIndex, rand = app.frame.width
        if alle.count < 2 { return alle.first?.label ?? "-" }
        return alle.map { ($0.label, abs($0.frame.maxX - rand)) }.min { $0.1 < $1.1 }?.0 ?? "-"
    }
    @MainActor private var staand: Bool { app.frame.width < app.frame.height }
    @MainActor private var minispeler: XCUIElement { app.descendants(matching: .any)["phone.miniPlayer"].firstMatch }
    @MainActor private func draai(_ stand: UIDeviceOrientation, wacht seconden: TimeInterval = 0) {
        XCUIDevice.shared.orientation = stand
        if seconden > 0 { RunLoop.current.run(until: Date().addingTimeInterval(seconden)) }
    }
    @MainActor private func startProefspeler(tabs: Int = 1, extra: [String] = [], file: StaticString = #filePath, line: UInt = #line) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Alleen voor de iPhone")
        continueAfterFailure = false; executionTimeAllowance = 180
        addTeardownBlock { await MainActor.run { XCUIDevice.shared.orientation = .portrait } }
        XCUIDevice.shared.orientation = .portrait
        struct Tab: Encodable { let id = UUID(); let url: URL; let title: String }
        struct Tabs: Encodable { let tabs: [Tab]; let selectedID: UUID }
        let lijst = (1...tabs).map { Tab(url: URL(string: "https://voorbeeld\($0).test/")!, title: "Proef \($0)") }
        let opslag = try JSONEncoder().encode(Tabs(tabs: lijst, selectedID: lijst[0].id)).base64EncodedString()
        app.launchArguments = ["--uitesting", "--skip-onboarding", "-phoneSimpleBarV29", "YES", "-phoneMediaStripV29", "NO",
                               "-powerAnimationsOffV27", "NO", "-browserTabsV10", "<data>\(opslag)</data>"] + extra
        app.launch(); nogEensAlsDatMoet(tabs)
        let speel = app.webViews.buttons["Play test video"].firstMatch
        XCTAssertTrue(speel.waitForExistence(timeout: 25), "de proefspeler hoort te laden", file: file, line: line); speel.tap()
        let eind = Date().addingTimeInterval(10)
        while !proef.contains("play=1"), Date() < eind { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        if !proef.contains("play=1") {
            plaat("speelt niet"); XCTFail("De proefvideo hoort te spelen; het was \(proef). Logboek: \(app.staticTexts["debug.lifecycle"].firstMatch.label)", file: file, line: line)
        }
    }
    /// Een toestand die een tel lang niet meer verandert.
    /// V34.3.1: op GitHub duurde één blik soms 11 tot 41 tellen (hier 0,2). De tijd was dan op voordat het natellen kon beginnen, al klopte de stand.
    /// Staat hij goed, dan tellen we dus altijd af; verandert hij daarna nog, dan is het alsnog fout.
    @MainActor private func blijft(_ doel: String, _ na: String, tot: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) {
        var sinds: Date?
        let eind = Date().addingTimeInterval(tot)
        repeat {
            if proef == doel { if sinds == nil { sinds = Date() }; if Date().timeIntervalSince(sinds!) > 1.2 { return } } else { sinds = nil }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        } while Date() < eind || sinds != nil
        XCTFail("\(na) hoort het \(doel) te zijn en te blijven, het was \(proef). Logboek: \(app.staticTexts["debug.lifecycle"].firstMatch.label)", file: file, line: line)
    }

    /// V34.4: kantelen en op elk moment van de overgang weer rechtop: je blijft nooit in volledig scherm hangen.
    @MainActor func testMeteenTerugdraaienBlijftNooitHangen() throws {
        try startProefspeler()
        for tel in [0.05, 0.2, 0.35, 0.5, 0.65, 0.8, 1.0] {
            draai(.landscapeLeft, wacht: tel); draai(.portrait)
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            blijft("fs=0 pip=0 play=1", "Na \(tel) tel liggend en weer rechtop")
            XCTAssertTrue(staand, "na \(tel) tel hoort de app rechtop te staan")
        }
    }
    /// Tien keer heen en weer, soms midden in de overgang: daarna klopt de stand, speelt de video en staat het scherm goed.
    @MainActor func testTienKeerDraaienOokMiddenInDeOvergang() throws {
        try startProefspeler()
        for keer in 1...10 {
            draai(keer.isMultiple(of: 2) ? .landscapeLeft : .landscapeRight, wacht: [0.15, 0.4, 0.9][keer % 3])
            draai(.portrait, wacht: [0.3, 0.12, 0.7][keer % 3])
        }
        blijft("fs=0 pip=0 play=1", "Na tien keer draaien, rechtop")
        XCTAssertTrue(staand, "de app hoort weer rechtop te staan")
        draai(.landscapeLeft); blijft("fs=1 pip=0 play=1", "Daarna liggend")
        draai(.portrait); blijft("fs=0 pip=0 play=1", "Daarna weer rechtop")
    }
    /// Volledig scherm met de knop, en omlaag vegen om te sluiten.
    @MainActor func testVolledigSchermMetDeKnopEnOmlaagVegen() throws {
        try startProefspeler()
        for keer in 1...4 {
            app.webViews.buttons["Fullscreen test video"].firstMatch.tap()
            blijft("fs=1 pip=0 play=1", "Keer \(keer): na de knop")
            let scherm = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            scherm.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).press(forDuration: 0.02, thenDragTo: scherm.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)), withVelocity: .fast, thenHoldForDuration: 0)
            blijft("fs=0 pip=0 play=1", "Keer \(keer): na omlaag vegen")
            XCTAssertTrue(staand, "keer \(keer): de app hoort weer rechtop te staan")
        }
    }
    @MainActor func testGepauzeerdBlijftGepauzeerdBijDraaien() throws {
        try startProefspeler()
        app.webViews.buttons["Pause test video"].firstMatch.tap(); blijft("fs=0 pip=0 play=0", "Na pauze")
        draai(.landscapeLeft, wacht: 1.5); draai(.portrait, wacht: 1)
        blijft("fs=0 pip=0 play=0", "Na liggend en weer rechtop")
        evenWeg(2); blijft("fs=0 pip=0 play=0", "Na terugkeer in de app")
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); klaarknop.tap(); blijft("fs=0 pip=0 play=0", "Na het overzicht")
    }
    /// Zonder beeld-in-beeld (de simulator heeft dat niet) speelt een video bij een tabwissel door in de minispeler.
    @MainActor func testMinispelerMetOverzichtEnOpzijVegen() throws {
        try startProefspeler(tabs: 2)
        try opzij(-150)
        wacht("De minispeler hoort te verschijnen", tot: 12) { minispeler.exists && minispeler.buttons["Pause"].exists }
        // Eenmaal in beeld blijft hij staan. (Hij verscheen, verdwijnt terwijl beeld-in-beeld start, en kwam na vijf seconden terug.)
        let tot = Date().addingTimeInterval(4)
        while Date() < tot { XCTAssertTrue(minispeler.exists, "de minispeler verdween weer"); RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        tabsknop.tap(); verwacht(.overzicht, "Met de minispeler"); klaarknop.tap(); rust("Na Done")
        wacht("Na het overzicht hoort hij nog te spelen") { minispeler.exists && minispeler.buttons["Pause"].exists }
        try opzij(150)
        blijft("fs=0 pip=0 play=1", "Terug op de tab met de video")
        XCTAssertFalse(minispeler.exists, "de tab die je ziet heeft zijn eigen speler")
        try opzij(-150)
        wacht("De minispeler hoort terug te komen", tot: 12) { minispeler.buttons["Pause"].exists }
        minispeler.buttons["Pause"].tap()
        try opzij(150); blijft("fs=0 pip=0 play=0", "Na pauze in de minispeler en terug naar de tab")
    }
}
#endif
