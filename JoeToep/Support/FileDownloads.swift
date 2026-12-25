// V29 — Gewone bestanden downloaden (pdf, zip, afbeeldingen …), zoals elke browser.
// Mac: naar de map Downloads. iPhone/iPad: naar Bestanden › Op mijn iPhone › JoeToep.
// Mediabestanden voor offline kijken lopen nog steeds via DownloadManager; YouTube-streams nooit.
import Foundation
import WebKit
#if os(macOS)
import AppKit
#endif

struct FileDownload: Identifiable, Codable, Equatable {
    enum State: String, Codable { case running, done, failed }
    var id = UUID()
    var name: String
    var source: URL?
    var path: String
    var state: State = .running
    var progress: Double = 0
    var bytes: Int64 = 0
    var error: String?
    var date = Date()
}

@MainActor
final class FileDownloads: NSObject, ObservableObject {
    static let shared = FileDownloads()
    private static let key = "fileDownloadsV29"
    @Published private(set) var items: [FileDownload] = []
    private var active: [ObjectIdentifier: (download: WKDownload, id: UUID, watcher: NSKeyValueObservation?)] = [:]
    private weak var lastSession: WebSession?

    #if DEBUG
    /// V34.2: tests schrijven nooit in je eigen map Downloads. (De testapp heeft een eigen bundel-id: macOS vroeg daardoor
    /// toestemming voor die map, en de testrun stond stil tot iemand antwoordde.)
    static var testFolder: URL? = {
        guard WidgetShared.isTesting else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("test-downloads")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
    #endif
    static var folder: URL {
        #if DEBUG
        if let testFolder { return testFolder }
        #endif
        #if os(macOS)
        let kind = FileManager.SearchPathDirectory.downloadsDirectory
        #else
        let kind = FileManager.SearchPathDirectory.documentDirectory
        #endif
        return FileManager.default.urls(for: kind, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
    }

    override init() {
        super.init()
        items = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([FileDownload].self, from: $0) } ?? []
        // Was de app gestopt tijdens een download, dan is die niet meer bezig.
        for i in items.indices where items[i].state == .running { items[i].state = .failed; items[i].error = "Interrupted" }
        #if os(iOS)
        // De app-map krijgt op iOS na een update een nieuw pad: alleen de naam is blijvend.
        for i in items.indices { items[i].path = Self.folder.appendingPathComponent((items[i].path as NSString).lastPathComponent).path }
        #endif
    }
    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(Array(items.prefix(100))), forKey: Self.key) }

    /// Nooit vanaf YouTube: beveiligde streams zijn geen gewone bestanden (WebSession kijkt ook naar de pagina zelf).
    static func allowed(_ url: URL?) -> Bool {
        let host = url?.host?.lowercased() ?? ""
        return !["youtube.com", "youtu.be"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func adopt(_ download: WKDownload, from session: WebSession?) {
        lastSession = session
        download.delegate = self
        active[ObjectIdentifier(download)] = (download, UUID(), nil)
    }
    func cancel(_ item: FileDownload) {
        guard let entry = active.first(where: { $0.value.id == item.id }) else { return }
        active[entry.key] = nil
        entry.value.download.cancel { _ in }
        try? FileManager.default.removeItem(atPath: item.path)
        items.removeAll { $0.id == item.id }; save()
    }
    /// Uit de lijst; op iPhone/iPad ook het bestand zelf, op de Mac blijft het in Downloads staan.
    func remove(_ item: FileDownload) {
        if item.state == .running { cancel(item); return }
        #if os(iOS)
        try? FileManager.default.removeItem(atPath: item.path)
        #endif
        items.removeAll { $0.id == item.id }; save()
    }
    func retry(_ item: FileDownload) {
        guard let url = item.source, let web = BrowserWorkspace.active?.selected.session.webView else { return }
        items.removeAll { $0.id == item.id }; save()
        web.startDownload(using: URLRequest(url: url)) { [weak self] in self?.adopt($0, from: BrowserWorkspace.active?.selected.session) }
    }
    func fileExists(_ item: FileDownload) -> Bool { FileManager.default.fileExists(atPath: item.path) }
    var running: Int { items.filter { $0.state == .running }.count }

    private func update(_ download: WKDownload, _ change: (inout FileDownload) -> Void) {
        guard let id = active[ObjectIdentifier(download)]?.id, let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }
}

extension FileDownloads: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        guard Self.allowed(response.url ?? download.originalRequest?.url), let id = active[ObjectIdentifier(download)]?.id else { completionHandler(nil); return }
        let taken = Set(items.filter { $0.state == .running }.map(\.path))
        let name = FileNames.unique(suggestedFilename) { candidate in
            let path = Self.folder.appendingPathComponent(candidate).path
            return taken.contains(path) || FileManager.default.fileExists(atPath: path)
        }
        let target = Self.folder.appendingPathComponent(name)
        items.insert(FileDownload(id: id, name: name, source: download.originalRequest?.url, path: target.path, bytes: max(0, response.expectedContentLength)), at: 0)
        // Voortgang hooguit per hele procent doorgeven: een snelle download laat de interface zo met rust.
        active[ObjectIdentifier(download)]?.watcher = download.progress.observe(\.fractionCompleted) { [weak self, weak download] progress, _ in
            let fraction = progress.fractionCompleted
            DispatchQueue.main.async {
                guard let self, let download else { return }
                self.update(download) { if fraction - $0.progress >= 0.01 || fraction >= 1 { $0.progress = fraction } }
            }
        }
        save()
        lastSession?.showNotice(.information, "Downloading", name)
        completionHandler(target)
    }
    func downloadDidFinish(_ download: WKDownload) {
        update(download) {
            $0.state = .done; $0.progress = 1
            let size = (try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? NSNumber)??.int64Value
            $0.bytes = size ?? $0.bytes
        }
        let name = items.first { $0.id == active[ObjectIdentifier(download)]?.id }?.name ?? ""
        active[ObjectIdentifier(download)] = nil; save()
        lastSession?.showNotice(.success, "Downloaded", name)
        #if os(macOS)
        // De stapel in het Dock laten opveren, zoals Safari.
        if let path = items.first(where: { $0.name == name })?.path {
            DistributedNotificationCenter.default().postNotificationName(.init("com.apple.DownloadFileFinished"), object: path, userInfo: nil, deliverImmediately: true)
        }
        #endif
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard active[ObjectIdentifier(download)] != nil else { return }   // zelf geannuleerd
        update(download) { $0.state = .failed; $0.error = error.localizedDescription }
        active[ObjectIdentifier(download)] = nil; save()
        lastSession?.showNotice(.information, "Download failed", error.localizedDescription)
    }
}
