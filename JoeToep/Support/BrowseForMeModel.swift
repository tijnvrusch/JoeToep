// V31 — "Browse for Me": ophalen en samenvoegen (het rekenwerk staat in Models/BrowseForMe.swift).
// Zoekt via DuckDuckGo, leest hooguit vijf pagina's zonder cookies en vat ze op het apparaat samen: met Apple
// Intelligence als die er is, anders met de ingebouwde methode. Je vraag gaat alleen naar de zoekmachine.
import Foundation

@MainActor
final class BrowseForMeModel: ObservableObject {
    enum Phase: Equatable { case searching, reading(Int, Int), writing, done, failed(String) }
    @Published private(set) var phase: Phase = .searching
    @Published private(set) var report: BrowseForMe.Report?
    @Published private(set) var sources: [BrowseForMe.Source] = []
    @Published private(set) var usedAppleIntelligence = false
    private var task: Task<Void, Never>?

    /// Geen cookies, geen cache: de sites herkennen je niet.
    nonisolated private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8; config.timeoutIntervalForResource = 12
        config.httpShouldSetCookies = false; config.httpCookieAcceptPolicy = .never
        config.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15"]
        return URLSession(configuration: config)
    }()
    nonisolated private static func html(_ url: URL) async -> String? {
        guard let (data, response) = try? await session.data(from: url), let http = response as? HTTPURLResponse, http.statusCode == 200,
              (http.mimeType ?? "").contains("html"), data.count < 6_000_000 else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    func run(_ query: String) {
        task?.cancel()
        report = nil; sources = []; usedAppleIntelligence = false; phase = .searching
        task = Task { [weak self] in
            guard let url = BrowseForMe.searchURL(query), let results = await Self.html(url) else {
                if !Task.isCancelled { self?.phase = .failed("The search could not be reached. Check your connection and try again.") }
                return
            }
            let hits = BrowseForMe.hits(fromResults: results)
            guard !Task.isCancelled, let self else { return }
            guard !hits.isEmpty else { self.phase = .failed("No readable results for this question."); return }
            self.sources = hits.map { BrowseForMe.Source(hit: $0, page: nil) }
            self.phase = .reading(0, hits.count)
            var read = 0
            await withTaskGroup(of: (Int, PageContent?).self) { group in
                for (index, hit) in hits.enumerated() {
                    group.addTask { (index, await Self.html(hit.url).map { BrowseForMe.page(fromHTML: $0, url: hit.url) }) }
                }
                for await (index, page) in group where !Task.isCancelled {
                    read += 1
                    self.sources[index].page = page
                    self.phase = .reading(read, hits.count)
                }
            }
            guard !Task.isCancelled else { return }
            self.phase = .writing
            let all = self.sources
            var result = await Task.detached(priority: .userInitiated) { BrowseForMe.report(query: query, sources: all) }.value
            if V26Prefs.assistantAppleIntelligence(), PageAssistantModel.appleIntelligenceAvailable,
               let text = await PageAssistantModel.appleAnswer(query, over: BrowseForMe.combined(query: query, sources: all)), !text.isEmpty {
                // Wat het model al zei niet nog eens als punt eronder.
                if !result.lead.isEmpty { result.points.removeAll { BrowseForMe.similar($0.text, text) } }
                result.lead = text; self.usedAppleIntelligence = true
            }
            guard !Task.isCancelled else { return }
            self.report = result
            self.phase = result.lead.isEmpty ? .failed("The pages had no text that answers this.") : .done
        }
    }
    func cancel() { task?.cancel() }
}
