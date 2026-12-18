// V31 — Het overzicht van "Browse for Me" (Arc Search): antwoord bovenaan, punten met bron, daaronder de bronnen.
import SwiftUI

struct BrowseForMeView: View {
    @ObservedObject var workspace: BrowserWorkspace
    let query: String
    var searchEngine: () -> URL?
    @StateObject private var model = BrowseForMeModel()
    @Environment(\.joeToepTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "sparkle.magnifyingglass").foregroundStyle(theme.accent)
                    .symbolEffect(.pulse, isActive: busy)
                Text("Browse for Me").font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).frame(width: 34, height: 34).contentShape(Rectangle()) }
                    .buttonStyle(PressStyle()).foregroundStyle(theme.secondary).accessibilityLabel("Close")
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(query).font(.title2.weight(.semibold)).textSelection(.enabled)
                    if busy { status }
                    if case .failed(let message) = model.phase {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(message).foregroundStyle(theme.secondary)
                            HStack {
                                Button("Try Again") { model.run(query) }.buttonStyle(.borderedProminent)
                                Button("Search the Web") { open(searchEngine()) }.buttonStyle(.bordered)
                            }
                        }
                    }
                    if let report = model.report, model.phase == .done {
                        Text(report.lead).font(.body).lineSpacing(4).textSelection(.enabled)
                            .transition(.opacity.combined(with: .offset(y: 8)))
                        ForEach(report.points) { point in
                            Button { open(report.sources[point.source].hit.url) } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Text("\(point.source + 1)").font(.caption2.weight(.bold)).foregroundStyle(theme.accent)
                                        .frame(width: 20, height: 20).background(Circle().fill(theme.accent.opacity(0.14)))
                                    Text(point.text).font(.callout).lineSpacing(3).multilineTextAlignment(.leading).foregroundStyle(theme.foreground.opacity(0.9))
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle(scale: 0.98))
                            .accessibilityHint("Opens source \(point.source + 1)")
                        }
                    }
                    if !model.sources.isEmpty { sourceList }
                    if model.phase == .done {
                        Label(model.usedAppleIntelligence ? "Written on this device with Apple Intelligence. Check the sources." : "Sentences picked from the sources, on this device. Check the sources.",
                              systemImage: "lock").font(.caption).foregroundStyle(theme.secondary)
                    }
                }
                .frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.bottom, 28)
                .animation(Motion.spring(), value: model.phase)
            }
        }
        .background(theme.background.ignoresSafeArea())
        .foregroundStyle(theme.foreground)
        .onAppear { model.run(query) }
        .onDisappear { model.cancel() }
        .accessibilityIdentifier("browseForMe")
    }

    private var busy: Bool {
        switch model.phase { case .searching, .reading, .writing: true; default: false }
    }
    private var status: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Group {
                switch model.phase {
                case .searching: Text("Searching…")
                case .reading(let n, let all): Text("Reading \(n) of \(all) pages…").monospacedDigit().contentTransition(.numericText())
                default: Text("Writing…")
                }
            }
            .font(.callout).foregroundStyle(theme.secondary)
        }
    }
    private var sourceList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Sources").font(.subheadline.weight(.semibold)).foregroundStyle(theme.secondary).padding(.bottom, 4)
            ForEach(Array(model.sources.enumerated()), id: \.element.id) { index, source in
                Button { open(source.hit.url) } label: {
                    HStack(spacing: 12) {
                        Text("\(index + 1)").font(.caption.weight(.semibold)).foregroundStyle(theme.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.hit.title).font(.callout.weight(.medium)).lineLimit(1)
                            Text(source.hit.url.host?.replacingOccurrences(of: "www.", with: "") ?? "").font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(theme.secondary)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.foreground.opacity(0.05)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.98))
            }
        }
    }
    private func open(_ url: URL?) {
        guard let url else { return }
        dismiss(); workspace.addTab(url: url)
    }
}
