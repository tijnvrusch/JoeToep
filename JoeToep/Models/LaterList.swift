// V34.3 — "Voor later": video's en artikelen die je bewaart om straks te bekijken of te lezen. De bovenste is aan de beurt.
// Alleen de regels, zonder scherm of opslag; zie BrowserLibrary voor het bewaren.
import Foundation

struct LaterItem: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var url: URL
    var added = Date()
    /// Wanneer je hem opende of uitkeek; nil = nog te doen.
    var opened: Date?
}

struct LaterList: Equatable, Sendable {
    private(set) var items: [LaterItem] = []
    static let limit = 500
    /// Wat je al opende verdwijnt vanzelf.
    static let keepsOpened: TimeInterval = 30 * 86_400

    init(_ items: [LaterItem] = []) { self.items = items }
    var waiting: [LaterItem] { items.filter { $0.opened == nil } }
    /// Laatst geopend bovenaan.
    var done: [LaterItem] { items.filter { $0.opened != nil }.sorted { ($0.opened ?? .distantPast) > ($1.opened ?? .distantPast) } }

    typealias Same = (URL, URL) -> Bool
    func item(for url: URL, same: Same) -> LaterItem? { items.first { same($0.url, url) } }

    /// Achteraan in de rij. Stond hij er al, dan blijft hij op zijn plek; had je hem al geopend, dan komt hij weer achteraan.
    /// Geeft false als er niets veranderde.
    @discardableResult mutating func add(title: String, url: URL, now: Date = Date(), same: Same) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        if let i = items.firstIndex(where: { same($0.url, url) }) {
            guard items[i].opened != nil else { return false }
            var item = items.remove(at: i)
            item.opened = nil; item.added = now; if !title.isEmpty { item.title = title }
            items.append(item)
            return true
        }
        items.append(LaterItem(title: title, url: url, added: now))
        trim(now: now)
        return true
    }
    mutating func remove(_ id: UUID) { items.removeAll { $0.id == id } }
    mutating func setOpened(_ id: UUID, _ date: Date?) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].opened = date
    }
    mutating func clearOpened() { items.removeAll { $0.opened != nil } }
    /// Slepen in de lijst: posities gelden voor wat nog te doen is.
    mutating func moveWaiting(from source: IndexSet, to target: Int) {
        var list = waiting
        let moving = source.filter { list.indices.contains($0) }.map { list[$0] }
        guard !moving.isEmpty else { return }
        let before = source.filter { $0 < target }.count
        for i in source.sorted(by: >) where list.indices.contains(i) { list.remove(at: i) }
        list.insert(contentsOf: moving, at: min(max(target - before, 0), list.count))
        items = list + items.filter { $0.opened != nil }
    }
    mutating func trim(now: Date = Date()) {
        items.removeAll { item in item.opened.map { now.timeIntervalSince($0) > Self.keepsOpened } ?? false }
        // Vol: eerst weg wat je al opende (oudste eerst), nooit stilletjes iets dat je nog wilde zien.
        while items.count > Self.limit, let oldest = done.last { remove(oldest.id) }
    }
    /// De volgende die aan de beurt is, zonder de pagina waar je nu bent.
    func next(after current: URL?, same: Same, where fits: (URL) -> Bool = { _ in true }) -> LaterItem? {
        waiting.first { item in fits(item.url) && !(current.map { same($0, item.url) } ?? false) }
    }
}

/// Wanneer JoeToep na een video zelf verdergaat met de volgende uit de lijst.
enum LaterPlayback {
    static let key = "laterPlaysNextV343"
    static func enabled(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }
    /// Een afspeellijst van YouTube (`list=`) gaat zelf verder; Shorts en livestreams tellen niet.
    static func finishes(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.path == "/watch" else { return false }
        return !(parts.queryItems ?? []).contains { $0.name == "list" && !($0.value ?? "").isEmpty }
    }
}
