// V29 — Pure logica achter de nieuwe Arc/Cra-functies (alleen Foundation; ook op Linux getest).
import Foundation

/// Webadressen vergelijken en inkorten.
enum SiteName {
    /// "www.example.co.uk" → "example.co.uk". Genoeg om tabs per site te groeperen.
    static func site(_ url: URL?) -> String? {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let parts = host.split(separator: ".").map(String.init)
        guard parts.count > 2, Int(parts.last!) == nil else { return host }   // localhost, example.com of een IP-adres
        let second: Set<String> = ["co", "com", "org", "net", "gov", "ac", "edu"]
        let keep = parts.last!.count == 2 && second.contains(parts[parts.count - 2]) ? 3 : 2
        return parts.suffix(keep).joined(separator: ".")
    }
    /// Leesbare naam: "youtube.com" → "YouTube", "nos.nl" → "Nos".
    static func label(_ site: String) -> String {
        let known = ["youtube.com": "YouTube", "github.com": "GitHub", "google.com": "Google", "wikipedia.org": "Wikipedia", "soundcloud.com": "SoundCloud"]
        if let name = known[site] { return name }
        let first = site.split(separator: ".").first.map(String.init) ?? site
        return Int(first) != nil ? site : first.prefix(1).uppercased() + first.dropFirst()
    }
    /// Zelfde pagina, los van #anker en een afsluitende schuine streep.
    static func pageKey(_ url: URL?) -> String? {
        guard let url, var c = URLComponents(url: url, resolvingAgainstBaseURL: false), ["http", "https"].contains(c.scheme?.lowercased() ?? "") else { return nil }
        c.fragment = nil
        if c.path.count > 1, c.path.hasSuffix("/") { c.path.removeLast() }
        if c.path == "/" { c.path = "" }
        c.host = c.host?.lowercased(); c.scheme = c.scheme?.lowercased()
        return c.string
    }
}

/// Eén tab zoals de opruimlogica hem ziet.
struct TidyTab: Equatable, Sendable {
    var id: UUID
    var url: URL?
    var lastActive: Date = .distantPast
}

enum TidyLogic {
    /// Losse tabs per site bundelen (minstens `minimum` per site), in de volgorde waarin de sites staan.
    static func groups(_ tabs: [TidyTab], minimum: Int = 2) -> [(site: String, ids: [UUID])] {
        var order: [String] = [], members: [String: [UUID]] = [:]
        for tab in tabs {
            guard let site = SiteName.site(tab.url) else { continue }
            if members[site] == nil { order.append(site) }
            members[site, default: []].append(tab.id)
        }
        return order.compactMap { site in members[site]!.count >= max(2, minimum) ? (site, members[site]!) : nil }
    }
    /// Dubbele pagina's: houdt `keep` (de huidige tab) of anders de laatst gebruikte; geeft de rest terug.
    static func duplicates(_ tabs: [TidyTab], keep: UUID?) -> [UUID] {
        var byPage: [String: [TidyTab]] = [:]
        for tab in tabs { if let key = SiteName.pageKey(tab.url) { byPage[key, default: []].append(tab) } }
        var close = Set<UUID>()
        for same in byPage.values where same.count > 1 {
            let winner = same.first { $0.id == keep } ?? same.max { $0.lastActive < $1.lastActive }!
            for tab in same where tab.id != winner.id { close.insert(tab.id) }
        }
        return tabs.map(\.id).filter(close.contains)
    }
}

/// "Deze site opent altijd in die Space" (Arc: Air Traffic Control).
struct SiteRule: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var site: String
    var spaceID: UUID
}
enum SiteRules {
    static let key = "siteRulesV29"
    static func load(_ d: UserDefaults = .standard) -> [SiteRule] {
        SafeDecode.list(SiteRule.self, d.data(forKey: key)) ?? []
    }
    static func save(_ rules: [SiteRule], _ d: UserDefaults = .standard) { d.set(try? JSONEncoder().encode(rules), forKey: key) }
    /// Wat de gebruiker intypt ("https://www.NOS.nl/nieuws") → "nos.nl".
    static func clean(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let url = URL(string: text.contains("://") ? text : "https://" + text)
        var host = url?.host ?? text
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }
    /// De meest precieze regel wint (music.youtube.com vóór youtube.com).
    static func space(for url: URL?, in rules: [SiteRule]) -> UUID? {
        guard let host = url?.host?.lowercased() else { return nil }
        return rules.filter { !$0.site.isEmpty && (host == $0.site || host.hasSuffix("." + $0.site)) }.max { $0.site.count < $1.site.count }?.spaceID
    }
}

/// "w otters" → Wikipedia doorzoeken. `%s` in het adres is de zoekterm.
struct SearchShortcut: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var keyword: String
    var name: String
    var template: String
    func url(for query: String) -> URL? {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        guard let q = query.addingPercentEncoding(withAllowedCharacters: allowed), template.contains("%s"),
              let url = URL(string: template.replacingOccurrences(of: "%s", with: q)), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }
}
enum SearchShortcuts {
    static let key = "searchShortcutsV29"
    static let defaults: [SearchShortcut] = [
        SearchShortcut(keyword: "g", name: "Google", template: "https://www.google.com/search?q=%s"),
        SearchShortcut(keyword: "w", name: "Wikipedia", template: "https://en.wikipedia.org/w/index.php?search=%s"),
        SearchShortcut(keyword: "gh", name: "GitHub", template: "https://github.com/search?q=%s"),
        SearchShortcut(keyword: "r", name: "Reddit", template: "https://www.reddit.com/search/?q=%s"),
        SearchShortcut(keyword: "m", name: "Maps", template: "https://www.google.com/maps/search/%s"),
        SearchShortcut(keyword: "img", name: "Images", template: "https://www.google.com/search?udm=2&q=%s"),
        SearchShortcut(keyword: "tr", name: "Translate", template: "https://translate.google.com/?sl=auto&tl=en&text=%s"),
    ]
    static func load(_ d: UserDefaults = .standard) -> [SearchShortcut] {
        SafeDecode.list(SearchShortcut.self, d.data(forKey: key)) ?? defaults
    }
    static func save(_ list: [SearchShortcut], _ d: UserDefaults = .standard) { d.set(try? JSONEncoder().encode(list), forKey: key) }
    /// Alleen met een spatie én een zoekterm erachter: "w" of "gh" los blijft een gewone zoekopdracht.
    static func match(_ text: String, in list: [SearchShortcut]) -> (shortcut: SearchShortcut, query: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let space = trimmed.firstIndex(of: " ") else { return nil }
        let word = trimmed[..<space].lowercased(), query = trimmed[space...].trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, let hit = list.first(where: { !$0.keyword.isEmpty && $0.keyword.lowercased() == word }) else { return nil }
        return (hit, query)
    }
}

enum LinkFormat {
    /// [titel](adres), met haakjes die de opmaak zouden breken onschadelijk gemaakt.
    static func markdown(title: String, url: URL) -> String {
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for c in ["\\", "[", "]"] { name = name.replacingOccurrences(of: c, with: "\\" + c) }
        let link = url.absoluteString.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        return "[\(name.isEmpty ? url.host ?? link : name)](\(link))"
    }
}

/// Notitie bij een pagina (of de hele site).
struct PageNote: Codable, Equatable, Identifiable, Sendable {
    var id: String          // SiteName.pageKey
    var title: String
    var url: URL
    var text: String
    var changed: Date
}
enum PageNotes {
    static let key = "pageNotesV29"
    static func load(_ d: UserDefaults = .standard) -> [PageNote] {
        SafeDecode.list(PageNote.self, d.data(forKey: key)) ?? []
    }
    static func save(_ notes: [PageNote], _ d: UserDefaults = .standard) { d.set(try? JSONEncoder().encode(notes), forKey: key) }
    /// Tekst bijwerken; leeg = notitie weg. Nieuwste vooraan.
    static func setting(_ text: String, title: String, url: URL, in notes: [PageNote], now: Date = Date()) -> [PageNote] {
        guard let id = SiteName.pageKey(url) else { return notes }
        let rest = notes.filter { $0.id != id }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return rest }
        return [PageNote(id: id, title: title, url: url, text: text, changed: now)] + rest
    }
}

/// Wat doet een veeg over de adresbalk op de iPhone?
enum BarSwipe: Equatable {
    case none, nextTab, previousTab, overview
    static func decide(dx: Double, dy: Double, predictedX: Double, predictedY: Double = 0) -> BarSwipe {
        if dy < -34 || (dy < -12 && predictedY < -70), abs(dy) > abs(dx) * 1.2 { return .overview }
        guard abs(dx) > abs(dy) * 1.2 else { return .none }
        if dx < -50 || (dx < -12 && predictedX < -120) { return .nextTab }
        if dx > 50 || (dx > 12 && predictedX > 120) { return .previousTab }
        return .none
    }
}

enum FileNames {
    /// Veilige bestandsnaam, en "foto 2.jpg" als "foto.jpg" al bestaat.
    static func unique(_ suggested: String, exists: (String) -> Bool) -> String {
        var name = suggested.components(separatedBy: CharacterSet(charactersIn: "/\\:\0").union(.newlines)).joined(separator: "-")
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.controlCharacters))
        if name.isEmpty { name = "download" }
        // V34.2: de schijf telt anders dan wij: hooguit 255 tekens met losse accenten, en één emoji telt soms voor elf.
        // Een lange naam met veel accenten of emoji was niet weg te schrijven, dus mislukte de download.
        func size(_ s: String) -> Int { s.decomposedStringWithCanonicalMapping.utf16.count }
        if name.count > 150 || size(name) > 240 {
            let ext = (name as NSString).pathExtension, end = ext.isEmpty || ext.count > 8 ? "" : "." + ext
            var stem = name.count > 150 ? String(name.prefix(140)) : String(name.dropLast(end.count))
            while size(stem + end) > 240, stem.count > 1 { stem.removeLast() }
            name = stem + end
        }
        guard exists(name) else { return name }
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        var n = 2
        while exists(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)") { n += 1 }
        return ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
    }
}

/// V29.2 — Vegen tussen Spaces dat je vingers volgt (trackpad op de Mac, aanraken op iPhone/iPad).
/// De inhoud schuift mee met weerstand; bij loslaten voorbij de drempel (of met genoeg vaart) wordt gewisseld.
struct SpaceSwipe: Equatable, Sendable {
    private(set) var x = 0.0, y = 0.0
    var threshold = 70.0
    mutating func begin() { x = 0; y = 0 }
    mutating func track(dx: Double, dy: Double) { x += dx; y += dy }
    /// Duidelijk opzij (en niet schuin scrollen).
    var isHorizontal: Bool { abs(x) > 8 && abs(x) > abs(y) * 1.5 }
    var passedThreshold: Bool { isHorizontal && abs(x) >= threshold }
    /// V29.3: breedte van één pagina (zijbalk/overzicht). > 0 = de buur-Space schuift er echt naast mee
    /// (1-op-1 met je vingers, pas voorbij een hele pagina stroef); 0 = oude gedrag met alleen weerstand.
    var pageWidth = 0.0
    /// Hoe ver de inhoud meeschuift: eerst gewoon mee, daarna steeds stroever (nooit verder dan `limit`).
    var offset: Double {
        guard isHorizontal else { return 0 }
        guard pageWidth > 0 else { return Self.rubber(x, limit: 110) }
        let d = abs(x), sign: Double = x < 0 ? -1 : 1
        return d <= pageWidth ? x : sign * (pageWidth + Self.rubber(d - pageWidth, limit: 36))
    }
    /// V29.3: drempel bij pagina's: ruim een kwart pagina (tussen 56 en 120 punten).
    static func pageThreshold(_ width: Double) -> Double { min(120, max(56, width * 0.28)) }
    static func rubber(_ value: Double, limit: Double) -> Double {
        guard limit > 0 else { return 0 }
        let d = abs(value)
        return (value < 0 ? -1 : 1) * limit * (1 - 1 / (d / limit * 0.9 + 1))
    }
    /// +1 = volgende Space (vingers naar links), −1 = vorige, 0 = terugveren.
    func finish(velocityX: Double = 0) -> Int {
        guard isHorizontal else { return 0 }
        if pageWidth > 0 {
            // V29.3: zoals bij iOS-pagina's: waar zou de veeg uitkomen met deze vaart? Voorbij de halve pagina = wisselen.
            // Terugzwaaien (vaart tegen de veeg in) wint altijd.
            // Een korte, snelle flick (> 550 pt/s) telt altijd, net als bij iOS-pagina's.
            let projected = x + velocityX * 0.2
            if x < -12 && velocityX < 250 && (x <= -threshold || projected <= -pageWidth * 0.5 || (x < -20 && velocityX < -550)) { return 1 }
            if x > 12 && velocityX > -250 && (x >= threshold || projected >= pageWidth * 0.5 || (x > 20 && velocityX > 550)) { return -1 }
            return 0
        }
        if x <= -threshold || (x < -20 && velocityX < -600) { return 1 }
        if x >= threshold || (x > 20 && velocityX > 600) { return -1 }
        return 0
    }
    /// V29.3: beginvaart voor de veer na het loslaten, als deel van de resterende afstand per seconde
    /// (wat SwiftUI's `initialVelocity` verwacht). `remaining` = afstand tot de eindplek; nooit negatief.
    static func springVelocity(_ velocity: Double, remaining: Double) -> Double {
        guard abs(remaining) > 0.5 else { return 0 }
        return min(30, max(0, -velocity / remaining))
    }
}
