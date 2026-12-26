import XCTest
#if os(iOS)
import UIKit
import Network

// V34.2: het gereedschap van de iPhone-robottests (webserver, vinger, hulpfuncties), gedeeld door V341PhoneTests en nieuwer.
// V34.1 — het tabbladoverzicht, de adrespil en de laadknop op de iPhone, met opzet lomp bediend: halve vegen, ingrijpen tijdens
// een animatie, snel achter elkaar. De tests kijken naar wat je eraan hebt (welk scherm, welke tab, reageert het) en nooit naar
// tussenstanden van een animatie, zodat ze bij elke vormgeving van het overzicht kloppen.
// Er is geen internet nodig: de pagina's komen uit `Proefserver`, hieronder. Zo draaien ze ook op GitHub.

// MARK: - Webserver

/// V34.1: klein webservertje in de testrunner. Een trage pagina blijft laden tot de test hem loslaat (`laatLos`), dus er zijn
/// geen vaste wachttijden nodig.
final class Proefserver: @unchecked Sendable {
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
                self.antwoord(v, delen.count > 1 ? String(delen[1]) : "/", bereik: Self.bereik(alles))
            } else if klaar || fout != nil { v.cancel() } else { self.lees(v, alles) }
        }
    }
    private func antwoord(_ v: NWConnection, _ pad: String, bereik: ClosedRange<Int>? = nil) {
        let deel = (pad.split(separator: "?").first ?? "").split(separator: "/").map(String.init), sleutel = deel.count > 1 ? deel[1] : ""
        switch deel.first {
        case "p": bezoeken[sleutel, default: 0] += 1; stuur(v, sleutel.hasPrefix("Film") ? Self.filmpagina(sleutel) : sleutel.hasPrefix("Artikel") ? Self.artikel(sleutel) : Self.pagina(sleutel))
        case "film.mp4": stuurFilm(v, bereik)
        case "meld": noteer(sleutel, URLComponents(string: pad)?.queryItems ?? []); stuur(v, type: "text/plain", Data())
        case "traag": stuur(v, Self.pagina("Traag", extra: "<img src=\"/plaatje/\(sleutel)\" width=40 height=40 alt=\"\">"))
        case "hang": wachtOp(sleutel) { [weak self] in self?.stuur(v, Self.pagina("Hang")) }
        case "plaatje": wachtOp(sleutel) { [weak self] in self?.stuur(v, type: "image/gif", Data(base64Encoded: "R0lGODlhAQABAPAAAP///wAAACH5BAAAAAAALAAAAAABAAEAAAICRAEAOw==")!) }
        default: stuur(v, status: "404 Not Found", Data())
        }
    }
    private func wachtOp(_ sleutel: String, _ ga: @escaping () -> Void) {
        if los.contains(sleutel) { ga() } else { wachtenden[sleutel, default: []].append(ga) }
    }
    private func stuur(_ v: NWConnection, status: String = "200 OK", type: String = "text/html; charset=utf-8", extra: String = "", _ inhoud: Data) {
        let kop = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(inhoud.count)\r\n\(extra)Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        v.send(content: Data(kop.utf8) + inhoud, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in v.cancel() })
    }
    // MARK: Film (V34.2)

    /// Hoe het met de video van een pagina staat, zoals de pagina het zelf meldde. Zo weet een test het ook als de tab verborgen of dicht is.
    struct Film { var speelt = false, vol = false, klaar = false, kapot = false; var tijd = 0.0, snelheid = 1.0, volume = 1.0, klok = 0.0, wat = "" }
    private var meldingen: [String: [Film]] = [:]
    private var bezoeken: [String: Int] = [:]
    /// Hoe vaak de pagina is opgehaald: meer dan één keer betekent dat hij opnieuw geladen is.
    func geladen(_ naam: String) -> Int { rij.sync { bezoeken[naam] ?? 0 } }
    /// Alles wat de pagina `naam` sinds het begin meldde, oudste eerst.
    func film(_ naam: String) -> [Film] { rij.sync { meldingen[naam] ?? [] } }
    private func noteer(_ naam: String, _ velden: [URLQueryItem]) {
        let g = Dictionary(velden.map { ($0.name, Double($0.value ?? "") ?? 0) }, uniquingKeysWith: { $1 })
        // De verzoeken kunnen elkaar inhalen; de klok van de pagina bepaalt de volgorde.
        let nieuw = Film(speelt: g["speelt"] == 1, vol: g["vol"] == 1, klaar: g["klaar"] == 1, kapot: g["kapot"] == 1,
                         tijd: g["tijd"] ?? 0, snelheid: g["snelheid"] ?? 1, volume: g["volume"] ?? 1, klok: g["klok"] ?? 0,
                         wat: velden.first { $0.name == "wat" }?.value ?? "")
        var lijst = meldingen[naam] ?? []
        lijst.insert(nieuw, at: (lijst.lastIndex { $0.klok <= nieuw.klok }).map { $0 + 1 } ?? 0)
        meldingen[naam] = lijst
    }
    /// Een minuut beeld met een stil geluidsspoor (`StilleFilm.mp4`).
    private static let film = Bundle(for: V341Robot.self).url(forResource: "StilleFilm", withExtension: "mp4").flatMap { try? Data(contentsOf: $0) } ?? Data()
    private static func bereik(_ verzoek: Data) -> ClosedRange<Int>? {
        let tekst = String(decoding: verzoek, as: UTF8.self)
        guard let regel = tekst.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("range:") }),
              let vraag = regel.split(separator: "=").last else { return nil }
        let grens = vraag.split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard let van = grens.first ?? nil, van < film.count else { return nil }
        return van...max(van, min(film.count - 1, (grens.count > 1 ? grens[1] : nil) ?? .max))
    }
    /// WebKit vraagt een video in stukken op en speelt hem niet af zonder 206-antwoord.
    private func stuurFilm(_ v: NWConnection, _ bereik: ClosedRange<Int>?) {
        guard let bereik else { return stuur(v, type: "video/mp4", extra: "Accept-Ranges: bytes\r\n", Self.film) }
        stuur(v, status: "206 Partial Content", type: "video/mp4",
              extra: "Accept-Ranges: bytes\r\nContent-Range: bytes \(bereik.lowerBound)-\(bereik.upperBound)/\(Self.film.count)\r\n", Self.film.subdata(in: bereik.lowerBound..<bereik.upperBound + 1))
    }
    private static func filmpagina(_ naam: String) -> Data {
        pagina(naam, links: false, extra: """
        <video id="film" playsinline preload="auto" src="/\(naam.hasSuffix("Kapot") ? "bestaatniet" : "film").mp4" style="width:100%"></video>
        <style>button{font:inherit;padding:14px;margin:6px}</style>
        <button onclick="film.play().catch(()=>{})">Speel</button><button onclick="film.pause()">Stop</button><button onclick="film.webkitEnterFullscreen()">Groot</button><button onclick="film.currentTime=58">Eind</button>
        <p id="stand">film stil</p><script>
        const film = document.getElementById('film'), meld = e => {
          const speelt = !film.paused && !film.ended;
          stand.textContent = film.error ? 'film kapot' : film.ended ? 'film klaar' : speelt ? 'film speelt' : 'film stil';
          fetch(`/meld/\(naam)?speelt=${+speelt}&klaar=${+film.ended}&kapot=${+!!film.error}&vol=${+!!film.webkitDisplayingFullscreen}&tijd=${film.currentTime}&snelheid=${film.playbackRate}&volume=${film.muted ? 0 : film.volume}&klok=${Date.now() / 1000}&wat=${e?.type}`).catch(() => {});
        };
        for (const e of ['play', 'playing', 'pause', 'ended', 'error', 'timeupdate', 'seeked', 'ratechange', 'volumechange', 'emptied', 'webkitbeginfullscreen', 'webkitendfullscreen']) film.addEventListener(e, meld);
        if (film.error) meld();
        </script>
        """)
    }
    /// V34.3: een pagina met een verhaal erin, voor de leesweergave.
    private static func artikel(_ naam: String) -> Data {
        pagina(naam, links: false, extra: "<article><p><a href=\"/p/Vervolg\">verder</a> met het verhaal, dat hierna nog een flink stuk doorgaat over van alles.</p>" + (1...12).map { "<p>Alinea \($0). " + String(repeating: "Een gewone zin met genoeg woorden erin. ", count: 5) + "</p>" }.joined() + "</article>")
    }
    /// Een kleine pagina met een eigen kleur en grote links. Bewust weinig tekst: elke regel maakt het uitlezen van het scherm trager.
    private static func pagina(_ naam: String, links toonLinks: Bool = true, extra: String = "") -> Data {
        let tint = naam.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }
        let links = [("volgende", "/p/Vervolg"), ("traag", "/traag/een"), ("hang", "/hang/een"), ("filter", "https://www.youtube.com/shorts/abcdefghijk")]
        return Data("""
        <!doctype html><html lang="nl"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>\(naam)</title>
        <style>body{margin:0;background:hsl(\(tint) 55% 24%);color:#fff;font:20px -apple-system}h1{margin:14px;font-size:30px}
        a{display:block;margin:12px 14px;padding:12px;background:#0004;color:#fff;text-decoration:none}</style>
        <h1>Dit is \(naam)</h1>\((toonLinks ? links : []).map { "<a href=\"\($0.1)\">\($0.0)</a>" }.joined())\(extra)<div style="height:1500px"></div>
        """.utf8)
    }
}

// MARK: - Vinger

/// V34.1: een vinger die precies op tijd beweegt. XCUITest zelf kan alleen "indrukken, slepen, stilhouden" en wacht voor elke stap
/// tot de app stil is; omhoog en weer terug, of een tik tijdens een animatie, kan daar niet mee. Dit gebruikt de klassen waar
/// XCUITest het zelf ook mee doet. Bestaan die niet (andere Xcode), dan wordt de test overgeslagen.
@MainActor struct Vinger {
    private var paden: [[(punt: CGPoint, tijd: TimeInterval)]] = []
    private var klok: TimeInterval = 0

    /// Slepen langs punten, elk in zoveel seconden. Hetzelfde punt nog eens = stilhouden. Aan het eind laat de vinger los.
    /// V34.2: één stap per stuk; de tussenpunten (60 per seconde) maakt XCUITest zelf. Eerder stonden hier 120 stapjes per seconde,
    /// en wachttijden korter dan ± 0,02 s slaat de simulator over: een veeg van 4 seconden duurde toen 0,3 s en stilhouden gebeurde niet.
    mutating func sleep(_ begin: CGPoint, _ stukken: [(naar: CGPoint, duur: TimeInterval)]) {
        var pad = [(punt: begin, tijd: klok)]
        for stuk in stukken {
            pad.append((stuk.naar, klok + stuk.duur))
            klok += stuk.duur
        }
        paden.append(pad)
    }
    mutating func tik(_ punt: CGPoint) { sleep(punt, [(punt, 0.05)]) }
    /// V34.2: een tweede vinger die `na` seconden na het begin neerkomt, terwijl de eerste nog bezig is.
    mutating func tegelijk(na: TimeInterval, _ doe: (inout Vinger) -> Void) {
        let straks = klok
        klok = na; doe(&self); klok = max(klok, straks)
    }

    func speel(file: StaticString = #filePath, line: UInt = #line) throws {
        let (gelukt, fout) = try opname()()
        XCTAssertTrue(gelukt, "het gebaar kon niet worden afgespeeld: \(fout?.localizedDescription ?? "onbekend")", file: file, line: line)
    }
    /// V34.2: hetzelfde gebaar, maar `intussen` gebeurt terwijl de vinger nog op het scherm ligt (foto, thuisknop, link van buiten).
    func speel(file: StaticString = #filePath, line: UInt = #line, intussen: () throws -> Void) throws {
        final class Uitslag: @unchecked Sendable { let klaar = DispatchSemaphore(value: 0); var gelukt = false; var fout: NSError? }
        struct Doos: @unchecked Sendable { let speel: () -> (Bool, NSError?) }
        let uitslag = Uitslag(), doos = Doos(speel: try opname())
        DispatchQueue.global(qos: .userInteractive).async { (uitslag.gelukt, uitslag.fout) = doos.speel(); uitslag.klaar.signal() }
        try intussen()
        let eind = Date().addingTimeInterval(20)
        while uitslag.klaar.wait(timeout: .now()) != .success {
            guard Date() < eind else { return XCTFail("het gebaar kwam niet af", file: file, line: line) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(uitslag.gelukt, "het gebaar kon niet worden afgespeeld: \(uitslag.fout?.localizedDescription ?? "onbekend")", file: file, line: line)
    }
    private func opname() throws -> () -> (Bool, NSError?) {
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
        return {
            var fout: NSError?
            let gelukt = withUnsafeMutablePointer(to: &fout) { unsafeBitCast(opname.method(for: speelAf), to: Speel.self)(opname, speelAf, $0) }
            return (gelukt, fout)
        }
    }
}

// MARK: - Gereedschap

class V341Robot: XCTestCase {
    var server: Proefserver!
    @MainActor lazy var app = XCUIApplication()

    enum Scherm: String { case pagina, overzicht, geen }
    @MainActor var balk: XCUIElement { app.otherElements["phone.bar"].firstMatch }
    @MainActor var adres: XCUIElement { app.descendants(matching: .any)["phone.address"].firstMatch }
    @MainActor var tabsknop: XCUIElement { app.buttons["phone.tabs"].firstMatch }
    @MainActor var klaarknop: XCUIElement { app.buttons["tabGrid.done"].firstMatch }
    @MainActor var kaarten: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "tabGrid.card") }
    @MainActor func kaart(_ naam: String) -> XCUIElement { kaarten.containing(NSPredicate(format: "label == %@", "Close " + naam)).firstMatch }
    @MainActor func kop(_ naam: String) -> XCUIElement { app.staticTexts["Dit is " + naam].firstMatch }

    /// Start de app met deze tabs in de losse testopslag en wacht tot de gekozen tab er staat.
    /// V34.2: `vast` = vastgezette tabs, `ruimtes` = in welke Space elke tab staat (0 = de eerste); de Space van `gekozen` is actief.
    @MainActor func start(_ namen: [String], gekozen: Int = 0, vast: Set<Int> = [], ruimtes: [Int] = [], extra: [String] = [], balkBlijft: Bool = true, file: StaticString = #filePath, line: UInt = #line) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Alleen voor de balk van de iPhone")
        continueAfterFailure = false; executionTimeAllowance = 180
        let server = try Proefserver()
        self.server = server
        addTeardownBlock { server.stop(); await MainActor.run { XCUIDevice.shared.orientation = .portrait } }
        XCUIDevice.shared.orientation = .portrait

        struct Tab: Encodable { let id = UUID(); let url: URL; let title: String; var pinned: Bool?; var spaceID: UUID? }
        struct Tabs: Encodable { let tabs: [Tab]; let selectedID: UUID }
        struct Ruimte: Encodable { let id = UUID(); let name: String, symbol = "star.fill", color: String }
        let spaces = zip(["Thuis", "Werk", "Muziek"], ["blue", "green", "red"]).prefix((ruimtes.max() ?? 0) + 1).map { Ruimte(name: $0, color: $1) }
        let tabs = namen.enumerated().map { Tab(url: server.url($1), title: $1, pinned: vast.contains($0) ? true : nil, spaceID: ruimtes.isEmpty ? nil : spaces[ruimtes[$0]].id) }
        let aantal = namen.indices.filter { ruimtes.isEmpty || vast.contains($0) || ruimtes[$0] == ruimtes[gekozen] }.count
        let opslag = try JSONEncoder().encode(Tabs(tabs: tabs, selectedID: tabs[gekozen].id)).base64EncodedString()
        app.launchArguments = ["--uitesting", "--live-pages", "--skip-onboarding", "-phoneSimpleBarV29", "YES", "-phoneMediaStripV29", "NO",
                               "-animationSpeedV16", "1.6", "-powerAnimationsOffV27", "NO", "-browserTabsV10", "<data>\(opslag)</data>"] + extra
        // V34.4: niets overhouden van een vorige test. "Save for Later" heet anders ineens "Remove from Later".
        for sleutel in ["laterV343", "bookmarksV15"] where !extra.contains("-" + sleutel) { app.launchArguments += ["-" + sleutel, "<data></data>"] }
        if !ruimtes.isEmpty {
            app.launchArguments += ["-browserSpacesV26", "<data>\(try JSONEncoder().encode(spaces).base64EncodedString())</data>", "-activeSpaceV26", spaces[ruimtes[gekozen]].id.uuidString]
        }
        // De laadbalk beweegt zolang er iets laadt; daar hoeft XCUITest niet op te wachten (dat duurt anders tot een minuut per tik).
        let geduld = NSSelectorFromString("setIdleAnimationWaitEnabled:")
        if app.responds(to: geduld) {
            typealias Zet = @convention(c) (NSObject, Selector, Bool) -> Void
            unsafeBitCast(app.method(for: geduld), to: Zet.self)(app, geduld, false)
        }
        app.launch(); if balkBlijft { nogEensAlsDatMoet(aantal) }
        guard balkBlijft else { wacht("De pagina hoort te openen", tot: 30, file: file, line: line) { kop(namen[gekozen]).exists }; return }
        staatVoor(namen[gekozen], "na het starten", tot: 30, file: file, line: line)
        XCTAssertEqual(tabsknop.label, "\(aantal) tabs", file: file, line: line)
    }

    /// V34.2: de eerste start na het installeren krijgt van de simulator soms de testinstellingen niet mee (dan staan er andere tabs).
    @MainActor func nogEensAlsDatMoet(_ aantal: Int) {
        if tabsknop.waitForExistence(timeout: 10), tabsknop.label != "\(aantal) tabs" { app.terminate(); app.launch() }
    }

    /// Kijkt steeds opnieuw tot het klopt. Zo niet, dan staat in de melding wat er wél te zien was.
    @MainActor @discardableResult
    func wacht(_ wat: String, tot seconden: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line, _ klopt: () -> Bool) -> Bool {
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
    /// Opent het paginamenu; geeft de lijst terug.
    @MainActor @discardableResult func openMenu(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        app.buttons["phone.menu"].tap()
        let lijst = app.descendants(matching: .any)["phone.menu.list"].firstMatch
        XCTAssertTrue(lijst.waitForExistence(timeout: 8), "Het menu hoort open te gaan", file: file, line: line); return lijst
    }
    /// Zoekt een regel in het open menu, en scrolt ernaartoe als dat nodig is. In de lijst zelf: de onzichtbare sneltoetsen heten hetzelfde.
    @MainActor func regel(_ naam: String, in lijst: XCUIElement) -> XCUIElement {
        let knop = lijst.buttons[naam].firstMatch
        for _ in 0..<8 where !(knop.exists && knop.isHittable && knop.frame.maxY < app.frame.maxY - 30) { lijst.swipeUp(velocity: 700) }
        return knop
    }
    /// Kiest een regel uit het paginamenu.
    @MainActor func menu(_ naam: String, file: StaticString = #filePath, line: UInt = #line) {
        let lijst = openMenu(file: file, line: line), knop = regel(naam, in: lijst)
        XCTAssertTrue(knop.exists, "\(naam) hoort in het menu te staan", file: file, line: line); XCTAssertTrue(knop.isEnabled, "\(naam) hoort te kunnen", file: file, line: line); knop.tap()
        wacht("Het menu hoort dicht te gaan", file: file, line: line) { !lijst.exists }
    }
    /// De balk blijft onder het overzicht in de schermboom staan (ook als "aanraakbaar"); het overzicht zelf is er alleen als het open is.
    @MainActor func scherm() -> Scherm { klaarknop.exists ? .overzicht : tabsknop.exists && tabsknop.isHittable ? .pagina : .geen }
    /// Wacht tot alles stilstaat met precies één scherm, en zegt welk.
    @MainActor @discardableResult
    func rust(_ na: String, file: StaticString = #filePath, line: UInt = #line) -> Scherm {
        var vorige = Scherm.geen
        wacht("\(na): er hoort precies één scherm te staan (pagina of overzicht)", file: file, line: line) {
            let nu = scherm(); defer { vorige = nu }
            return nu == vorige && (nu == .pagina || nu == .overzicht)
        }
        return vorige
    }
    @MainActor func verwacht(_ doel: Scherm, _ na: String, file: StaticString = #filePath, line: UInt = #line) {
        // Openen begint pas als het gebaar verwerkt is, dus daarop wachten; dat er niets gebeurt, zie je aan een scherm dat blijft staan.
        if doel == .overzicht { wacht("\(na) hoort het overzicht open te gaan", tot: 5, file: file, line: line) { scherm() == doel }; return }
        XCTAssertEqual(rust(na, file: file, line: line).rawValue, doel.rawValue, "\(na). Te zien was: \(toestand())", file: file, line: line)
    }
    /// Staat deze tab er echt? Het adres in de pil én de pagina zelf moeten kloppen, en je moet erbij kunnen.
    @MainActor func staatVoor(_ naam: String, _ na: String, tot: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        wacht("\(na) hoort tab \(naam) er te staan", tot: tot, file: file, line: line) {
            adres.exists && adres.label == "Address, " + Proefserver.host(naam) && kop(naam).exists && kop(naam).isHittable && scherm() == .pagina
        }
    }
    /// Na al het geweld: gaat het overzicht nog gewoon open en dicht, en staat dezelfde tab er weer?
    @MainActor func reageert(_ naam: String, _ na: String, file: StaticString = #filePath, line: UInt = #line) {
        if rust(na, file: file, line: line) == .overzicht { klaarknop.tap() }
        staatVoor(naam, na, file: file, line: line)
        tabsknop.tap(); verwacht(.overzicht, "\(na), daarna een tik op de tabsknop", file: file, line: line)
        klaarknop.tap(); staatVoor(naam, "\(na), daarna open en dicht,", file: file, line: line)
    }
    // MARK: Gebaren

    @MainActor func midden(_ e: XCUIElement) -> CGPoint { CGPoint(x: e.frame.midX, y: e.frame.midY) }
    /// Omhoog over de adrespil: zoveel punten in zoveel seconden, eventueel schuin of met stilhouden aan het eind.
    @MainActor func omhoog(_ hoogte: CGFloat, in duur: TimeInterval, opzij: CGFloat = 0, vast: TimeInterval = 0) throws {
        let begin = midden(adres), eind = CGPoint(x: begin.x + opzij, y: begin.y - hoogte)
        var vinger = Vinger()
        vinger.sleep(begin, [(eind, duur)] + (vast > 0 ? [(eind, vast)] : []))
        try vinger.speel()
    }
    @MainActor func openOverzicht(file: StaticString = #filePath, line: UInt = #line) throws {
        try omhoog(90, in: 0.09); verwacht(.overzicht, "Na een snelle veeg omhoog", file: file, line: line)
    }
    /// Een link uit een andere app, terwijl JoeToep al draait.
    @MainActor func linkVanBuiten(_ url: URL) {
        let veilig = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        XCUIDevice.shared.system.open(URL(string: "joetoep://open?url=" + veilig)!)
        // Sommige iOS-versies vragen eerst of JoeToep open mag.
        let vraag = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Open"]
        if app.state != .runningForeground, vraag.waitForExistence(timeout: 2) { vraag.tap() }
    }
    // MARK: Beeld

    /// Het scherm onder de statusbalk in grijs, één waarde per punt, om twee momenten te vergelijken.
    @MainActor func foto() -> [UInt8] {
        let beeld = XCUIScreen.main.screenshot().image, b = Int(beeld.size.width), h = Int(beeld.size.height), statusbalk = 62
        var grijs = [UInt8](repeating: 0, count: b * h)
        grijs.withUnsafeMutableBytes { ruimte in
            let doek = CGContext(data: ruimte.baseAddress, width: b, height: h, bitsPerComponent: 8, bytesPerRow: b, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            if let plaat = beeld.cgImage { doek?.draw(plaat, in: CGRect(x: 0, y: 0, width: b, height: h)) }
        }
        return Array(grijs.dropFirst(statusbalk * b))
    }
    func verschil(_ a: [UInt8], _ b: [UInt8]) -> Int { a.count == b.count ? zip(a, b).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 12 ? 1 : 0) } : .max }
    /// V34.2: een foto bij de testuitslag bewaren, om zelf te bekijken.
    @MainActor func plaat(_ naam: String) {
        let plaat = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); plaat.name = naam; plaat.lifetime = .keepAlways; add(plaat)
    }
    /// Een foto zodra er niets meer beweegt (schuifbalkje weg, animaties klaar).
    @MainActor func rustigeFoto(tot seconden: TimeInterval = 10) -> [UInt8] {
        var vorige = foto()
        wacht("Het beeld hoort stil te worden", tot: seconden) { let nu = foto(); defer { vorige = nu }; return verschil(nu, vorige) == 0 }
        return vorige
    }
    @MainActor func zelfdeBeeld(_ voor: [UInt8], _ na: String, file: StaticString = #filePath, line: UInt = #line) {
        var over = Int.max
        let eind = Date().addingTimeInterval(4)
        repeat { over = min(over, verschil(foto(), voor)) } while over > 40 && Date() < eind
        XCTAssertLessThanOrEqual(over, 40, "\(na): de pagina hoort weer precies te staan zoals ze stond; \(over) punten zijn anders", file: file, line: line)
    }
}
#endif
