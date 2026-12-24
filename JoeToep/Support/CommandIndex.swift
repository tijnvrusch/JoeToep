import Foundation

/// V32 — voorbereide geschiedenis en bladwijzers voor de zoekbalk. Eén keer opbouwen bij het openen; daarna kost elke
/// toetsaanslag alleen nog het vergelijken. Het laatste antwoord blijft bewaard, want SwiftUI vraagt de lijst vaker op.
@MainActor
final class CommandIndex: ObservableObject {
    private var pages: [RankedPage] = []
    private var sites: [(host: String, visits: Double)] = []
    private var last: (query: String, limit: Int, result: [RankedPage])?

    func rebuild(_ library: BrowserLibrary = .shared, now: Date = Date()) {
        var byKey: [String: RankedPage] = [:], hosts: [String: Double] = [:]
        for item in library.history {
            guard let key = SiteName.pageKey(item.url) else { continue }
            let w = CommandRanking.weight(of: item.date, now: now)
            hosts[CommandRanking.bareHost(item.url), default: 0] += w
            if byKey[key] == nil { byKey[key] = RankedPage(title: item.title, url: item.url, visits: w) } else { byKey[key]!.visits += w }
        }
        for item in library.bookmarks {
            guard let key = SiteName.pageKey(item.url) else { continue }
            if byKey[key] == nil { byKey[key] = RankedPage(title: item.title, url: item.url, bookmarked: true) } else { byKey[key]!.bookmarked = true }
        }
        pages = Array(byKey.values); sites = hosts.map { ($0.key, $0.value) }; last = nil
    }
    func top(_ query: String, limit: Int) -> [RankedPage] {
        if let last, last.query == query, last.limit == limit { return last.result }
        let result = CommandRanking.top(query, in: pages, limit: limit)
        last = (query, limit, result); return result
    }
    func completion(_ typed: String) -> String? { CommandRanking.completion(typed, sites: sites) }
}

/// V32 — zoeksuggesties tijdens het typen. Zonder cookies, niet in privétabs, uit te zetten.
@MainActor
final class SearchSuggestions: ObservableObject {
    static let key = "commandBarLiveSuggestionsV32"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    @Published private(set) var items: [String] = []
    private(set) var query = ""
    private var task: Task<Void, Never>?
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.timeoutIntervalForRequest = 3
        return URLSession(configuration: c)
    }()

    static func url(_ query: String, platform: MediaPlatform, engine: SearchEngine) -> URL? {
        var c: URLComponents?
        switch (platform, engine) {
        case (.youtube, _), (.youtubeMusic, _):
            c = URLComponents(string: "https://suggestqueries.google.com/complete/search")
            c?.queryItems = [.init(name: "client", value: "firefox"), .init(name: "oe", value: "utf-8"), .init(name: "ds", value: "yt"), .init(name: "q", value: query)]
        case (.web, .google):
            c = URLComponents(string: "https://suggestqueries.google.com/complete/search")
            c?.queryItems = [.init(name: "client", value: "firefox"), .init(name: "oe", value: "utf-8"), .init(name: "q", value: query)]
        case (.web, _):
            c = URLComponents(string: "https://duckduckgo.com/ac/")
            c?.queryItems = [.init(name: "q", value: query), .init(name: "type", value: "list")]
        default: return nil
        }
        return c?.url
    }
    func update(_ text: String, platform: MediaPlatform, engine: SearchEngine, allowed: Bool) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        task?.cancel()
        guard allowed, Self.enabled, q.count >= 2, q.count <= 80, !q.hasPrefix(">"), !q.contains("://"), !q.contains("@"),
              MediaPlatform.directURL(q) == nil, let url = Self.url(q, platform: platform, engine: engine) else { query = ""; items = []; return }
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, let (data, response) = try? await Self.session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200, !Task.isCancelled, let self else { return }
            let found = SearchSuggestParser.parse(data, query: q, limit: 4)
            self.query = q; self.items = found
        }
    }
    func stop() { task?.cancel(); items = []; query = "" }
}

/// V33 — zoeken in de bibliotheek met dezelfde regels als de zoekbalk. Elke regel wordt één keer voorbereid en bewaard,
/// zodat 3000 regels ook bij snel typen vlot blijven.
@MainActor
final class LibrarySearch {
    private var prepared: [UUID: RankedPage] = [:]
    func matches(_ id: UUID, title: String, url: URL?, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        let page: RankedPage
        if let known = prepared[id], known.title == title { page = known } else {
            page = RankedPage(title: title, url: url ?? URL(string: "about:blank")!); prepared[id] = page
        }
        return CommandRanking.score(q, page) != nil
    }
}

/// V34 — tabs zoeken in het overzicht: dezelfde regels als de zoekbalk, beste treffer eerst, ook pas gesloten tabs.
@MainActor
enum TabSearch {
    struct ClosedHit: Identifiable { let id: UUID, index: Int, title: String, host: String }
    private static let blank = URL(string: "about:blank")!
    static func tabs(_ query: String, in all: [BrowserTab]) -> [BrowserTab] {
        all.compactMap { tab -> (BrowserTab, Double)? in
            let title = [tab.customTitle, tab.fullTitle].compactMap { $0 }.joined(separator: " ")
            return CommandRanking.score(query, RankedPage(title: title, url: tab.currentURL ?? blank)).map { (tab, $0) }
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.lastActive > $1.0.lastActive }.map(\.0)
    }
    static func closed(_ query: String, in all: [SavedBrowserTab], limit: Int = 6) -> [ClosedHit] {
        all.enumerated().compactMap { index, saved -> (ClosedHit, Double)? in
            let title = saved.customTitle ?? saved.title ?? TabTitleSummarizer.fallbackTitle(for: saved.url)
            return CommandRanking.score(query, RankedPage(title: title, url: saved.url ?? blank)).map {
                (ClosedHit(id: saved.id, index: index, title: title, host: CommandRanking.bareHost(saved.url ?? blank)), $0)
            }
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.index < $1.0.index }.prefix(limit).map(\.0)
    }
}
