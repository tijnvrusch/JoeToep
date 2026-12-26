import XCTest
#if os(iOS)
import UIKit

/// V34.4 — op de iPhone: hetzelfde menu als op de Mac, met dezelfde namen en volgorde, en elke regel doet wat hij zegt.
final class V344PhoneTests: V341Robot {
    /// De functies op de iPhone, per kopje. De lijst zelf (`BrowserAction`) hoort bij de app; deze kopie is met opzet los, dan valt een vergissing op.
    private static let pagina = ["Reader View", "Read Aloud", "Save for Later", "Desktop Website", "Zoom Out", "100%", "Zoom In", "Site Settings…", "Note for This Page…", "Page Assistant", "Boost This Site…", "Zap Elements",
                                 "Copy Link", "Copy Link as Markdown", "Copy Screenshot", "Save as PDF…", "Print…", "Open in Default Browser"]
    private static let media = ["Picture in Picture", "Audio Only", "Loop Video", "Volume Boost (100%)", "Save Current Frame", "Sleep Timer (30 min)"]
    private static let tab = ["New Tab", "New Private Tab", "Duplicate Tab", "Rename Tab…", "Pin Tab", "Mute Tab", "Close Tab"]
    private static let alleTabs = ["Show All Tabs", "Reopen Closed Tab", "Tidy Tabs by Site", "Close Duplicate Tabs", "Close Other Tabs", "Sleep Idle Tabs", "Task Manager", "Pause Everything", "New Space"]
    private static let joetoep = ["Bookmarks & History", "Later", "Downloads", "Reload Page", "Force Refresh"]

    /// Alle knoppen van het menu, van boven naar beneden; `uit` = de grijze.
    @MainActor private func alles(_ lijst: XCUIElement) -> (namen: [String], uit: Set<String>) {
        var namen: [String] = [], uit: Set<String> = [], stil = 0
        func zoek(_ s: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] { (s.elementType == .button && !s.label.isEmpty ? [s] : []) + s.children.flatMap(zoek) }
        for _ in 0..<14 where stil < 2 {
            guard let beeld = try? lijst.snapshot() else { continue }
            let voor = namen.count
            for k in zoek(beeld).sorted(by: { ($0.frame.midY.rounded(), $0.frame.minX) < ($1.frame.midY.rounded(), $1.frame.minX) }) where !namen.contains(k.label) { namen.append(k.label); if !k.isEnabled { uit.insert(k.label) } }
            stil = namen.count == voor ? stil + 1 : 0
            lijst.swipeUp(velocity: 500)
        }
        return (namen, uit)
    }
    @MainActor private func sluitMenu(_ lijst: XCUIElement) { for _ in 0..<5 where lijst.exists { app.swipeDown(velocity: .fast) }; wacht("Het menu hoort dicht te gaan") { !lijst.exists } }
    @MainActor private func melding(_ tekst: String) { wacht("De melding “\(tekst)”") { app.staticTexts[tekst].firstMatch.exists } }
    @MainActor private func overzicht() { tabsknop.tap(); verwacht(.overzicht, "Na de tabsknop") }

    // MARK: Het hele menu

    @MainActor func testHetMenuHeeftAllesInDezelfdeVolgorde() throws {
        try start(["Appel"]); let lijst = openMenu(); plaat("menu"); let (namen, uit) = alles(lijst)
        let tegels = ["Share", "Bookmark", "Find", "Settings"]; XCTAssertEqual(Array(namen.prefix(4)), tegels)
        XCTAssertEqual(namen.dropFirst(4).filter { $0 != "Sheet Grabber" }, Self.pagina + Self.tab + Self.alleTabs + Self.joetoep)
        // Met één tab valt er niets op te ruimen.
        XCTAssertEqual(uit, ["Reopen Closed Tab", "Tidy Tabs by Site", "Close Duplicate Tabs", "Close Other Tabs"])
        for mac in ["Split View", "Show / Hide Sidebar", "New Window"] { XCTAssertFalse(namen.contains(mac), "\(mac) kan niet op een iPhone") }
        plaat("menu-onderaan"); sluitMenu(lijst); reageert("Appel", "Na het menu")
    }
    @MainActor func testBijEenFilmKomtHetKopjeMediaErbij() throws {
        try start(["FilmA"]); app.webViews.buttons["Speel"].firstMatch.tap(); wacht("De film hoort te spelen", tot: 20) { (server.film("FilmA").last?.tijd ?? 0) > 0.5 }
        let lijst = openMenu(), namen = alles(lijst).namen
        guard let plek = namen.firstIndex(of: "Picture in Picture") else { return XCTFail("Media ontbreekt: \(namen)") }
        XCTAssertEqual(Array(namen[plek..<min(plek + 6, namen.count)]), Self.media); XCTAssertEqual(namen[plek - 1], "Open in Default Browser"); sluitMenu(lijst)
    }
    /// De schakelaars van Media, op een gewone website. De film duurt een minuut; op GitHub duurt deze test langer, dus herhalen blijft tot het eind aan.
    @MainActor func testMediaSchakelaars() throws {
        try start(["FilmA"]); let speel = app.webViews.buttons["Speel"].firstMatch; speel.tap(); wacht("De film hoort te spelen", tot: 20) { (server.film("FilmA").last?.tijd ?? 0) > 0.5 }
        menu("Loop Video"); if server.film("FilmA").last?.klaar == true { speel.tap() }
        menu("Volume Boost (100%)"); let l = openMenu(); XCTAssertTrue(regel("Volume Boost (150%)", in: l).exists); sluitMenu(l)
        menu("Audio Only"); menu("Show Video"); wacht("De film hoort door te spelen", tot: 15) { server.film("FilmA").last?.speelt == true }
        menu("Stop Looping"); let m = openMenu(); XCTAssertTrue(regel("Loop Video", in: m).exists); sluitMenu(m)
    }
    @MainActor func testSlaaptimerAanEnUit() throws {
        try start(["FilmA"]); app.webViews.buttons["Speel"].firstMatch.tap(); wacht("De film hoort te spelen", tot: 20) { (server.film("FilmA").last?.tijd ?? 0) > 0.5 }
        menu("Sleep Timer (30 min)"); melding("Sleep timer set"); menu("Cancel Sleep Timer"); melding("Sleep timer cancelled")
    }

    // MARK: Schakelaars wisselen van naam

    @MainActor func testBladwijzerAanEnUit() throws {
        try start(["Appel"]); menu("Bookmark"); melding("Bookmark added")
        let lijst = openMenu(); XCTAssertTrue(lijst.buttons["Remove"].firstMatch.waitForExistence(timeout: 5)); plaat("bladwijzer"); lijst.buttons["Remove"].firstMatch.tap(); melding("Bookmark removed")
        let weer = openMenu(); XCTAssertTrue(weer.buttons["Bookmark"].firstMatch.waitForExistence(timeout: 5)); sluitMenu(weer)
    }
    @MainActor func testVoorLaterAanEnUitEnTochWeerTerug() throws {
        try start(["Appel"], extra: ["-laterV343", "<data></data>"])
        menu("Save for Later"); melding("Saved for later"); menu("Remove from Later"); melding("Removed from Later")
        app.buttons["notice.action"].firstMatch.tap(); melding("Saved for later")
        menu("Later"); wacht("Hij staat weer in de lijst") { app.buttons.matching(identifier: "later.row").count == 1 }
    }
    @MainActor func testVastzettenDempenEnWebsitesoort() throws {
        try start(["Appel", "Banaan"])
        menu("Pin Tab"); menu("Unpin Tab"); menu("Mute Tab"); menu("Unmute Tab")
        menu("Desktop Website"); wacht("Opnieuw geladen als computersite", tot: 20) { server.geladen("Appel") > 1 && kop("Appel").exists }
        menu("Mobile Website"); wacht("En terug", tot: 20) { server.geladen("Appel") > 2 && kop("Appel").exists }
        let lijst = openMenu(); XCTAssertTrue(regel("Pin Tab", in: lijst).exists && regel("Mute Tab", in: lijst).exists); sluitMenu(lijst)
    }

    // MARK: Elke regel doet iets

    @MainActor func testKopierenGeeftEenMelding() throws {
        try start(["Appel"]); menu("Copy Link"); melding("Link copied"); plaat("gekopieerd")
        menu("Copy Screenshot"); wacht("Een melding over de schermafdruk") { app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'screenshot'")).firstMatch.exists }
    }
    @MainActor func testZoekenOpDePagina() throws {
        try start(["Appel"]); menu("Find"); let veld = app.textFields["Find on page"].firstMatch
        XCTAssertTrue(veld.waitForExistence(timeout: 8), "De zoekbalk hoort te openen"); veld.tap(); veld.typeText("Appel"); XCTAssertEqual(veld.value as? String, "Appel")
        let aantal = app.staticTexts["find.count"].firstMatch; wacht("Eén keer gevonden") { aantal.label == "1/1" }; plaat("zoeken")
        veld.typeText("moes"); wacht("Dat staat er niet") { aantal.label == "No results" }
        app.buttons["Close find"].firstMatch.tap(); wacht("De zoekbalk is weg") { !veld.exists }; reageert("Appel", "Na het zoeken")
    }
    @MainActor func testAfdrukken() throws {
        try start(["Appel"]); menu("Print…")
        let vel = app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS[c] 'print' OR identifier CONTAINS[c] 'option'")).firstMatch, knop = app.buttons["Print"].firstMatch
        wacht("Het afdrukvenster van iOS", tot: 20) { vel.exists || knop.exists || app.staticTexts["Print Options"].exists }; plaat("afdrukken")
        // Het venster is van iOS; de sluitknop heet per versie anders en de onzichtbare sneltoetsen heten soms hetzelfde.
        let sluit = app.buttons.matching(NSPredicate(format: "label IN {'Cancel', 'Close', 'close'}"))
        wacht("Een knop om te sluiten") { sluit.allElementsBoundByIndex.contains { $0.isHittable && $0.frame.width > 20 } }
        sluit.allElementsBoundByIndex.first { $0.isHittable && $0.frame.width > 20 }?.tap()
        wacht("Terug op de pagina", tot: 15) { scherm() == .pagina }
    }
    @MainActor func testBewarenAlsPDF() throws {
        try start(["Appel"]); menu("Save as PDF…")
        wacht("Het deelvenster met een PDF", tot: 25) { app.otherElements["ActivityListView"].exists || app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'PDF'")).firstMatch.exists }; plaat("pdf")
    }
    @MainActor func testPanelenOpenenEnSluiten() throws {
        try start(["Appel", "Banaan"])
        for (naam, bewijs) in [("Site Settings…", "Clear Data for This Site…"), ("Task Manager", "Done"), ("Downloads", "Done"), ("Bookmarks & History", "Done")] {
            menu(naam); wacht("\(naam) hoort te openen") { app.buttons["Done"].firstMatch.exists }
            if bewijs != "Done" { for _ in 0..<4 where !app.buttons[bewijs].exists { app.swipeUp() }; XCTAssertTrue(app.buttons[bewijs].exists, naam) }
            plaat("paneel " + naam); app.buttons["Done"].firstMatch.tap(); wacht("\(naam) hoort te sluiten") { !app.buttons["Done"].firstMatch.exists }
        }
    }
    /// Hernoemen sluit altijd: met de knop, met Return, en ook als je meteen doortikt terwijl de kaart nog wegglijdt.
    @MainActor private func hernoem(_ erbij: String, metReturn: Bool = false, daarna: () -> Void = {}) {
        menu("Rename Tab…"); let veld = app.textFields["rename.field"].firstMatch, knop = app.buttons["rename.save"].firstMatch; XCTAssertTrue(veld.waitForExistence(timeout: 8)); veld.tap(); veld.typeText(erbij)
        // De kaart schuift met het toetsenbord mee, en dat komt soms in twee stappen omhoog; pas tikken als alles er staat en de knop stilstaat.
        var vorige = CGRect.zero, gelijk = 0
        wacht("De kaart staat stil", tot: 15) { let nu = knop.frame; gelijk = nu == vorige ? gelijk + 1 : 0; vorige = nu; usleep(300_000); return gelijk >= 4 }
        if metReturn { veld.typeText("\n") } else { knop.tap() }
        daarna(); wacht("De kaart hoort dicht te gaan", tot: 6) { !veld.exists }
    }
    @MainActor private func heet(_ naam: String) {
        wacht("Terug op de pagina") { scherm() == .pagina }; overzicht(); wacht("“\(naam)” staat in het overzicht") { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", naam)).firstMatch.exists }
    }
    @MainActor func testHernoemenMetDeKnop() throws { try start(["Appel", "Banaan"]); hernoem(" pie"); heet("Appel pie") }
    @MainActor func testHernoemenMetReturn() throws { try start(["Appel", "Banaan"]); hernoem(" pie", metReturn: true); heet("Appel pie") }
    @MainActor func testHernoemenEnMeteenDoortikken() throws {
        // Naast de kop van de pagina (geen link), niet onderin: daar zit dan nog de microfoontoets, en dan houdt iOS de kaart open om te dicteren.
        try start(["Appel", "Banaan"]); let punt = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.11))
        hernoem(" pie") { punt.tap() }; XCTAssertEqual(rust("Na de eerste keer").rawValue, Scherm.pagina.rawValue)
        hernoem("9") { punt.tap(); punt.tap() }; heet("9")
    }
    @MainActor func testTabregels() throws {
        try start(["Appel", "Banaan", "Citroen"])
        menu("Duplicate Tab"); wacht("Een vierde tab", tot: 20) { tabsknop.label == "4 tabs" }
        menu("Close Duplicate Tabs"); wacht("De dubbele is weg") { tabsknop.label == "3 tabs" }
        menu("Close Tab"); wacht("Nog twee") { tabsknop.label == "2 tabs" }
        menu("Reopen Closed Tab"); wacht("Weer drie") { tabsknop.label == "3 tabs" }
        menu("Close Other Tabs"); wacht("Alleen deze") { tabsknop.label == "1 tabs" || tabsknop.label == "1 tab" }
        menu("New Private Tab"); wacht("Een privétab erbij") { tabsknop.label == "2 tabs" || app.textFields["commandBar.field"].exists }
    }
    @MainActor func testZoomregel() throws {
        try start(["Appel"]); let lijst = openMenu(), groter = regel("Zoom In", in: lijst); XCTAssertTrue(groter.isHittable)
        groter.tap(); wacht("Tien procent groter") { lijst.buttons["110%"].exists }; lijst.buttons["Zoom Out"].tap(); wacht("Terug") { lijst.buttons["100%"].exists }
        groter.tap(); groter.tap(); wacht("Twee stappen") { lijst.buttons["120%"].exists }; lijst.buttons["120%"].tap(); wacht("Een tik op het getal zet hem terug") { lijst.buttons["100%"].exists }; sluitMenu(lijst)
    }

    // MARK: Vasthouden

    /// De knop die je echt ziet: de onzichtbare sneltoetsen (één punt groot) heten hetzelfde.
    @MainActor private func zichtbaar(_ naam: String) -> XCUIElement? {
        app.buttons.matching(NSPredicate(format: "label == %@", naam)).allElementsBoundByIndex.filter { $0.isHittable && $0.frame.width > 60 }.max { $0.frame.width < $1.frame.width }
    }
    @MainActor func testVasthoudenOpDeTabsknop() throws {
        try start(["Appel", "Banaan"]); tabsknop.press(forDuration: 1.1)
        wacht("Het menu") { zichtbaar("Close Tab") != nil }; for naam in ["New Tab", "New Private Tab"] { XCTAssertNotNil(zichtbaar(naam), naam) }
        plaat("tabsknop"); zichtbaar("Close Tab")?.tap()
        wacht("Eén tab over") { tabsknop.label == "1 tabs" || tabsknop.label == "1 tab" }
    }
    @MainActor func testVasthoudenOpHetAdres() throws {
        try start(["Appel"]); adres.press(forDuration: 1.2)
        wacht("Het menu") { zichtbaar("Copy Link") != nil }; plaat("adres"); for naam in ["Share…", "Add Bookmark"] { XCTAssertNotNil(zichtbaar(naam), naam) }
        zichtbaar("Copy Link")?.tap(); melding("Link copied")
    }

    // MARK: Zoekbalk

    @MainActor private func typ(_ tekst: String) {
        let veld = app.textFields["commandBar.field"].firstMatch
        if !veld.exists { adres.tap(); XCTAssertTrue(veld.waitForExistence(timeout: 8)) }
        if let nu = veld.value as? String, !nu.isEmpty, nu != veld.placeholderValue { veld.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: nu.count)) }
        veld.typeText(tekst)
    }
    @MainActor private func opdracht(_ naam: String) -> XCUIElement { app.descendants(matching: .any)["commandBar"].firstMatch.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", naam)).firstMatch }
    @MainActor func testDeZoekbalkBiedtAlleenAanWatHierKan() throws {
        try start(["Appel"])
        typ("sidebar"); usleep(700_000); XCTAssertFalse(opdracht("Show / Hide Sidebar").exists, "er is geen zijbalk op een iPhone"); plaat("zijbalk")
        typ("split"); usleep(700_000); XCTAssertFalse(opdracht("Split View").exists, "één scherm, één pagina")
        typ("print"); wacht("Afdrukken") { opdracht("Print…").exists }; plaat("print")
        typ("markdown"); wacht("Kopiëren als Markdown") { opdracht("Copy Link as Markdown").exists }; opdracht("Copy Link as Markdown").tap(); wacht("Een melding") { app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'copied'")).firstMatch.exists }
    }

    // MARK: Instellingen

    /// Loopt alle pagina's van de instellingen langs. Geen schakelaar voor iets dat een iPhone niet heeft, en geen sneltoets die je niet kunt indrukken.
    @MainActor func testInstellingenPassenBijDeIPhone() throws {
        executionTimeAllowance = 420
        try start(["Appel"], extra: ["-advancedModeV22", "NO"]); executionTimeAllowance = 420
        menu("Settings"); let kruis = app.buttons["settings.done"].firstMatch; XCTAssertTrue(kruis.waitForExistence(timeout: 10)); plaat("instellingen")
        let paginas = ["General", "Appearance", "Menu bar & buttons", "Tabs & search bar", "Auto-hide bars", "Spaces, Peek & Boosts", "Battery & performance", "Look & spacing", "Shortcuts, sites & gestures",
                       "Playback & Picture in Picture", "New tab page", "Music & Spotify", "Sync & devices", "Downloads", "Privacy & cookies", "Ad blocking & SponsorBlock"]
        // Stukjes tekst die alleen op een Mac of iPad kloppen.
        let vreemd = ["Split View", "Ctrl", "⌘", "⌃", "⌥", "Shift-click", "Right-click", "right-click", "in the sidebar", "One bar: tabs"]
        func rij(_ naam: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", naam)).firstMatch }
        for naam in paginas {
            for _ in 0..<8 where !(rij(naam).exists && rij(naam).isHittable && rij(naam).frame.maxY < app.frame.maxY - 40) { app.swipeUp(velocity: 900) }
            XCTAssertTrue(rij(naam).exists, "\(naam) ontbreekt"); rij(naam).tap()
            wacht("\(naam) hoort te openen") { app.navigationBars[naam].exists || app.navigationBars.staticTexts[naam].exists }
            var teksten: Set<String> = [], oud = -1
            func lees() {
                func zoek(_ e: any XCUIElementSnapshot) { if !e.label.isEmpty { teksten.insert(e.label) }; e.children.forEach(zoek) }
                // Alleen het bovenste scherm: de onzichtbare sneltoetsen van de app erachter tellen niet mee.
                if let vel = try? app.collectionViews.allElementsBoundByIndex.last?.snapshot() { zoek(vel) }
            }
            // Op een trage Mac staat de titel er al voordat de lijst getekend is.
            wacht("\(naam) hoort iets te tonen", tot: 20) { lees(); return teksten.count > 1 }
            for _ in 0..<8 where teksten.count != oud { oud = teksten.count; app.swipeUp(velocity: 900); lees() }
            XCTAssertGreaterThan(teksten.count, 1, "\(naam) is leeg")
            for t in teksten { for v in vreemd where t.contains(v) { XCTFail("\(naam) noemt “\(v)” op een iPhone: \(t.prefix(160))") } }
            app.navigationBars.buttons.firstMatch.tap(); wacht("Terug naar de lijst") { !app.navigationBars[naam].exists }
        }
        kruis.tap(); wacht("Instellingen dicht") { !kruis.exists }
    }
    @MainActor func testZoekenInInstellingenVindtAlleenIPhoneDingen() throws {
        try start(["Appel"]); menu("Settings"); XCTAssertTrue(app.buttons["settings.done"].firstMatch.waitForExistence(timeout: 10))
        let zoek = app.searchFields.firstMatch; if !zoek.exists { app.swipeDown() }; XCTAssertTrue(zoek.waitForExistence(timeout: 5)); zoek.tap(); zoek.typeText("split")
        usleep(800_000); plaat("zoek split"); XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] 'No settings match'")).firstMatch.exists, "Split View kan niet op een iPhone")
        zoek.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "simple bar"); wacht("De iPhone-balk") { app.staticTexts["One simple bar"].exists }
    }

    // MARK: Klassieke balk

    /// Wie de oude balk koos, krijgt in het "…"-paneel dezelfde functies.
    @MainActor func testHetPaneelVanDeKlassiekeBalk() throws {
        try start(["Appel"], extra: ["-phoneSimpleBarV29", "NO"], balkBlijft: false)
        let meer = app.buttons["More"].firstMatch; XCTAssertTrue(meer.waitForExistence(timeout: 10)); meer.tap()
        XCTAssertTrue(app.buttons["more.New Tab"].waitForExistence(timeout: 8)); plaat("klassiek")
        for naam in ["Private Tab", "All Tabs", "Bookmark", "Find", "Reader", "Print", "Copy Link", "Settings"] { XCTAssertTrue(app.buttons["more." + naam].exists, naam) }
        for naam in ["Split View", "Sidebar", "New Window"] { XCTAssertFalse(app.buttons["more." + naam].exists, naam) }
        app.buttons["more.Copy Link"].tap(); melding("Link copied")
    }
}
#endif
