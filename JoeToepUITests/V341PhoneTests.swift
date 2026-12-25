import XCTest
#if os(iOS)
import UIKit
import Network

// V34.1 — het tabbladoverzicht, de adrespil en de laadknop op de iPhone, met opzet lomp bediend: halve vegen, ingrijpen tijdens
// een animatie, snel achter elkaar. De tests kijken naar wat je eraan hebt (welk scherm, welke tab, reageert het) en nooit naar
// tussenstanden van een animatie, zodat ze bij elke vormgeving van het overzicht kloppen.
// Er is geen internet nodig: de pagina's komen uit `Proefserver`, hieronder. Zo draaien ze ook op GitHub.

// MARK: - Webserver

/// V34.1: klein webservertje in de testrunner. Een trage pagina blijft laden tot de test hem loslaat (`laatLos`), dus er zijn
/// geen vaste wachttijden nodig.
private final class Proefserver: @unchecked Sendable {
    private let rij = DispatchQueue(label: "nl.tijn.JoeToep.proefserver")
    private let luisteraar: NWListener
    private var wachtenden: [String: [() -> Void]] = [:]
    private var los: Set<String> = []
    private(set) var poort: UInt16 = 0

    init() throws {
        let tcp = NWParameters.tcp
        tcp.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        luisteraar = try NWListener(using: tcp)
        let begonnen = DispatchSemaphore(value: 0)
        luisteraar.stateUpdateHandler = { stand in
            switch stand { case .ready, .failed: begonnen.signal(); default: break }
        }
        luisteraar.newConnectionHandler = { [weak self] verbinding in
            guard let self else { return verbinding.cancel() }
            verbinding.start(queue: self.rij)
            self.lees(verbinding)
        }
        luisteraar.start(queue: rij)
        guard begonnen.wait(timeout: .now() + 5) == .success, case .ready = luisteraar.state, let echt = luisteraar.port else {
            throw XCTSkip("De proefserver kon niet starten: \(luisteraar.state)")
        }
        poort = echt.rawValue
    }
    func stop() { luisteraar.cancel(); rij.sync { wachtenden = [:] } }

    /// `/traag/x` en `/hang/x` afmaken (ook als ze pas later worden opgevraagd).
    func laatLos(_ sleutel: String) { rij.sync { los.insert(sleutel); wachtenden.removeValue(forKey: sleutel)?.forEach { $0() } } }

    /// `appel.localhost` geeft elke tab een eigen adres in de pil. Kent een Mac zulke namen niet, dan heet alles `localhost`.
    static let eigenNamen: Bool = {
        var lijst: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo("appel.localhost", nil, nil, &lijst) == 0, let eerste = lijst else { return false }
        defer { freeaddrinfo(lijst) }
        var naam = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(eerste.pointee.ai_addr, eerste.pointee.ai_addrlen, &naam, socklen_t(naam.count), nil, 0, NI_NUMERICHOST) == 0 else { return false }
        return ["127.0.0.1", "::1"].contains(String(cString: naam))
    }()
    static func host(_ naam: String) -> String { eigenNamen ? "\(naam.lowercased()).localhost" : "localhost" }
    func url(_ naam: String, pad: String? = nil) -> URL { URL(string: "http://\(Self.host(naam)):\(poort)\(pad ?? "/p/\(naam)")")! }

    private func lees(_ v: NWConnection, _ tot: Data = Data()) {
        v.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] stuk, _, klaar, fout in
            guard let self else { return v.cancel() }
            let alles = tot + (stuk ?? Data())
            if alles.range(of: Data("\r\n\r\n".utf8)) != nil {
                let delen = String(decoding: alles, as: UTF8.self).split(separator: " ", maxSplits: 2)
                self.antwoord(v, delen.count > 1 ? String(delen[1]) : "/")
            } else if klaar || fout != nil { v.cancel() } else { self.lees(v, alles) }
        }
    }
    private func antwoord(_ v: NWConnection, _ pad: String) {
        let deel = pad.split(separator: "/").map(String.init), sleutel = deel.count > 1 ? deel[1] : ""
        switch deel.first {
        case "p": stuur(v, Self.pagina(sleutel))
        case "traag": stuur(v, Self.pagina("Traag", extra: "<img src=\"/plaatje/\(sleutel)\" width=40 height=40 alt=\"\">"))
        case "hang": wachtOp(sleutel) { [weak self] in self?.stuur(v, Self.pagina("Hang")) }
        case "plaatje": wachtOp(sleutel) { [weak self] in self?.stuur(v, type: "image/gif", Data(base64Encoded: "R0lGODlhAQABAPAAAP///wAAACH5BAAAAAAALAAAAAABAAEAAAICRAEAOw==")!) }
        default: stuur(v, status: "404 Not Found", Data())
        }
    }
    private func wachtOp(_ sleutel: String, _ ga: @escaping () -> Void) {
        if los.contains(sleutel) { ga() } else { wachtenden[sleutel, default: []].append(ga) }
    }
    private func stuur(_ v: NWConnection, status: String = "200 OK", type: String = "text/html; charset=utf-8", _ inhoud: Data) {
        let kop = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(inhoud.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        v.send(content: Data(kop.utf8) + inhoud, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in v.cancel() })
    }
    /// Een kleine pagina met een eigen kleur en grote links. Bewust weinig tekst: elke regel maakt het uitlezen van het scherm trager.
    private static func pagina(_ naam: String, extra: String = "") -> Data {
        let tint = naam.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }
        let links = [("volgende", "/p/Vervolg"), ("traag", "/traag/een"), ("hang", "/hang/een"), ("filter", "https://www.youtube.com/shorts/abcdefghijk")]
        return Data("""
        <!doctype html><html lang="nl"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>\(naam)</title>
        <style>body{margin:0;background:hsl(\(tint) 55% 24%);color:#fff;font:20px -apple-system}h1{margin:14px;font-size:30px}
        a{display:block;margin:12px 14px;padding:12px;background:#0004;color:#fff;text-decoration:none}</style>
        <h1>Dit is \(naam)</h1>\(links.map { "<a href=\"\($0.1)\">\($0.0)</a>" }.joined())\(extra)<div style="height:1500px"></div>
        """.utf8)
    }
}

// MARK: - Vinger

/// V34.1: een vinger die precies op tijd beweegt. XCUITest zelf kan alleen "indrukken, slepen, stilhouden" en wacht voor elke stap
/// tot de app stil is; omhoog en weer terug, of een tik tijdens een animatie, kan daar niet mee. Dit gebruikt de klassen waar
/// XCUITest het zelf ook mee doet. Bestaan die niet (andere Xcode), dan wordt de test overgeslagen.
@MainActor private struct Vinger {
    private var paden: [[(punt: CGPoint, tijd: TimeInterval)]] = []
    private var klok: TimeInterval = 0

    /// Slepen langs punten, elk in zoveel seconden. Hetzelfde punt nog eens = stilhouden. Aan het eind laat de vinger los.
    mutating func sleep(_ begin: CGPoint, _ stukken: [(naar: CGPoint, duur: TimeInterval)]) {
        var pad = [(punt: begin, tijd: klok)], hier = begin
        for stuk in stukken {
            let stappen = max(1, Int((stuk.duur * 120).rounded()))
            for i in 1...stappen {
                let deel = Double(i) / Double(stappen)
                pad.append((CGPoint(x: hier.x + (stuk.naar.x - hier.x) * deel, y: hier.y + (stuk.naar.y - hier.y) * deel), klok + stuk.duur * deel))
            }
            klok += stuk.duur; hier = stuk.naar
        }
        paden.append(pad)
    }
    mutating func tik(_ punt: CGPoint) { sleep(punt, [(punt, 0.05)]) }

    func speel(file: StaticString = #filePath, line: UInt = #line) throws {
        typealias MaakOpname = @convention(c) (NSObject, Selector, NSString, Int) -> NSObject
        typealias MaakPad = @convention(c) (NSObject, Selector, CGPoint, TimeInterval) -> NSObject
        typealias Beweeg = @convention(c) (NSObject, Selector, CGPoint, TimeInterval) -> Void
        typealias Til = @convention(c) (NSObject, Selector, TimeInterval) -> Void
        typealias Speel = @convention(c) (NSObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
        let nieuw = NSSelectorFromString("alloc")
        let maakOpname = NSSelectorFromString("initWithName:interfaceOrientation:"), voegToe = NSSelectorFromString("addPointerEventPath:"), speelAf = NSSelectorFromString("synthesizeWithError:")
        let maakPad = NSSelectorFromString("initForTouchAtPoint:offset:"), beweeg = NSSelectorFromString("moveToPoint:atOffset:"), til = NSSelectorFromString("liftUpAtOffset:")
        guard let opnames = NSClassFromString("XCSynthesizedEventRecord") as? NSObject.Type, let vingers = NSClassFromString("XCPointerEventPath") as? NSObject.Type,
              [maakOpname, voegToe, speelAf].allSatisfy(opnames.instancesRespond(to:)), [maakPad, beweeg, til].allSatisfy(vingers.instancesRespond(to:)),
              let ruw = (opnames as AnyObject).perform(nieuw)?.takeUnretainedValue() as? NSObject else {
            throw XCTSkip("Deze Xcode heeft de aanraak-API voor precieze gebaren niet (XCSynthesizedEventRecord)")
        }
        let opname = unsafeBitCast(ruw.method(for: maakOpname), to: MaakOpname.self)(ruw, maakOpname, "V34.1", UIInterfaceOrientation.portrait.rawValue)
        for pad in paden {
            guard let ruwPad = (vingers as AnyObject).perform(nieuw)?.takeUnretainedValue() as? NSObject else { continue }
            let vinger = unsafeBitCast(ruwPad.method(for: maakPad), to: MaakPad.self)(ruwPad, maakPad, pad[0].punt, pad[0].tijd)
            for stap in pad.dropFirst() { unsafeBitCast(vinger.method(for: beweeg), to: Beweeg.self)(vinger, beweeg, stap.punt, stap.tijd) }
            unsafeBitCast(vinger.method(for: til), to: Til.self)(vinger, til, pad[pad.count - 1].tijd + 0.001)
            opname.perform(voegToe, with: vinger)
        }
        var fout: NSError?
        let gelukt = withUnsafeMutablePointer(to: &fout) { unsafeBitCast(opname.method(for: speelAf), to: Speel.self)(opname, speelAf, $0) }
        XCTAssertTrue(gelukt, "het gebaar kon niet worden afgespeeld: \(fout?.localizedDescription ?? "onbekend")", file: file, line: line)
    }
}

// MARK: - Gereedschap

class V341Robot: XCTestCase {
    fileprivate var server: Proefserver!
    @MainActor fileprivate lazy var app = XCUIApplication()

    fileprivate enum Scherm: String { case pagina, overzicht, geen }
    @MainActor fileprivate var balk: XCUIElement { app.otherElements["phone.bar"].firstMatch }
    @MainActor fileprivate var adres: XCUIElement { app.descendants(matching: .any)["phone.address"].firstMatch }
    @MainActor fileprivate var tabsknop: XCUIElement { app.buttons["phone.tabs"].firstMatch }
    @MainActor fileprivate var klaarknop: XCUIElement { app.buttons["tabGrid.done"].firstMatch }
    @MainActor fileprivate var kaarten: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "tabGrid.card") }
    @MainActor fileprivate func kaart(_ naam: String) -> XCUIElement { kaarten.containing(NSPredicate(format: "label == %@", "Close " + naam)).firstMatch }
    @MainActor fileprivate func kop(_ naam: String) -> XCUIElement { app.staticTexts["Dit is " + naam].firstMatch }

    /// Start de app met deze tabs in de losse testopslag en wacht tot de gekozen tab er staat.
    @MainActor fileprivate func start(_ namen: [String], gekozen: Int = 0, extra: [String] = [], file: StaticString = #filePath, line: UInt = #line) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Alleen voor de balk van de iPhone")
        continueAfterFailure = false; executionTimeAllowance = 180
        let server = try Proefserver()
        self.server = server
        addTeardownBlock { server.stop(); await MainActor.run { XCUIDevice.shared.orientation = .portrait } }
        XCUIDevice.shared.orientation = .portrait

        struct Tab: Encodable { let id = UUID(); let url: URL; let title: String }
        struct Tabs: Encodable { let tabs: [Tab]; let selectedID: UUID }
        let tabs = namen.map { Tab(url: server.url($0), title: $0) }
        let opslag = try JSONEncoder().encode(Tabs(tabs: tabs, selectedID: tabs[gekozen].id)).base64EncodedString()
        app.launchArguments = ["--uitesting", "--live-pages", "--skip-onboarding", "-phoneSimpleBarV29", "YES", "-phoneMediaStripV29", "NO",
                               "-animationSpeedV16", "1.6", "-powerAnimationsOffV27", "NO", "-browserTabsV10", "<data>\(opslag)</data>"] + extra
        // De laadbalk beweegt zolang er iets laadt; daar hoeft XCUITest niet op te wachten (dat duurt anders tot een minuut per tik).
        let geduld = NSSelectorFromString("setIdleAnimationWaitEnabled:")
        if app.responds(to: geduld) {
            typealias Zet = @convention(c) (NSObject, Selector, Bool) -> Void
            unsafeBitCast(app.method(for: geduld), to: Zet.self)(app, geduld, false)
        }
        app.launch()
        staatVoor(namen[gekozen], "na het starten", tot: 30, file: file, line: line)
        XCTAssertEqual(tabsknop.label, "\(namen.count) tabs", file: file, line: line)
    }

    /// Kijkt steeds opnieuw tot het klopt. Zo niet, dan staat in de melding wat er wél te zien was.
    @MainActor @discardableResult
    fileprivate func wacht(_ wat: String, tot seconden: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line, _ klopt: () -> Bool) -> Bool {
        let eind = Date().addingTimeInterval(seconden)
        repeat { if klopt() { return true }; RunLoop.current.run(until: Date().addingTimeInterval(0.03)) } while Date() < eind
        XCTFail("\(wat). Te zien was: \(toestand())", file: file, line: line)
        return false
    }
    @MainActor private func toestand() -> String {
        guard app.state == .runningForeground else { return "de app draait niet meer op de voorgrond (\(app.state.rawValue))" }
        func stand(_ e: XCUIElement) -> String { e.exists ? (e.isHittable ? "ja" : "bedekt") : "nee" }
        let koppen = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Dit is '")).allElementsBoundByIndex.map(\.label)
        return "balk \(stand(tabsknop)) (\(tabsknop.exists ? tabsknop.label : "-"), \(adres.exists ? adres.label : "-")), overzicht \(stand(klaarknop)), " +
            "zoekbalk \(stand(app.textFields["commandBar.field"])), uitleg \(stand(app.descendants(matching: .any)["page.problem.action"])), pagina \(koppen)"
    }
    /// De balk blijft onder het overzicht in de schermboom staan (ook als "aanraakbaar"); het overzicht zelf is er alleen als het open is.
    @MainActor fileprivate func scherm() -> Scherm { klaarknop.exists ? .overzicht : tabsknop.exists && tabsknop.isHittable ? .pagina : .geen }
    /// Wacht tot alles stilstaat met precies één scherm, en zegt welk.
    @MainActor @discardableResult
    fileprivate func rust(_ na: String, file: StaticString = #filePath, line: UInt = #line) -> Scherm {
        var vorige = Scherm.geen
        wacht("\(na): er hoort precies één scherm te staan (pagina of overzicht)", file: file, line: line) {
            let nu = scherm(); defer { vorige = nu }
            return nu == vorige && (nu == .pagina || nu == .overzicht)
        }
        return vorige
    }
    @MainActor fileprivate func verwacht(_ doel: Scherm, _ na: String, file: StaticString = #filePath, line: UInt = #line) {
        // Openen begint pas als het gebaar verwerkt is, dus daarop wachten; dat er niets gebeurt, zie je aan een scherm dat blijft staan.
        if doel == .overzicht { wacht("\(na) hoort het overzicht open te gaan", tot: 5, file: file, line: line) { scherm() == doel }; return }
        XCTAssertEqual(rust(na, file: file, line: line).rawValue, doel.rawValue, "\(na). Te zien was: \(toestand())", file: file, line: line)
    }
    /// Staat deze tab er echt? Het adres in de pil én de pagina zelf moeten kloppen, en je moet erbij kunnen.
    @MainActor fileprivate func staatVoor(_ naam: String, _ na: String, tot: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        wacht("\(na) hoort tab \(naam) er te staan", tot: tot, file: file, line: line) {
            adres.exists && adres.label == "Address, " + Proefserver.host(naam) && kop(naam).exists && kop(naam).isHittable && scherm() == .pagina
        }
    }
    /// Na al het geweld: gaat het overzicht nog gewoon open en dicht, en staat dezelfde tab er weer?
    @MainActor fileprivate func reageert(_ naam: String, _ na: String, file: StaticString = #filePath, line: UInt = #line) {
        if rust(na, file: file, line: line) == .overzicht { klaarknop.tap() }
        staatVoor(naam, na, file: file, line: line)
        tabsknop.tap(); verwacht(.overzicht, "\(na), daarna een tik op de tabsknop", file: file, line: line)
        klaarknop.tap(); staatVoor(naam, "\(na), daarna open en dicht,", file: file, line: line)
    }
    // MARK: Gebaren

    @MainActor fileprivate func midden(_ e: XCUIElement) -> CGPoint { CGPoint(x: e.frame.midX, y: e.frame.midY) }
    /// Omhoog over de adrespil: zoveel punten in zoveel seconden, eventueel schuin of met stilhouden aan het eind.
    @MainActor fileprivate func omhoog(_ hoogte: CGFloat, in duur: TimeInterval, opzij: CGFloat = 0, vast: TimeInterval = 0) throws {
        let begin = midden(adres), eind = CGPoint(x: begin.x + opzij, y: begin.y - hoogte)
        var vinger = Vinger()
        vinger.sleep(begin, [(eind, duur)] + (vast > 0 ? [(eind, vast)] : []))
        try vinger.speel()
    }
    @MainActor fileprivate func openOverzicht(file: StaticString = #filePath, line: UInt = #line) throws {
        try omhoog(90, in: 0.09); verwacht(.overzicht, "Na een snelle veeg omhoog", file: file, line: line)
    }
    /// Een link uit een andere app, terwijl JoeToep al draait.
    @MainActor fileprivate func linkVanBuiten(_ url: URL) {
        let veilig = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        XCUIDevice.shared.system.open(URL(string: "joetoep://open?url=" + veilig)!)
        // Sommige iOS-versies vragen eerst of JoeToep open mag.
        let vraag = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Open"]
        if app.state != .runningForeground, vraag.waitForExistence(timeout: 2) { vraag.tap() }
    }
    // MARK: Beeld

    /// Het scherm onder de statusbalk in grijs, één waarde per punt, om twee momenten te vergelijken.
    @MainActor private func foto() -> [UInt8] {
        let beeld = XCUIScreen.main.screenshot().image, b = Int(beeld.size.width), h = Int(beeld.size.height), statusbalk = 62
        var grijs = [UInt8](repeating: 0, count: b * h)
        grijs.withUnsafeMutableBytes { ruimte in
            let doek = CGContext(data: ruimte.baseAddress, width: b, height: h, bitsPerComponent: 8, bytesPerRow: b, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            if let plaat = beeld.cgImage { doek?.draw(plaat, in: CGRect(x: 0, y: 0, width: b, height: h)) }
        }
        return Array(grijs.dropFirst(statusbalk * b))
    }
    private func verschil(_ a: [UInt8], _ b: [UInt8]) -> Int { a.count == b.count ? zip(a, b).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 12 ? 1 : 0) } : .max }
    /// Een foto zodra er niets meer beweegt (schuifbalkje weg, animaties klaar).
    @MainActor fileprivate func rustigeFoto() -> [UInt8] {
        var vorige = foto()
        wacht("Het beeld hoort stil te worden") { let nu = foto(); defer { vorige = nu }; return verschil(nu, vorige) == 0 }
        return vorige
    }
    @MainActor fileprivate func zelfdeBeeld(_ voor: [UInt8], _ na: String, file: StaticString = #filePath, line: UInt = #line) {
        var over = Int.max
        let eind = Date().addingTimeInterval(4)
        repeat { over = min(over, verschil(foto(), voor)) } while over > 40 && Date() < eind
        XCTAssertLessThanOrEqual(over, 40, "\(na): de pagina hoort weer precies te staan zoals ze stond; \(over) punten zijn anders", file: file, line: line)
    }
}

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
