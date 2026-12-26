import XCTest
#if os(iOS)
import UIKit

/// V34.2 — tabs en bediening op de iPhone, met opzet lastig: onderbroken gebaren, het overzicht met bijzondere tabs, de laadbalk en de zoekbalk.
final class V342PhoneTests: V341Robot {
    /// Langzame animaties, zodat een test ook echt midden in een vlucht kan ingrijpen (een bestaande instelling).
    private let rustigAan = ["-animationSpeedV16", "0.5"]
    @MainActor private func even(_ seconden: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconden)) }

    /// Boven in de zoekbalk, waar niets staat: zo sluit je hem op de iPhone.
    @MainActor private func leegTik() { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap() }

    // MARK: Onderbroken gebaren

    /// De pagina uit de lucht vangen (Done en meteen weer omhoog vegen) hoort er tijdens het slepen net zo uit te zien als gewoon slepen.
    @MainActor func testGevangenPaginaSleeptNetAlsAnders() throws {
        try start(["Appel", "Banaan"], extra: rustigAan)
        try gevangenSlepen("pagina")
    }
    @MainActor func testGevangenNieuweTabSleeptNetAlsAnders() throws {
        try start(["Appel", "Banaan"], extra: rustigAan + Self.nieuweTabMeteen)
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop")
        app.buttons["tabGrid.new"].tap(); wacht("De nieuwe-tab-pagina hoort te openen") { scherm() == .pagina && tabsknop.label == "3 tabs" }
        try gevangenSlepen("nieuw")
    }
    @MainActor private func gevangenSlepen(_ naam: String, file: StaticString = #filePath, line: UInt = #line) throws {
        _ = rustigeFoto(tot: 45)   // de nieuwe tab laadt nog; op GitHub duurt dat soms lang
        let pil = midden(adres), boven = CGPoint(x: pil.x, y: pil.y - 260)
        var gewoon: [UInt8] = []
        func sleep(_ doe: () -> Void) throws {
            var v = Vinger(); v.sleep(pil, [(boven, 0.2), (boven, 3), (pil, 0.3), (pil, 0.2)])
            try v.speel { even(1.2); doe() }
        }
        try sleep { gewoon = foto(); plaat(naam + "-gewoon") }
        verwacht(.pagina, "Na slepen en teruggaan", file: file, line: line)
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop", file: file, line: line); _ = rustigeFoto()
        var tik = Vinger(); tik.tik(midden(klaarknop)); try tik.speel()
        try sleep { plaat(naam + "-gevangen"); zelfdeBeeld(gewoon, "De pagina uit de lucht gevangen", file: file, line: line) }
        verwacht(.pagina, "Na vangen en teruggaan", file: file, line: line)
    }
    /// De balk verbergt zichzelf terwijl je vinger de pagina nog vasthoudt: de pagina hoort terug te gaan, niet verkleind te blijven hangen.
    @MainActor func testBalkVerdwijntTijdensOmhoogVegen() throws { try balkVerdwijnt(CGVector(dx: 0, dy: -260)) }
    @MainActor func testBalkVerdwijntTijdensOpzijVegen() throws { try balkVerdwijnt(CGVector(dx: -110, dy: 0)) }
    @MainActor private func balkVerdwijnt(_ kant: CGVector, file: StaticString = #filePath, line: UInt = #line) throws {
        try start(["Appel", "Banaan"], extra: ["-autoHideModeV20", "always", "-autoHideDelayV20", "4"], balkBlijft: false)
        wacht("De balk hoort zich te verbergen", tot: 15, file: file, line: line) { !tabsknop.exists }
        // De kop bestaat al terwijl het donkere vlak van het laden er nog overheen ligt.
        wacht("De pagina hoort zichtbaar te zijn", tot: 5, file: file, line: line) { let f = foto(); return f.filter { $0 > 40 }.count > f.count / 2 }
        let zonder = rustigeFoto(); plaat("zonder balk")
        balkTerug(file: file, line: line)
        let pil = midden(adres), daar = CGPoint(x: pil.x + kant.dx, y: pil.y + kant.dy)
        var v = Vinger(); v.sleep(pil, [(daar, 0.3), (daar, 5)])
        try v.speel { even(2); plaat("vast") }
        plaat("los")
        XCTAssertFalse(tabsknop.exists, "de balk hoort intussen verborgen te zijn", file: file, line: line)
        zelfdeBeeld(zonder, "Na loslaten met verborgen balk", file: file, line: line)
        balkTerug(file: file, line: line)
        adres.tap()
        XCTAssertTrue(app.textFields["commandBar.field"].waitForExistence(timeout: 5), "een tik op het adres hoort daarna gewoon te werken", file: file, line: line)
    }
    @MainActor private func balkTerug(file: StaticString, line: UInt) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: app.frame.maxY - 42)).tap()   // de strook onderin
        wacht("De balk hoort terug te komen", file: file, line: line) { tabsknop.exists && tabsknop.isHittable }
    }
    /// Een widget of opdracht opent de zoekbalk terwijl je de pagina vasthebt; daarna hoort alles weer gewoon te zijn.
    @MainActor func testZoekbalkOpentTijdensOmhoogVegen() throws { try zoekbalkOpent(CGVector(dx: 0, dy: -260)) }
    @MainActor func testZoekbalkOpentTijdensOpzijVegen() throws { try zoekbalkOpent(CGVector(dx: -110, dy: 0)) }
    @MainActor private func zoekbalkOpent(_ kant: CGVector, file: StaticString = #filePath, line: UInt = #line) throws {
        try start(["Appel", "Banaan"])
        let voor = rustigeFoto(), pil = midden(adres), daar = CGPoint(x: pil.x + kant.dx, y: pil.y + kant.dy)
        var v = Vinger(); v.sleep(pil, [(daar, 0.3), (daar, 3)])
        try v.speel { even(0.6); XCUIDevice.shared.system.open(URL(string: "joetoep://search")!); even(1); plaat("zoekbalk") }
        let veld = app.textFields["commandBar.field"]
        XCTAssertTrue(veld.waitForExistence(timeout: 5), "de zoekbalk hoort te openen", file: file, line: line)
        leegTik()
        staatVoor("Appel", "Na het sluiten van de zoekbalk", file: file, line: line); plaat("na")
        zelfdeBeeld(voor, "Na het sluiten van de zoekbalk", file: file, line: line)
        adres.tap()
        XCTAssertTrue(veld.waitForExistence(timeout: 5), "een tik op het adres hoort daarna gewoon te werken", file: file, line: line)
    }

    /// Een heel korte, snelle veeg omhoog opent het overzicht altijd, ook als de app net druk is met de vorige overgang.
    /// (Hij veerde soms terug: de app dacht dat je je vinger had stilgehouden.)
    @MainActor func testKorteSnelleVeegOpentAltijd() throws {
        try start(["Appel", "Banaan", "Citroen"])
        for keer in 1...12 {
            try omhoog(66, in: keer.isMultiple(of: 2) ? 0.05 : 0.07); even(0.7)
            XCTAssertEqual(scherm(), .overzicht, "keer \(keer): de veeg veerde terug")
            klaarknop.tap(); verwacht(.pagina, "Keer \(keer): na Done")
        }
    }

    // MARK: Het overzicht met bijzondere tabs

    /// De nieuwe-tab-pagina past in de breedte op het scherm: niets valt links of rechts weg.
    @MainActor func testNieuweTabPaginaPastOpHetScherm() throws {
        try start(["Appel"], extra: Self.nieuweTabMeteen)
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); app.buttons["tabGrid.new"].tap()
        let veld = app.textFields["newTab.search"].firstMatch, knop = app.buttons["Customise new tab page"].firstMatch
        XCTAssertTrue(veld.waitForExistence(timeout: 5)); _ = rustigeFoto(); plaat("nieuwe tab")
        for deel in [veld, knop, app.buttons["Subscriptions"].firstMatch, app.buttons["Home"].firstMatch] {
            XCTAssertTrue(deel.exists && deel.frame.minX >= 8 && deel.frame.maxX <= app.frame.width - 8, "\(deel) valt buiten beeld: \(deel.frame)")
        }
    }
    /// "+" opent meteen de nieuwe-tab-pagina (instelling), zonder toetsenbord.
    private static let nieuweTabMeteen = ["-commandBarNewTabV21", "<false/>", "-newTabLayoutV20", "<data>\(Data(#"{"focusSearch":false}"#.utf8).base64EncodedString())</data>"]
    /// Eén tab: open en dicht, en opzij vegen wisselt nergens naartoe. Alles blijft precies staan.
    @MainActor func testOverzichtMetEenTab() throws {
        try start(["Appel"])
        let voor = rustigeFoto()
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); _ = rustigeFoto(); plaat("een-tab")
        XCTAssertEqual(kaarten.count, 1)
        klaarknop.tap(); staatVoor("Appel", "Na Done"); zelfdeBeeld(voor, "Na Done")
        try opzij(-150); staatVoor("Appel", "Na opzij vegen met één tab"); zelfdeBeeld(voor, "Na opzij vegen met één tab")
    }
    /// Een privétab laat in het overzicht nooit zien wat erop staat, ook niet na de vlucht heen en terug.
    @MainActor func testPrivetabInHetOverzicht() throws {
        try start(["Appel"])
        kiesInMenu("New Private Tab"); wacht("De privétab hoort te openen") { tabsknop.exists && tabsknop.label == "2 tabs" }
        ga(naar: "Banaan"); let voor = rustigeFoto(); plaat("prive-pagina")
        for ronde in 1...2 {
            tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); let kaal = rustigeFoto(); plaat("prive-overzicht-\(ronde)")
            if ronde == 2 { zelfdeBeeld(kaal, "Het overzicht") }
            klaarknop.tap(); staatVoor("Banaan", "Na Done"); zelfdeBeeld(voor, "Na Done")
        }
    }
    /// Vastgezette tabs staan in elke Space; de tab van een andere Space niet. Van Space wisselen in het overzicht en klaar.
    @MainActor func testSpacesEnVastgezetteTabs() throws {
        try start(["Vast", "Appel", "Banaan", "Citroen"], gekozen: 1, vast: [0], ruimtes: [0, 0, 1, 1])
        XCTAssertEqual(tabsknop.label, "2 tabs")
        let appel = rustigeFoto()
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); _ = rustigeFoto(); plaat("thuis")
        app.buttons["Werk"].firstMatch.tap(); wacht("De kaarten van de andere Space horen er te staan") { kaart("Banaan").exists && !kaart("Appel").exists }
        _ = rustigeFoto(); plaat("werk")
        XCTAssertTrue(kaart("Vast").exists && kaart("Citroen").exists)
        kaart("Citroen").tap(); staatVoor("Citroen", "Na een kaart in de andere Space"); XCTAssertEqual(tabsknop.label, "3 tabs")
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); kaart("Vast").tap(); staatVoor("Vast", "Na de vastgezette kaart"); let vast = rustigeFoto()
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); app.buttons["Thuis"].firstMatch.tap()
        wacht("De kaarten van Thuis horen er te staan") { kaart("Appel").exists && !kaart("Banaan").exists }
        klaarknop.tap(); staatVoor("Appel", "Terug in Thuis"); zelfdeBeeld(appel, "Terug in Thuis"); XCTAssertEqual(tabsknop.label, "2 tabs")
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); kaart("Vast").tap(); staatVoor("Vast", "De vastgezette tab vanuit Thuis"); zelfdeBeeld(vast, "De vastgezette tab vanuit Thuis")
    }
    /// Meteen op Done terwijl de volgende Space nog binnenschuift.
    @MainActor func testKlaarTijdensHetWisselenVanSpace() throws {
        try start(["Appel", "Banaan"], ruimtes: [0, 1], extra: rustigAan)
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); _ = rustigeFoto()
        let klaar = midden(klaarknop), werk = midden(app.buttons["Werk"].firstMatch), thuis = midden(app.buttons["Thuis"].firstMatch)
        try tikken([werk, klaar]); staatVoor("Banaan", "Done tijdens het wisselen van Space"); let banaan = rustigeFoto(); plaat("banaan")
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); _ = rustigeFoto()
        try tikken([thuis, klaar]); staatVoor("Appel", "Done tijdens het terugwisselen")
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); _ = rustigeFoto()
        app.buttons["Werk"].firstMatch.tap(); _ = rustigeFoto(); klaarknop.tap(); staatVoor("Banaan", "Rustig naar Werk"); zelfdeBeeld(banaan, "Rustig naar Werk")
    }
    /// Veel tabs: het overzicht begint bij de gekozen kaart, en Done werkt ook als die uit beeld is gescrold.
    @MainActor func testVeelTabsEnDeKaartUitBeeld() throws {
        let namen = (1...14).map { "Tab\($0)" }
        try start(namen, gekozen: 13)
        let voor = rustigeFoto()
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); _ = rustigeFoto(); plaat("veel-open")
        XCTAssertTrue(kaart("Tab14").isHittable, "de gekozen kaart hoort in beeld te zijn")
        for _ in 0..<4 { app.swipeDown(velocity: .fast) }
        _ = rustigeFoto(); plaat("veel-boven")
        XCTAssertFalse(kaart("Tab14").exists && kaart("Tab14").isHittable, "de gekozen kaart hoort nu uit beeld te zijn")
        klaarknop.tap(); staatVoor("Tab14", "Na Done met de kaart uit beeld"); zelfdeBeeld(voor, "Na Done met de kaart uit beeld")
        try omhoog(90, in: 0.09); verwacht(.overzicht, "Na een veeg omhoog"); _ = rustigeFoto()
        XCTAssertTrue(kaart("Tab14").isHittable, "de gekozen kaart hoort weer in beeld te zijn")
        for _ in 0..<4 { app.swipeDown(velocity: .fast) }
        kaart("Tab1").tap(); staatVoor("Tab1", "Na de eerste kaart"); XCTAssertEqual(tabsknop.label, "14 tabs")
    }
    /// Een tab die uitlegt waarom er geen pagina is, vliegt net zo goed heen en terug.
    @MainActor func testOverzichtMetEenTabDieUitlegGeeft() throws {
        try start(["Appel"])
        linkVanBuiten(URL(string: "https://www.youtube.com/shorts/abcdefghijk")!)
        let actie = app.buttons["page.problem.action"]
        wacht("De uitleg hoort er te staan") { actie.exists && actie.isHittable }
        let voor = rustigeFoto(); plaat("uitleg")
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); _ = rustigeFoto(); plaat("uitleg-overzicht"); klaarknop.tap()
        wacht("De uitleg hoort er weer te staan") { actie.exists && actie.isHittable && scherm() == .pagina }; zelfdeBeeld(voor, "Na Done")
        try omhoog(90, in: 0.09); verwacht(.overzicht, "Na een veeg omhoog"); kaart("Appel").tap(); staatVoor("Appel", "Na de andere kaart")
    }
    /// Tab sluiten en in dezelfde adem Done: de buurtab staat er, het aantal klopt en er blijft niets hangen.
    @MainActor func testKaartSluitenEnMeteenKlaar() throws {
        try start(["Appel", "Banaan", "Citroen"], gekozen: 1, extra: rustigAan)
        try opzij(-150); staatVoor("Citroen", "Na opzij vegen"); let citroen = rustigeFoto()
        try opzij(150); staatVoor("Banaan", "Na opzij vegen")
        tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop"); _ = rustigeFoto()
        try tikken([midden(app.buttons["Close Banaan"].firstMatch), midden(klaarknop)])
        staatVoor("Citroen", "Na sluiten en meteen Done"); XCTAssertEqual(tabsknop.label, "2 tabs"); zelfdeBeeld(citroen, "Na sluiten en meteen Done")
    }

    // MARK: Hulp

    @MainActor func opzij(_ dx: CGFloat, in duur: TimeInterval = 0.15) throws {
        let pil = midden(adres)
        var v = Vinger(); v.sleep(CGPoint(x: pil.x - dx / 2, y: pil.y), [(CGPoint(x: pil.x + dx / 2, y: pil.y), duur)]); try v.speel()
    }
    /// Tikken zo snel achter elkaar als het kan, zonder te wachten tot iets klaar is.
    @MainActor func tikken(_ punten: [CGPoint]) throws { for punt in punten { var v = Vinger(); v.tik(punt); try v.speel() } }
    /// Via de zoekbalk naar een pagina van de proefserver in deze tab.
    @MainActor func ga(naar naam: String, file: StaticString = #filePath, line: UInt = #line) {
        adres.tap()
        let veld = app.textFields["commandBar.field"]
        XCTAssertTrue(veld.waitForExistence(timeout: 5), "de zoekbalk hoort te openen", file: file, line: line)
        veld.typeText(server.url(naam).absoluteString + "\n"); staatVoor(naam, "Na het typen van een adres", file: file, line: line)
    }
    @MainActor func kiesInMenu(_ naam: String, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["phone.menu"].tap()
        let lijst = app.descendants(matching: .any)["phone.menu.list"].firstMatch
        XCTAssertTrue(lijst.waitForExistence(timeout: 5), "het menu hoort te openen", file: file, line: line)
        let regel = lijst.buttons[naam].firstMatch
        for _ in 0..<8 where !(regel.exists && regel.isHittable) { app.swipeUp() }
        guard regel.exists, regel.isHittable else { return XCTFail("\(naam) staat niet in het menu", file: file, line: line) }
        regel.tap()
    }
}
#endif
