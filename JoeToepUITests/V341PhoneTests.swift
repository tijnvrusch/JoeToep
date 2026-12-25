import XCTest
#if os(iOS)
import UIKit

// MARK: - Tests

final class V341PhoneTests: V341Robot {

    /// Kort en langzaam: er gebeurt niets en de pagina staat weer precies zoals ze stond.
    @MainActor func testHalveVeegVeertPreciesTerug() throws {
        try start(["Appel", "Banaan"])
        let voor = rustigeFoto()
        try omhoog(28, in: 0.35, vast: 0.3)
        verwacht(.pagina, "Na kort en langzaam vegen"); zelfdeBeeld(voor, "Na kort en langzaam vegen")
        app.links["volgende"].tap()
        wacht("De pagina hoort daarna gewoon te werken") { kop("Vervolg").exists && kop("Vervolg").isHittable }
    }
    @MainActor func testOmhoogEnWeerOmlaagAnnuleert() throws {
        try start(["Appel", "Banaan"])
        let voor = rustigeFoto()
        let begin = midden(adres), boven = CGPoint(x: begin.x, y: begin.y - 260), terug = CGPoint(x: begin.x, y: begin.y - 3)
        var vinger = Vinger()
        vinger.sleep(begin, [(boven, 0.35), (boven, 0.15), (terug, 0.4), (terug, 0.1)])
        try vinger.speel()
        verwacht(.pagina, "Na omhoog en weer omlaag"); zelfdeBeeld(voor, "Na omhoog en weer omlaag")
    }
    @MainActor func testSnelleVeegOpentEnKaartKiezen() throws {
        try start(["Appel", "Banaan", "Citroen"])
        try omhoog(66, in: 0.07); verwacht(.overzicht, "Na een snelle, korte veeg")
        kaart("Banaan").tap(); staatVoor("Banaan", "Na een tik op een andere kaart")
        try openOverzicht()
        kaart("Banaan").tap(); staatVoor("Banaan", "Na een tik op de eigen kaart")
    }
    /// Na Done mag de zwevende pagina niet blijven liggen: de volgende tab moet er precies zo uitzien als zonder overzicht.
    /// Knoppen uitlezen is hier niet genoeg (die liggen er gewoon onder), dus dit vergelijkt het beeld.
    @MainActor func testNaKlaarBlijftErNietsOverDePaginaLiggen() throws {
        try start(["Appel", "Banaan"])
        let pil = midden(adres)
        func opzij(_ dx: CGFloat, naar naam: String) throws {
            var vinger = Vinger()
            vinger.sleep(CGPoint(x: pil.x - dx / 2, y: pil.y), [(CGPoint(x: pil.x + dx / 2, y: pil.y), 0.15)]); try vinger.speel()
            staatVoor(naam, "Na opzij vegen")
        }
        try opzij(-130, naar: "Banaan"); let banaan = rustigeFoto()
        try opzij(130, naar: "Appel"); let appel = rustigeFoto()
        tabsknop.tap(); verwacht(.overzicht, "Na een tik op de tabsknop")
        klaarknop.tap(); staatVoor("Appel", "Na Done"); zelfdeBeeld(appel, "Na Done")
        try opzij(-130, naar: "Banaan"); zelfdeBeeld(banaan, "Na Done en een andere tab")
    }
    /// Draaien terwijl het overzicht open staat, liggend open en dicht, en weer terug: alles blijft op zijn plek.
    /// Standaard blijft het venster op de iPhone rechtop; dit is voor wie dat slot in de instellingen uitzet.
    @MainActor func testDraaienMetHetOverzichtOpen() throws {
        try start(["Appel", "Banaan"], extra: ["-portraitLockForRotationV15", "NO"])
        let voor = rustigeFoto()
        func houding(_ stand: UIDeviceOrientation, breed: Bool) {
            XCUIDevice.shared.orientation = stand
            wacht("Het scherm hoort mee te draaien") { (app.frame.width > app.frame.height) == breed }
        }
        tabsknop.tap(); verwacht(.overzicht, "Na een tik op de tabsknop")
        houding(.landscapeLeft, breed: true); verwacht(.overzicht, "Na het draaien")
        let plaat = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); plaat.name = "overzicht-liggend"; plaat.lifetime = .keepAlways; add(plaat)
        klaarknop.tap(); reageert("Appel", "Liggend, na Done")
        houding(.portrait, breed: false); staatVoor("Appel", "Weer rechtop")
        zelfdeBeeld(voor, "Weer rechtop")
    }
    /// Tien keer open en dicht zonder ergens op te wachten. Daarna staat de goede tab er en reageert alles.
    @MainActor func testTienKeerSnelOpenEnDicht() throws {
        try start(["Appel", "Banaan", "Citroen"])
        let pil = midden(adres), boven = CGPoint(x: pil.x, y: pil.y - 90)
        try openOverzicht()
        // Onder aan de kaart: is het overzicht nog niet open, dan raakt de tik daar geen link op de pagina.
        let dicht = midden(klaarknop), kader = kaart("Banaan").frame, banaan = CGPoint(x: kader.midX, y: kader.maxY - 6)
        klaarknop.tap(); staatVoor("Appel", "Na Done")
        // Eerst sluiten met Done (de tab blijft), dan met de kaart van Banaan. Elk gebaar apart: meer gebaren in één opname
        // kwamen in de simulator niet betrouwbaar aan.
        for (sluit, naam) in [(dicht, "Appel"), (banaan, "Banaan")] {
            for _ in 0..<5 {
                var veeg = Vinger(), tik = Vinger()
                veeg.sleep(pil, [(boven, 0.08)]); try veeg.speel()
                tik.tik(sluit); try tik.speel()
            }
            reageert(naam, "Na vijf keer snel open en dicht")
        }
        XCTAssertEqual(tabsknop.label, "3 tabs")
    }
    @MainActor private func laadknop(_ naam: String, _ na: String, file: StaticString = #filePath, line: UInt = #line) {
        let andere = naam == "Stop" ? "Reload" : "Stop"
        wacht("\(na) hoort er \(naam == "Stop" ? "✕" : "↻") in de pil te staan", tot: 5, file: file, line: line) { balk.buttons[naam].exists && !balk.buttons[andere].exists }
    }
    /// ✕ tijdens het laden, en daarna altijd weer ↻: zelf gestopt, iets anders geopend, klaar of tegengehouden.
    @MainActor func testLaadknopWordtAltijdWeerVernieuwen() throws {
        try start(["Appel"])
        laadknop("Reload", "Na het starten")
        app.links["hang"].tap(); laadknop("Stop", "Bij een pagina die niet antwoordt")
        balk.buttons["Stop"].tap(); laadknop("Reload", "Na ✕")
        XCTAssertTrue(kop("Appel").isHittable, "na ✕ hoort de vorige pagina te blijven staan")
        app.links["hang"].tap(); laadknop("Stop", "Bij een pagina die niet antwoordt")
        app.links["volgende"].tap()
        wacht("De nieuwe pagina hoort te openen terwijl de vorige nog laadde") { kop("Vervolg").exists && kop("Vervolg").isHittable }
        laadknop("Reload", "Na iets anders openen")
        app.links["traag"].tap(); laadknop("Stop", "Tijdens het laden")
        wacht("De trage pagina hoort al te zien te zijn") { kop("Traag").exists }
        server.laatLos("een"); laadknop("Reload", "Na het laden")
        app.links["filter"].tap()
        XCTAssertTrue(app.buttons["Open Anyway"].waitForExistence(timeout: 5), "bij een tegengehouden link hoort een melding met een knop")
        laadknop("Reload", "Na een tegengehouden adres")
    }
    /// Een nieuwe tab met een adres dat je focusfilter tegenhoudt, legt dat uit. (Niet tikken: dan zou YouTube echt laden.)
    @MainActor func testUitlegBijEenTegengehoudenAdres() throws {
        try start(["Appel"])
        linkVanBuiten(URL(string: "https://www.youtube.com/shorts/abcdefghijk")!)
        let actie = app.buttons["page.problem.action"]
        wacht("Een tegengehouden adres hoort uitleg te geven") { app.descendants(matching: .any)["page.problem"].exists && actie.exists && actie.isHittable && actie.label == "Open Anyway" }
        XCTAssertEqual(tabsknop.label, "2 tabs")
        laadknop("Reload", "Na een tegengehouden adres")
    }
}
#endif
