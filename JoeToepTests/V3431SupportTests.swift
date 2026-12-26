#if os(macOS)
import AVFoundation
import XCTest
@testable import JoeToep

/// V34.3.1 — onderdelen achter de schermen die nog nooit een test hadden: downloads met omzetten, de zoekbalk-index, en de assistent.
final class V3431SupportTests: V342MacCase {
    // MARK: Downloads
    private var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true) }
    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0 != "index.json" }.sorted() }
    private func manager() -> DownloadManager { let folder = folder; addTeardownBlock { try? FileManager.default.removeItem(at: folder) }; return DownloadManager(folder: folder) }

    func testDownloadsAreSavedConvertedAndRemembered() async throws {
        let server = try MacPages(); defer { server.stop() }; let m = manager()
        for format in [DownloadFormat.videoOriginal, .video480, .audioAAC] {
            let item = try XCTUnwrap(m.start(source: server.url("/film.mp4"), title: "", page: server.url("/pagina"), format: format, bitrate: .k128)); XCTAssertEqual(item.title, "film.mp4")
            await until(60, "\(format.title) klaar") { [.done, .failed].contains(m.items.first { $0.id == item.id }?.state) }
            let done = try XCTUnwrap(m.items.first { $0.id == item.id }); XCTAssertEqual(done.state, .done, done.error ?? ""); XCTAssertNil(done.error); XCTAssertGreaterThan(done.bytes, 1000)
            let file = try XCTUnwrap(m.fileURL(for: done)), asset = AVURLAsset(url: file), length = try await asset.load(.duration).seconds, pictures = try await asset.loadTracks(withMediaType: .video).count, sound = try await asset.loadTracks(withMediaType: .audio).count
            XCTAssertEqual(file.pathExtension, format.fileExtension); XCTAssertEqual(length, 60, accuracy: 1); XCTAssertEqual(sound, 1); XCTAssertEqual(pictures, format.isAudio ? 0 : 1)
        }
        XCTAssertEqual(files.count, 3, "geen losse bronbestanden: \(files)"); XCTAssertEqual(m.totalBytes, m.items.reduce(0) { $0 + $1.bytes })
        // Opnieuw openen: alles staat er nog; een verdwenen bestand krijgt een knop om het opnieuw te halen.
        try FileManager.default.removeItem(at: try XCTUnwrap(m.fileURL(for: m.items[0])))
        let again = DownloadManager(folder: folder); XCTAssertEqual(again.items.map(\.id), m.items.map(\.id)); XCTAssertEqual(again.items.map(\.state), [.failed, .done, .done]); XCTAssertEqual(again.items[0].error, "File missing")
        for item in again.items { again.delete(item) }; XCTAssertEqual(files, []); XCTAssertTrue(DownloadManager(folder: folder).items.isEmpty)
    }
    func testDownloadsThatFailOrAreRemovedLeaveNothingBehind() async throws {
        let server = try MacPages(); defer { server.stop() }; let m = manager()
        let gone = try XCTUnwrap(m.start(source: server.url("/weg.mp4"), title: "weg", page: nil, format: .videoOriginal)); await until(10, "404") { m.items.first?.state == .failed }
        XCTAssertEqual(m.items[0].error, "Server said 404"); m.retry(m.items[0]); XCTAssertEqual(m.items.count, 1); XCTAssertNotEqual(m.items[0].id, gone.id); await until(10, "weer 404") { m.items.first?.state == .failed }
        // Een webpagina in plaats van een video: netjes mislukt, geen half bestand.
        m.delete(m.items[0]); m.start(source: server.url("/pagina"), title: "tekst", page: nil, format: .audioAAC); await until(20, "geen geluid erin") { m.items.first?.state == .failed }
        XCTAssertEqual(files, []); m.delete(m.items[0])
        // Weggooien tijdens het binnenhalen en tijdens het omzetten.
        m.start(source: server.url("/hang"), title: "traag", page: nil, format: .videoOriginal); XCTAssertEqual(DownloadManager(folder: folder).items.first?.error, "Interrupted", "app gestopt tijdens het downloaden")
        m.delete(m.items[0]); XCTAssertTrue(m.items.isEmpty)
        m.start(source: server.url("/film.mp4"), title: "film", page: nil, format: .video480); await until(20, "omzetten") { m.items.first?.state != .downloading }
        m.delete(m.items[0]); try await Task.sleep(for: .milliseconds(200)); await until(30, "niets blijft staan") { self.files.isEmpty }; try await Task.sleep(for: .seconds(1)); XCTAssertEqual(files, []); XCTAssertTrue(m.items.isEmpty)
    }
    func testWhatMayBeDownloaded() {
        for good in ["https://site.nl/a.mp4", "http://127.0.0.1/a", "https://notyoutube.com/a.mp4"] { XCTAssertTrue(DownloadManager.isDownloadable(URL(string: good)!), good) }
        for bad in ["https://www.youtube.com/a.mp4", "https://youtu.be/x", "https://i.ytimg.com/a.jpg", "blob:https://site.nl/1", "file:///etc/hosts", "https://site.nl/live.M3U8"] { XCTAssertFalse(DownloadManager.isDownloadable(URL(string: bad)!), bad) }
        XCTAssertNil(manager().start(source: url("/a.mp4"), title: "x", page: URL(string: "https://m.youtube.com/watch?v=x"), format: .videoOriginal))
    }

    // MARK: Zoekbalk
    func testSearchIndexMergesHistoryAndBookmarks() {
        let library = BrowserLibrary(defaults: store), index = CommandIndex()
        library.recordVisit(title: "Weerbericht Utrecht", url: url("/weer")); library.recordVisit(title: "Recepten", url: url("/eten")); library.toggleBookmark(title: "Weerbericht Utrecht", url: url("/weer"))
        index.rebuild(library); let hits = index.top("weer", limit: 5)
        XCTAssertEqual(hits.count, 1, "geschiedenis en bladwijzer van dezelfde pagina zijn één regel"); XCTAssertEqual(hits.first?.bookmarked, true); XCTAssertEqual(index.top("weer", limit: 5).count, 1)
        XCTAssertEqual(index.top("zzzz", limit: 5).count, 0); XCTAssertEqual(index.completion("exam"), "example.invalid"); XCTAssertNil(index.completion("zzz"))
        let search = LibrarySearch(), id = UUID(); XCTAssertTrue(search.matches(id, title: "Kaas", url: nil, query: " ")); XCTAssertTrue(search.matches(id, title: "Kaas", url: nil, query: "kaa")); XCTAssertFalse(search.matches(id, title: "Brood", url: nil, query: "kaa"), "de titel veranderde")
    }
    func testSuggestionsNeverSendAddressesOrPrivateText() {
        XCTAssertEqual(SearchSuggestions.url("kat & hond", platform: .youtube, engine: .google)?.absoluteString.contains("q=kat%20%26%20hond"), true)
        XCTAssertEqual(SearchSuggestions.url("kat", platform: .web, engine: .duckDuckGo)?.host, "duckduckgo.com"); XCTAssertNil(SearchSuggestions.url("kat", platform: .spotify, engine: .google))
        let s = SearchSuggestions(); for text in ["a", ">thema", "https://geheim.nl/token", "ik@post.nl", String(repeating: "x", count: 81), "nos.nl"] { s.update(text, platform: .web, engine: .google, allowed: true); XCTAssertTrue(s.items.isEmpty && s.query.isEmpty, text) }
        s.update("gewone zoekvraag", platform: .web, engine: .google, allowed: false); XCTAssertTrue(s.items.isEmpty)
    }
    func testFindingTabsByNameAndSite() {
        let ws = workspace(); for name in ["Vakantie Zweden", "Belasting 2026", "Zweedse les"] { ws.addTab(url: url("/" + name.prefix(3))); ws.selected.rename(to: name) }
        XCTAssertEqual(TabSearch.tabs("zwe", in: ws.tabs).map { $0.customTitle ?? "" }.sorted(), ["Vakantie Zweden", "Zweedse les"]); XCTAssertTrue(TabSearch.tabs("qqq", in: ws.tabs).isEmpty)
    }

    // MARK: Assistent (de ingebouwde manier, zonder Apple Intelligence)
    func testAssistantReadsThePageInFrontOfYou() async throws {
        setting([V26Prefs.Key.assistantAppleIntelligence: false, V26Prefs.Key.assistantAutoSummary: true, V26Prefs.Key.assistantSentences: 3])
        let server = try MacPages(); defer { server.stop() }; let ws = workspace(); ws.addTab(url: server.url("/artikel")); let tab = ws.selected; await open(tab, server.url("/artikel")); defer { tab.session.closeTab() }
        let text = ["De vuurtoren van Ameland werd in 1880 gebouwd door ingenieur Quirinus Harder.", "De vuurtoren is 55 meter hoog en heeft 236 treden.", "Bezoekers kunnen de vuurtoren het hele jaar beklimmen.", "Vanaf de vuurtoren kijk je uit over het eiland en de Waddenzee.", "Het licht van de vuurtoren is tot 57 kilometer ver te zien.", "In de winter is de vuurtoren alleen in het weekend open."]
        _ = await js(tab.session, "document.body.innerHTML=`<article><h1>De vuurtoren</h1>\(text.map { "<p>\($0) \($0.replacingOccurrences(of: "vuurtoren", with: "toren"))</p>" }.joined())</article>`;1")
        let model = PageAssistantModel(); model.load(from: tab.session, force: true); await until(10, "samenvatting") { !model.busy && !model.loading && !model.lines.isEmpty }
        XCTAssertEqual(model.engine, .builtIn); XCTAssertLessThanOrEqual(model.lines.count, 3); XCTAssertFalse(model.keywords.isEmpty); XCTAssertNil(model.message)
        model.run(.keyPoints); await until(10, "kernpunten") { !model.busy }; XCTAssertTrue(model.plainText.hasPrefix("• "))
        model.run(.question, question: "Hoe hoog is de vuurtoren?"); await until(10, "antwoord") { !model.busy }; XCTAssertTrue(model.plainText.contains("55 meter"), model.plainText)
        model.run(.question, question: "   "); XCTAssertEqual(model.message, "Type a question first."); XCTAssertFalse(model.busy)
        ws.addTab(url: nil); let empty = PageAssistantModel(); empty.load(from: ws.selected.session, force: true); await until(10, "leeg tabblad") { !empty.loading }; XCTAssertNotNil(empty.message); XCTAssertTrue(empty.lines.isEmpty)
        XCTAssertEqual(PageAssistantModel.lines(from: "• een\n\n - twee \n*drie"), ["een", "twee", "drie"])
    }
}
#endif
