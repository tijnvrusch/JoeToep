// V30.2 — Downloadknop zoals in Safari: verschijnt zodra er (recent) iets gedownload wordt, met een
// voortgangsring rond de pijl. Tik = overzicht van de laatste downloads met voortgang, openen/tonen en
// annuleren; "All Downloads" opent het volledige overzicht (ook offline video's).
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct DownloadsButton: View {
    var size: CGFloat = 32
    var iconSize: CGFloat = 15
    var edge: Edge = .bottom
    var showAll: () -> Void
    @ObservedObject private var files = FileDownloads.shared
    @State private var open = false
    @State private var bounce = 0
    @Environment(\.joeToepTheme) private var theme

    /// Gemiddelde voortgang van wat nu loopt (0…1); nil als er niets loopt.
    private var progress: Double? {
        let running = files.items.filter { $0.state == .running }
        guard !running.isEmpty else { return nil }
        return running.map(\.progress).reduce(0, +) / Double(running.count)
    }

    var body: some View {
        Button { open.toggle() } label: {
            ZStack {
                if let progress {
                    Circle().stroke(theme.foreground.opacity(0.15), lineWidth: 2)
                    Circle().trim(from: 0, to: max(0.03, progress))
                        .stroke(theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(Motion.quick(0.3), value: progress)
                }
                Image(systemName: "arrow.down")
                    .font(.system(size: iconSize * (progress == nil ? 1 : 0.8), weight: .semibold))
                    .symbolEffect(.bounce.down, value: bounce)
                    .foregroundStyle(progress == nil ? theme.foreground : theme.accent)
            }
            .frame(width: iconSize * 1.7, height: iconSize * 1.7)
            .frame(width: size, height: size).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("Downloads")
        .accessibilityLabel(progress.map { "Downloads, \(Int($0 * 100)) percent" } ?? "Downloads")
        .accessibilityIdentifier("toolbar.downloads")
        .onChange(of: files.items.count) { old, new in if new > old { bounce &+= 1 } }
        .popover(isPresented: $open, arrowEdge: edge) {
            DownloadsQuickList(showAll: { open = false; showAll() })
                #if os(iOS)
                .presentationCompactAdaptation(.popover)
                #endif
        }
    }

    /// Alleen tonen als er iets loopt of in het afgelopen uur klaar kwam (zoals Safari).
    static func visible(_ files: FileDownloads) -> Bool {
        files.items.contains { $0.state == .running || Date().timeIntervalSince($0.date) < 3600 }
    }
}

struct DownloadsQuickList: View {
    var showAll: () -> Void
    @ObservedObject private var files = FileDownloads.shared
    @Environment(\.joeToepTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Downloads").font(.headline)
                Spacer()
                Button("All Downloads", action: showAll).buttonStyle(.borderless).font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            Divider()
            if files.items.isEmpty {
                Text("No downloads yet").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 24)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(files.items.prefix(12)) { item in row(item) }
                    }
                    .padding(8)
                    .animation(Motion.quick(), value: files.items)
                }
                .frame(maxHeight: 360)
            }
        }
        .frame(width: 320)
    }

    private func row(_ item: FileDownload) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol(item)).font(.title3).foregroundStyle(item.state == .failed ? .orange : theme.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.callout).lineLimit(1).truncationMode(.middle)
                switch item.state {
                case .running:
                    ProgressView(value: item.progress).progressViewStyle(.linear).tint(theme.accent)
                    Text(item.bytes > 0 ? "\(Int(item.progress * 100))% · \(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))" : "\(Int(item.progress * 100))%")
                        .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                case .done:
                    Text(item.bytes > 0 ? ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) : "Done").font(.caption2).foregroundStyle(.secondary)
                case .failed:
                    Text(item.error ?? "Failed").font(.caption2).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 4)
            switch item.state {
            case .running:
                Button { withAnimation(Motion.quick()) { files.cancel(item) } } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Cancel")
            case .done:
                #if os(macOS)
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) } label: { Image(systemName: "magnifyingglass.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Show in Finder").disabled(!files.fileExists(item))
                #endif
            case .failed:
                Button { files.retry(item) } label: { Image(systemName: "arrow.clockwise.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Try again").disabled(item.source == nil)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { if item.state == .done { openFile(item) } }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func symbol(_ item: FileDownload) -> String {
        switch item.state {
        case .running: "arrow.down.circle"
        case .failed: "exclamationmark.circle"
        case .done: "doc.fill"
        }
    }

    private func openFile(_ item: FileDownload) {
        let url = URL(fileURLWithPath: item.path)
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        BrowserWorkspace.active?.selected.session.load(url)
        #endif
    }
}
