// V28 — Ctrl-Tab-wisselaar zoals ⌘-Tab / AltTab: houd Ctrl vast, tik Tab (⇧ = terug), laat los = kiezen.
// Grote voorbeeldplaatjes in volgorde van laatst gebruikt; Esc annuleert, klikken kiest direct.
import SwiftUI
import WebKit
#if os(macOS)
import AppKit
typealias TabPreviewImage = NSImage
#else
import UIKit
typealias TabPreviewImage = UIImage
#endif

/// Voorbeeldplaatjes per tab (in het geheugen, klein gehouden).
@MainActor
final class TabPreviewStore: ObservableObject {
    static let shared = TabPreviewStore()
    @Published private(set) var images: [UUID: TabPreviewImage] = [:]
    private var order: [UUID] = []
    /// V29: per platform zo groot als de kaarten echt zijn. Voorheen 640 pt breed × de schermschaal: op een iPhone
    /// ±25 MB per plaatje, en tot 40 plaatjes.
    private var limit: Int {
        #if os(macOS)
        40
        #else
        24
        #endif
    }
    static var previewWidth: CGFloat {
        #if os(macOS)
        420
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? 300 : 220
        #endif
    }

    /// Maakt een plaatje van wat de tab nu toont (alleen als de webview echt in beeld/geladen is).
    func capture(_ tab: BrowserTab) {
        let web = tab.session.webView
        guard web.bounds.width > 40, web.bounds.height > 40, web.url != nil else { return }
        // V34: een pagina die nog laadt is zwart of leeg; dan is het vorige voorbeeld beter.
        if web.isLoading, images[tab.id] != nil { return }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = NSNumber(value: Double(min(web.bounds.width, Self.previewWidth)))
        config.afterScreenUpdates = false
        let id = tab.id, isPrivate = tab.isPrivate
        web.takeSnapshot(with: config) { [weak self] image, _ in
            guard let self, let image else { return }
            MainActor.assumeIsolated {
                if Self.isBlank(image) { return }   // dan liever het vorige voorbeeld of de miniatuur van de video
                self.store(image, for: id); if !isPrivate { TabPreviewDisk.save(image, id: id) }
            }
        }
    }
    /// V34.3: sluiten ongedaan gemaakt: het voorbeeld van daarnet klopt nog.
    func bringBack(_ image: TabPreviewImage, for id: UUID) { store(image, for: id) }
    /// V34: één egale kleur, dus nog niets getekend. Kijkt naar een verkleinde versie van 12 × 12 punten.
    nonisolated static func isBlank(_ image: TabPreviewImage) -> Bool {
        #if os(macOS)
        guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        #else
        guard let picture = image.cgImage else { return false }
        #endif
        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return false }
        return (0..<3).allSatisfy { channel in
            let values = stride(from: channel, to: pixels.count, by: 4).map { pixels[$0] }
            return Int(values.max() ?? 0) - Int(values.min() ?? 0) <= 3
        }
    }
    private func store(_ image: TabPreviewImage, for id: UUID) {
        images[id] = image
        order.removeAll { $0 == id }; order.append(id)
        while order.count > limit { images[order.removeFirst()] = nil }
    }
    func forget(_ id: UUID) { images[id] = nil; order.removeAll { $0 == id }; TabPreviewDisk.remove(id) }
    /// V34: na een herstart waren alle kaarten leeg tot je elke tab geopend had. De plaatjes staan nu in de cachemap.
    private var restored = false
    func restore(_ ids: [UUID]) {
        guard !restored else { return }
        restored = true
        let wanted = Array(ids.suffix(limit))
        Task.detached(priority: .userInitiated) {
            let found = TabPreviewDisk.load(wanted).filter { !Self.isBlank($0.1) }
            TabPreviewDisk.prune(keeping: Set(ids))
            await MainActor.run {
                for (id, image) in found where self.images[id] == nil { self.images[id] = image; self.order.insert(id, at: 0) }
            }
        }
    }
    func forgetAll() { images = [:]; order = []; TabPreviewDisk.prune(keeping: []) }
}

/// V34 — tabvoorbeelden op schijf (cachemap, dus geen reservekopie). Privétabs komen hier nooit.
enum TabPreviewDisk {
    private static let queue = DispatchQueue(label: "nl.tijn.JoeToep.previews", qos: .utility)
    static let folder: URL = {
        // Tests krijgen een eigen map, zodat ze nooit aan jouw plaatjes komen.
        let name = NSClassFromString("XCTestCase") == nil ? "TabPreviews" : "TabPreviews-tests"
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    private static func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".jpg") }
    static func save(_ image: TabPreviewImage, id: UUID) {
        queue.async {
            #if os(macOS)
            guard let tiff = image.tiffRepresentation, let data = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { return }
            #else
            guard let data = image.jpegData(compressionQuality: 0.6) else { return }
            #endif
            #if os(iOS)
            try? data.write(to: file(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try? data.write(to: file(id), options: .atomic)
            #endif
        }
    }
    static func load(_ ids: [UUID]) -> [(UUID, TabPreviewImage)] {
        queue.sync { ids.compactMap { id in (try? Data(contentsOf: file(id))).flatMap(TabPreviewImage.init(data:)).map { (id, $0) } } }
    }
    static func remove(_ id: UUID) { queue.async { try? FileManager.default.removeItem(at: file(id)) } }
    /// Plaatjes van tabs die er niet meer zijn weg.
    static func prune(keeping ids: Set<UUID>) {
        queue.async {
            for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where UUID(uuidString: url.deletingPathExtension().lastPathComponent).map({ !ids.contains($0) }) ?? false { try? FileManager.default.removeItem(at: url) }
        }
    }
    static func waitForTests() { queue.sync {} }
}

/// Toestand van de wisselaar (in BrowserWorkspace).
struct TabSwitcherState: Equatable {
    var order: [UUID]
    var index: Int
}

struct TabSwitcherOverlay: View {
    @ObservedObject var workspace: BrowserWorkspace
    @ObservedObject private var previews = TabPreviewStore.shared
    @Environment(\.joeToepTheme) private var theme
    let state: TabSwitcherState

    @AppStorage("tabSwitcherCardWidthV28") private var preferredWidth = 260.0
    static var maxCards: Int { min(max(UserDefaults.standard.object(forKey: "tabSwitcherMaxCardsV28") as? Int ?? 12, 2), 30) }

    /// Kolommen en kaartbreedte zo gekozen dat alle kaarten in het venster passen (nooit scrollen, nooit afgeknipt).
    static func grid(count: Int, width: Double, in size: CGSize) -> (columns: Int, card: Double) {
        let n = max(count, 1); var card = max(width, 120)
        while true {
            let columns = max(1, min(n, Int((size.width - 110) / (card + 34))))
            let rows = (n + columns - 1) / columns
            if card <= 120 || Double(rows) * (card * 0.6 + 78) + 70 <= size.height { return (columns, card) }
            card -= 10
        }
    }

    var body: some View {
        GeometryReader { geo in
            let fit = Self.grid(count: state.order.count, width: preferredWidth, in: geo.size)
            ZStack {
                Color.black.opacity(0.2).ignoresSafeArea().onTapGesture { workspace.cancelRecentCycle() }
                Grid(horizontalSpacing: 18, verticalSpacing: 18) {
                    ForEach(0..<((state.order.count + fit.columns - 1) / fit.columns), id: \.self) { row in
                        GridRow {
                            ForEach(row * fit.columns..<min((row + 1) * fit.columns, state.order.count), id: \.self) { i in
                                if let tab = workspace.tabs.first(where: { $0.id == state.order[i] }) {
                                    card(tab, width: fit.card, selected: i == state.index)
                                        .onTapGesture { workspace.commitRecentCycle(to: tab.id) }
                                }
                            }
                        }
                    }
                }
                .padding(20)
                .joeToepGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 30, y: 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityIdentifier("tabSwitcher")
    }

    private func card(_ tab: BrowserTab, width cardWidth: Double, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06))
                if let image = previews.images[tab.id] {
                    #if os(macOS)
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    #else
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                    #endif
                } else {
                    // Nog geen voorbeeld (tab nog niet geladen): de eerste letter van de site.
                    Text(String((tab.currentURL?.host?.replacingOccurrences(of: "www.", with: "") ?? tab.title).prefix(1)).uppercased())
                        .font(.system(size: 34, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
                }
            }
            .frame(width: cardWidth, height: cardWidth * 0.6)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? theme.accent : .clear, lineWidth: 2.5))
            HStack(spacing: 6) {
                if tab.session.isPlaying { Image(systemName: "speaker.wave.2.fill").font(.caption2).foregroundStyle(theme.accent) }
                if tab.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary) }
                Text(tab.title).font(.callout.weight(selected ? .semibold : .regular)).lineLimit(1)
            }
            Text(tab.currentURL?.host?.replacingOccurrences(of: "www.", with: "") ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: cardWidth, alignment: .leading)
        .padding(8)
        .background(selected ? theme.foreground.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(Motion.quick(0.12), value: selected)
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(tab.title)
    }
}
