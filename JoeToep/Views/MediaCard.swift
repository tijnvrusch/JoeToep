// V34 — de speler als kaartje: onderaan de zijbalk (Mac, iPad) en boven de balk op de iPhone.
import Combine
import SwiftUI
#if os(iOS)
import UIKit
#endif

struct MediaCard: View {
    enum Look { case sidebar, phone }
    @ObservedObject var tab: BrowserTab
    @ObservedObject var session: WebSession
    var look: Look = .sidebar
    /// Mac: de extra knoppen verschijnen bij aanwijzen. Op de iPhone staan ze er altijd.
    let hovering: Bool
    let select: () -> Void, dismiss: () -> Void
    @State private var time = 0.0
    @State private var duration = 0.0
    @Environment(\.joeToepTheme) private var theme
    private var phone: Bool { look == .phone }
    private var fraction: Double { MediaClock.fraction(time, of: duration) }
    private var clock: String {
        guard duration > 0 else { return session.isPlaying ? "Playing" : "Paused" }
        return (session.isPlaying ? "" : "Paused · ") + MediaClock.text(time) + " / " + MediaClock.text(duration)
    }
    var body: some View {
        HStack(spacing: phone ? 8 : 6) {
            artwork
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.customTitle ?? tab.title).font(phone ? .footnote.weight(.semibold) : .caption.weight(.semibold)).lineLimit(1)
                Text(clock).font(.caption2).foregroundStyle(theme.secondary).lineLimit(1).monospacedDigit()
            }
            Spacer(minLength: 0)
            if hovering && !session.isAsleep { button("gobackward.10", "Back 10 seconds") { session.remoteSeek(by: -10) } }
            button(session.isPlaying ? "pause.fill" : "play.fill", session.isPlaying ? "Pause" : "Play") {
                if session.isAsleep { session.wake(play: true) } else { session.releaseQuiet(); session.remoteToggle() }
            }
            if hovering && !session.isAsleep && (!phone || session.isPlaying) { button("goforward.10", "Forward 10 seconds") { session.remoteSeek(by: 10) } }
            if hovering && !session.isPlaying { button("xmark", "Hide", dismiss) }
        }
        .modifier(Frame(look: look))
        .overlay(alignment: .bottom) {
            if fraction > 0 {
                MediaScrubber(fraction: fraction, wide: hovering, tapSeeks: !phone) { target in
                    guard !session.isAsleep else { return }
                    session.remoteSeek(by: target * duration - time); time = target * duration
                }
                .padding(.horizontal, phone ? 14 : 22)
            }
        }
        .onTapGesture(perform: select)
        .onReceive(session.resumePointPublisher) { p in
            guard let p, let d = p.duration, d > 0 else { time = 0; duration = 0; return }
            time = p.time; duration = d
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.title).accessibilityAction(named: "Show tab", select)
    }
    /// Het plaatje van de video; anders een rustig symbool.
    @ViewBuilder private var artwork: some View {
        let size = phone ? CGSize(width: 56, height: 32) : CGSize(width: 36, height: 21)
        if let url = tab.currentURL.flatMap({ WidgetShared.thumbnail(for: $0) }), !tab.isPrivate {
            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { theme.foreground.opacity(0.08) }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: phone ? 7 : 5, style: .continuous)).accessibilityHidden(true)
        } else {
            Image(systemName: session.isPlaying ? "play.rectangle.fill" : "play.rectangle").foregroundStyle(theme.accent).frame(width: phone ? 30 : 18).accessibilityHidden(true)
        }
    }
    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View { Self.button(symbol, label, look: look, action) }
    static func button(_ symbol: String, _ label: String, look: Look = .sidebar, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(look == .phone ? .system(size: 16, weight: .medium) : .caption)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: look == .phone ? 38 : 24, height: look == .phone ? 44 : 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
    struct Frame: ViewModifier {
        var look: Look = .sidebar
        @Environment(\.joeToepTheme) private var theme
        func body(content: Content) -> some View {
            let phone = look == .phone
            content.padding(.leading, phone ? 10 : 12).padding(.trailing, phone ? 4 : 12).padding(.vertical, phone ? 5 : 10)
                .background(RoundedRectangle(cornerRadius: phone ? 16 : 12, style: .continuous).fill(theme.foreground.opacity(phone ? 0.08 : 0.05)))
                .contentShape(Rectangle()).padding(.horizontal, phone ? 0 : 10)
        }
    }
}

/// Voortgang onderaan het kaartje; sleep eroverheen om te spoelen (op de Mac ook klikken).
private struct MediaScrubber: View {
    let fraction: Double
    let wide: Bool
    let tapSeeks: Bool
    let seek: (Double) -> Void
    @State private var drag: Double?
    @Environment(\.joeToepTheme) private var theme
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.foreground.opacity(wide ? 0.12 : 0))
                Capsule().fill(theme.accent.opacity(0.85)).frame(width: max(2, g.size.width * (drag ?? fraction)))
            }
            .frame(height: drag != nil ? 5 : (wide ? 3 : 2)).frame(maxHeight: .infinity, alignment: .bottom)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: tapSeeks ? 0 : 8)
                .onChanged { drag = MediaClock.fraction($0.location.x, of: g.size.width) }
                .onEnded { seek(MediaClock.fraction($0.location.x, of: g.size.width)); drag = nil })
        }
        .frame(height: 12)
        .animation(Motion.quick(0.15), value: drag != nil)
        .accessibilityHidden(true)
    }
}

#if os(iOS)
/// V34 — minispeler boven de iPhone-balk: speelt er iets in een ándere tab, dan bedien je dat hier zonder te wisselen.
struct PhoneNowPlaying: View {
    static let key = "phoneMiniPlayerV34"
    /// Kan de minispeler nu in beeld komen? Dan mag een video in een verborgen tab doorspelen als PiP niet lukt.
    @MainActor static var isAvailable: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone, UserDefaults.standard.object(forKey: key) as? Bool ?? true else { return false }
        return !OrientationCoordinator.interfaceIsLandscape
    }
    @ObservedObject var workspace: BrowserWorkspace
    @StateObject private var playingTabs: PlayingTabs
    @State private var lastID: UUID?
    @State private var slowPiP: UUID?
    @AppStorage(PhoneNowPlaying.key) private var enabled = true
    @Environment(\.verticalSizeClass) private var height
    init(workspace: BrowserWorkspace) {
        self.workspace = workspace
        _playingTabs = StateObject(wrappedValue: PlayingTabs(workspace))
    }
    private var playing: BrowserTab? { workspace.tabs.first { playingTabs.ids.contains($0.id) } }
    private var shown: BrowserTab? {
        guard enabled, height != .compact else { return nil }   // liggend is er geen ruimte over
        return MiniPlayerRule.pick(playing: workspace.tabs.filter { playingTabs.ids.contains($0.id) }.map(\.id), last: lastID, selected: workspace.selectedID)
            .flatMap { floats($0) ? nil : $0 }   // het PiP-venster heeft zelf al knoppen
            .flatMap { id in workspace.tabs.first { $0.id == id && NavigationPolicy.isPlaybackPage($0.currentURL) || $0.id == id && playingTabs.ids.contains(id) } }
    }
    /// V34.2: rechtstreeks bij de tab gevraagd. `inPiP` loopt één beeld achter: bij elke tabwissel schoot de minispeler even in beeld en
    /// weer weg. Start PiP niet binnen een tel, dan staan de knoppen er alvast; je wachtte anders vijf seconden zonder iets.
    private func floats(_ id: UUID) -> Bool {
        guard let session = workspace.tabs.first(where: { $0.id == id })?.session else { return false }
        return session.isInPictureInPicture || session.isPiPRequesting && slowPiP != id
    }
    private var startingPiP: UUID? { workspace.tabs.first { playingTabs.inPiP.contains($0.id) && !$0.session.isInPictureInPicture }?.id }
    var body: some View {
        VStack(spacing: 0) {
            if let tab = shown {
                MediaCard(tab: tab, session: tab.session, look: .phone, hovering: true, select: { workspace.select(tab) }, dismiss: { lastID = nil })
                    .padding(.bottom, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("phone.miniPlayer")
            }
        }
        .animation(Motion.spring(0.34), value: shown?.id)
        .task(id: startingPiP) {
            slowPiP = nil
            guard let id = startingPiP else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { slowPiP = id }
        }
        .task(id: playing?.id) {
            if let id = playing?.id {
                // Pas onthouden als er echt even gespeeld is (zie SidebarNowPlaying).
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { lastID = id }
            } else if lastID != nil {
                // Vijf minuten op pauze: het kaartje maakt plaats voor de pagina.
                try? await Task.sleep(for: .seconds(300))
                if !Task.isCancelled { lastID = nil }
            }
        }
    }
}
#endif
