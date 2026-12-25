import Foundation

struct SavedBrowserTab: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var url: URL?
    /// V11: playback position to continue after relaunch (optional: V10 data stays readable).
    var time: Double? = nil
    var playing: Bool? = nil
    /// V13: last time the tab was opened or played (inactive tabs expire).
    var lastActive: Date? = nil
    /// V15: pinned tabs never expire; the title shows before the tab loads.
    var pinned: Bool? = nil
    var title: String? = nil
    /// V21: tabgroep (zijbalk/tabbalk), optioneel zodat oudere data leesbaar blijft.
    var groupID: UUID? = nil
    /// V26: in welke Space de tab staat (nil = de eerste Space; oudere data blijft leesbaar).
    var spaceID: UUID? = nil
    /// V29: zelfgekozen naam, en de pagina waarop de tab is vastgezet.
    var customTitle: String? = nil
    var pinnedURL: URL? = nil
}
struct SavedTabSession: Codable, Equatable {
    var tabs: [SavedBrowserTab]
    var selectedID: UUID
}
extension SavedTabSession {
    /// V34.2: één onleesbare tab of een ontbrekende keuze kost niet meer alle tabs.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tabs = try c.decode([SafeDecode.Item<SavedBrowserTab>].self, forKey: .tabs).compactMap(\.value)
        selectedID = (try? c.decode(UUID.self, forKey: .selectedID)) ?? tabs.first?.id ?? UUID()
    }
}

/// One atomic snapshot across open windows. After relaunch all saved tabs appear
/// in the first window, including tabs whose web views have not loaded yet.
@MainActor
final class TabSessionStore {
    static let shared = TabSessionStore(defaults: .standard)
    private let defaults: UserDefaults
    private let key = "browserTabsV10"
    private var claimed = false
    private var windows: [UUID: SavedTabSession] = [:]
    private var windowOrder: [UUID] = []
    init(defaults: UserDefaults) { self.defaults = defaults }
    // V29: gesloten tabs, apart van de open tabs.
    private let closedKey = "closedTabsV29"
    static let closedLimit = 60
    func loadClosed() -> [SavedBrowserTab] {
        let list = SafeDecode.list(SavedBrowserTab.self, defaults.data(forKey: closedKey)) ?? []
        return list.map(Self.sanitized).filter { $0.url != nil }
    }
    func saveClosed(_ tabs: [SavedBrowserTab]) { defaults.set(try? JSONEncoder().encode(tabs), forKey: closedKey) }
    static func restorable(_ url: URL?) -> URL? {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
              // Sign-in pages carry one-time tokens; never reopen them.
              !["accounts.google.com", "accounts.youtube.com"].contains(host) else { return nil }
        return url
    }
    /// V26: alleen de URL opschonen en ALLE andere velden behouden. Voorheen werd hier een nieuwe
    /// SavedBrowserTab opgebouwd zonder `groupID` (en later `spaceID`): na een herstart waren alle
    /// tabgroepen in de zijbalk leeg en stonden hun tabs weer los.
    static func sanitized(_ tab: SavedBrowserTab) -> SavedBrowserTab {
        var copy = tab
        copy.url = restorable(tab.url)
        copy.pinnedURL = restorable(tab.pinnedURL)
        copy.time = SafeDecode.seconds(tab.time)   // V34.2
        return copy
    }
    func restore(lifetime: TimeInterval? = nil, now: Date = Date()) -> SavedTabSession? {
        guard !claimed else { return nil }
        claimed = true
        guard let data = defaults.data(forKey: key),
              var saved = try? JSONDecoder().decode(SavedTabSession.self, from: data), !saved.tabs.isEmpty else { return nil }
        var seen = Set<UUID>()
        saved.tabs = saved.tabs.filter { seen.insert($0.id).inserted }.map(Self.sanitized)
        if let lifetime {
            let selected = saved.selectedID, all = saved.tabs
            saved.tabs = all.filter { $0.id == selected || $0.pinned == true || now.timeIntervalSince($0.lastActive ?? now) <= lifetime }
            // V34.2: wat hier verloopt komt bij Recently Closed, net als tijdens het gebruik (V28). Was de app langer dicht dan de
            // levensduur, dan verdwenen je tabs bij het openen zonder dat je ze kon terughalen.
            let kept = Set(saved.tabs.map(\.id)), gone = all.filter { !kept.contains($0.id) && $0.url != nil }
            if !gone.isEmpty {
                let ids = Set(gone.map(\.id)), last = { (t: SavedBrowserTab) in t.lastActive ?? now }
                saveClosed(Array((gone.sorted { last($0) > last($1) } + loadClosed().filter { !ids.contains($0.id) }).prefix(Self.closedLimit)))
            }
            if saved.tabs.isEmpty { return nil }
        }
        if !saved.tabs.contains(where: { $0.id == saved.selectedID }) { saved.selectedID = saved.tabs[0].id }
        return saved
    }
    func save(_ session: SavedTabSession, window: UUID) {
        if windows[window] == nil { windowOrder.append(window) }
        windows[window] = session
        let all = windowOrder.flatMap { windows[$0]?.tabs ?? [] }.map(Self.sanitized)
        // V22.3: de selectie van het EERSTE (hoofd)venster bewaren, niet van het venster dat toevallig als
        // laatste opsloeg (een extra venster zette anders na een herstart zijn eigen "Home"-tab voorop).
        let selection = windowOrder.first.flatMap { windows[$0]?.selectedID } ?? session.selectedID
        // V34.2: niets meer te bewaren (alleen privétabs open) → wissen; de oude lijst bleef anders staan.
        guard !all.isEmpty else { defaults.removeObject(forKey: key); return }
        guard let data = try? JSONEncoder().encode(SavedTabSession(tabs: all, selectedID: selection)) else { return }
        defaults.set(data, forKey: key)
    }
    /// V22.3: een (extra) venster is gesloten → zijn tabs niet meer bewaren (ze kwamen anders bij elke
    /// herstart terug als stapel "Home"-tabs). Het laatste venster wordt nooit vergeten: sluit je dat,
    /// dan blijven je tabs gewoon voor de volgende start bewaard.
    func forget(window: UUID) {
        guard windows[window] != nil, windows.count > 1 else { return }
        windows[window] = nil; windowOrder.removeAll { $0 == window }
        guard let first = windowOrder.first, let main = windows[first] else { return }
        save(main, window: first)
    }
    /// V22.3: alle vensters dicht (app blijft open op de Mac): bewaarde tabs blijven staan, en een nieuw
    /// venster mag ze weer ophalen (anders begon dat met één lege tab — en deelde dat via de sync).
    func releaseWindows() { windows = [:]; windowOrder = []; claimed = false }
    func clear() { defaults.removeObject(forKey: key); defaults.removeObject(forKey: closedKey); claimed = false; windows = [:]; windowOrder = [] }
}
