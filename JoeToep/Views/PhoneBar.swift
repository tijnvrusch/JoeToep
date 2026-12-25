// V29 — iPhone: één rustige balk onderaan in plaats van een tabbalk én een knoppenbalk (zoals Arc Search).
//   ‹   [ adres ]   media   tabs
// Veeg over het adres: links/rechts = andere tab, omhoog = alle tabs. Tik = zoeken of adres wijzigen.
#if os(iOS)
import SwiftUI
import UIKit

enum PhoneLayout {
    static let key = "phoneSimpleBarV29"
    /// Alleen op de iPhone; iPad houdt zijn zijbalk of tabbalk.
    static func simple(_ setting: Bool) -> Bool { setting && UIDevice.current.userInterfaceIdiom == .phone }
}

/// V34.1: wat dit veeggebaar is; een klasse, zodat bijhouden de balk niet opnieuw tekent.
@MainActor private final class BarGrip {
    var axis = OverviewMath.Axis.undecided, follows = false
    /// V34.2: wanneer de vinger voor het laatst bewoog, op de klok van de aanraking zelf.
    var movedAt = Date.distantPast
    func reset() { axis = .undecided; follows = false }
}

struct PhoneBar: View {
    @ObservedObject var workspace: BrowserWorkspace
    @ObservedObject var session: WebSession
    @ObservedObject var settings: AppSettings
    let actions: WorkspaceActions
    var addressNamespace: Namespace.ID? = nil
    @State private var showingMenu = false
    @State private var pendingAction: (() -> Void)?
    @AppStorage("phoneMediaStripV29") private var mediaStrip = false
    @State private var drag: CGSize = .zero
    @State private var lastDrag = Date.distantPast
    @State private var grip = BarGrip()         // V34.1
    @GestureState private var touching = false  // V34.1
    @State private var feedback = 0
    @State private var tabsNudge: CGFloat = 0   // V29.3
    @State private var showingMedia = false     // V30
    @ObservedObject private var fileDownloads = FileDownloads.shared   // V30.2
    @ObservedObject private var voice = ReaderVoice.shared   // V34.3
    @Environment(\.joeToepTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var speaking: Bool { voice.state == .speaking }
    private var hasMedia: Bool { voice.isActive || session.isPlaying || session.isInPictureInPicture || NavigationPolicy.isPlaybackPage(session.currentURL) }

    var body: some View {
        VStack(spacing: 4) {
            PhoneNowPlaying(workspace: workspace)   // V34
            HStack(spacing: 10) {
                circle("chevron.backward", "Back") { session.goBack() }
                    .disabled(!session.canGoBack && !settings.backClosesTab)
                    .opacity(session.canGoBack || settings.backClosesTab ? 1 : 0.35)
                    .contextMenu {
                        Button { session.goHome() } label: { Label("Home", systemImage: "house") }
                        if session.canGoForward { Button { session.goForward() } label: { Label("Forward", systemImage: "chevron.forward") } }
                        ForEach(Array(session.webView.backForwardList.backList.suffix(8).reversed().enumerated()), id: \.offset) { _, item in
                            Button(item.title?.isEmpty == false ? item.title! : item.url.absoluteString) { session.webView.go(to: item) }
                        }
                    }
                if session.canGoForward { circle("chevron.forward", "Forward") { session.goForward() }.transition(.scale.combined(with: .opacity)) }
                if workspace.showCommandBar { Color.clear.frame(maxWidth: .infinity).frame(height: 44) } else { address }
                if hasMedia {
                    // V30: tik = meteen het mediapaneel met de afspeelbediening (geen extra balk meer),
                    // vasthouden = instellingen.
                    HoldButton(action: { feedback &+= 1; showingMedia = true }, hold: { actions.openSettings() }) {
                        Image(systemName: session.isPlaying || speaking ? "waveform" : "play.circle").font(.system(size: 16, weight: .medium))
                            .symbolEffect(.variableColor.iterative, isActive: (session.isPlaying || speaking) && !reduceMotion)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(theme.foreground.opacity(0.08))).contentShape(Circle())
                    }
                    .foregroundStyle(theme.foreground)
                    .accessibilityLabel("Media controls · hold for settings")
                    .accessibilityIdentifier("phone.media")
                    .popover(isPresented: $showingMedia, arrowEdge: .bottom) {
                        PhoneMediaPanel(session: session, settings: settings, actions: actions)
                            .environment(\.joeToepTheme, theme).tint(theme.accent)
                            .presentationCompactAdaptation(.popover)
                    }
                    .transition(.scale.combined(with: .opacity))
                }
                if DownloadsButton.visible(fileDownloads) {   // V30.2: alleen tijdens/na een download
                    DownloadsButton(size: 44, iconSize: 16, edge: .bottom) { workspace.showDownloads = true }
                        .background(Circle().fill(theme.foreground.opacity(0.08)))
                        .transition(.scale.combined(with: .opacity))
                }
                tabsButton
            }
        }
        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 2)
        .background(theme.background.ignoresSafeArea(edges: .bottom))
        .animation(Motion.quick(), value: session.canGoForward)
        .animation(Motion.quick(), value: hasMedia)
        .animation(Motion.spring(), value: DownloadsButton.visible(fileDownloads))
        .sensoryFeedback(.selection, trigger: feedback)
        .onReceive(NotificationCenter.default.publisher(for: .joeToepClearTheWay)) { _ in pendingAction = nil; showingMenu = false; showingMedia = false }   // V34.1
        .sheet(isPresented: $showingMenu, onDismiss: { let run = pendingAction; pendingAction = nil; run?() }) {
            PhoneMenu(workspace: workspace, session: session, settings: settings, actions: actions) { action in pendingAction = action; showingMenu = false }
                .environment(\.joeToepTheme, theme).tint(theme.accent)
                .preferredColorScheme(theme.style.colorScheme)
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("phone.bar")
    }

    // MARK: Adres

    private var siteName: String {
        if session.showsNewTabPage { return "Search or enter address" }
        return session.shownURL?.host?.replacingOccurrences(of: "www.", with: "").replacingOccurrences(of: "m.youtube", with: "youtube") ?? "Search or enter address"
    }
    private var address: some View {
        HStack(spacing: 0) {
            Button { showingMenu = true } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(theme.secondary)
            .accessibilityLabel("Menu").accessibilityIdentifier("phone.menu")
            HStack(spacing: 5) {
                if workspace.selected.isPrivate { Image(systemName: "eyeglasses").font(.caption) }
                if session.isTabMuted { Image(systemName: "speaker.slash.fill").font(.caption2) }
                Text(siteName).font(.callout).lineLimit(1)
            }
            .foregroundStyle(theme.foreground)
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            .offset(x: drag.width * 0.2)   // V30.1: de pagina zelf schuift nu mee; de tekst volgt licht
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Address, \(siteName)").accessibilityAddTraits(.isButton).accessibilityIdentifier("phone.address")
            .accessibilityAction { workspace.requestEditAddress() }
            Button { if session.isLoading { session.stopLoading() } else { session.reload() } } label: {
                Image(systemName: session.isLoading ? "xmark" : "arrow.clockwise").font(.system(size: 13, weight: .medium)).frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(theme.secondary)
            .accessibilityLabel(session.isLoading ? "Stop" : "Reload")
        }
        .background(Capsule().fill(theme.foreground.opacity(0.08)))
        .modifier(AddressMorph(namespace: addressNamespace))
        .overlay { FluidProgressBar(session: session, color: theme.accent).allowsHitTesting(false).accessibilityHidden(true) }   // V34.1
        .clipShape(Capsule())
        .contentShape(Capsule())
        // Tik en veeg samen op de hele pil: de knoppen links en rechts houden voorrang op hun eigen tik.
        .onTapGesture {
            // Een korte veeg telt voor iOS soms ook als tik: dan opende de zoekbalk boven op het overzicht.
            // V29.2: even wachten tot het gebaar af is; iOS meldt de tik soms vóór het einde van de veeg.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                guard grip.axis == .undecided, Date().timeIntervalSince(lastDrag) > 0.35, !workspace.showTabGrid, !workspace.showCommandBar else { return }
                workspace.requestEditAddress()
            }
        }
        // V34.1: één keer kiezen tussen omhoog (overzicht) en opzij (andere tab); daarna blijft het gebaar dat.
        .simultaneousGesture(DragGesture(minimumDistance: 12)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                lastDrag = Date(); grip.movedAt = value.time
                if grip.axis == .undecided {
                    grip.axis = OverviewMath.axis(dx: value.translation.width, dy: value.translation.height)
                    guard grip.axis != .undecided else { return }
                    PhoneTabSwipe.shared.settle()
                    TabPreviewStore.shared.capture(workspace.selected)
                    grip.follows = grip.axis == .up && PhoneOverview.shared.begin()
                }
                if grip.axis == .sideways {   // V30.1: de pagina volgt je vinger (Safari).
                    drag = value.translation
                    PhoneTabSwipe.shared.track(dx: value.translation.width, canSwitch: workspace.visibleTabs.count > 1)
                } else if grip.follows { PhoneOverview.shared.drag(up: -value.translation.height, dx: value.translation.width) }
            }
            .onEnded { value in
                // Stilgehouden voor het loslaten: iOS meldt dan nog de vaart van de laatste beweging.
                // V34.2: gemeten op de klok van de aanraking. Was de app even druk (net geopend, of het voorbeeldplaatje maken), dan leek
                // een snelle veeg stilgehouden en veerde de pagina terug in plaats van het overzicht te openen.
                let still = value.time.timeIntervalSince(grip.movedAt) > 0.1
                lastDrag = Date()
                let speed = still ? 0 : -value.velocity.height, side = still ? 0 : value.velocity.width
                let axis = grip.axis, follows = grip.follows
                grip.reset()
                if axis == .up {
                    // V34.2: eerst de laatste stand van je vinger; die komt bij een korte veeg niet altijd nog via onChanged.
                    if follows { PhoneOverview.shared.drag(up: -value.translation.height, dx: value.translation.width) }
                    if follows { if PhoneOverview.shared.release(speed: speed, side: side) { feedback += 1 } }
                    else if OverviewMath.opens(up: -value.translation.height, speed: speed) { workspace.toggleTabOverview(); feedback += 1 }
                    return
                }
                guard axis == .sideways else { return }
                withAnimation(reduceMotion ? nil : Motion.quick()) { drag = .zero }
                let swipe = PhoneTabSwipe.shared
                switch BarSwipe.decide(dx: value.translation.width, dy: 0, predictedX: value.predictedEndTranslation.width) {
                case .none, .overview: swipe.cancel(velocity: value.velocity.width); return
                case .nextTab:
                    guard workspace.visibleTabs.count > 1 else { swipe.cancel(); return }
                    if reduceMotion { swipe.cancel(); workspace.selectNext() }
                    else { swipe.commit(step: 1, velocity: value.velocity.width) { workspace.selectNext() } }
                case .previousTab:
                    guard workspace.visibleTabs.count > 1 else { swipe.cancel(); return }
                    if reduceMotion { swipe.cancel(); workspace.selectPrevious() }
                    else { swipe.commit(step: -1, velocity: value.velocity.width) { workspace.selectPrevious() } }
                }
                feedback += 1
            })
        // V34.1: het systeem brak het gebaar af (melding, telefoontje); dan komt onEnded niet.
        .onChange(of: touching) { _, now in if !now { letGo() } }
        // V34.2: de pil verdwijnt onder je vinger vandaan (balk verbergt zich, zoekbalk van een widget): dan komt geen van beide,
        // en bleef de pagina verkleind of half opzij staan.
        .onDisappear { letGo() }
        .contextMenu {
            if let url = session.currentURL {
                Button { Clipboard.copy(url) } label: { Label("Copy Link", systemImage: "link") }
                ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
            }
            // Pas plakken als je tikt (iOS vraagt anders bij elk menu om toestemming).
            Button {
                if let text = UIPasteboard.general.string, let url = MediaPlatform.directURL(text) ?? MediaPlatform.resolved("auto", engine: settings.searchEngine).url(for: text, webEngine: settings.searchEngine) {
                    session.showsNewTabPage = false; session.load(url)
                }
            } label: { Label("Paste and Go", systemImage: "doc.on.clipboard") }
        }
    }

    /// Het gebaar is weg zonder einde: de pagina gaat terug naar haar plek.
    private func letGo() {
        guard grip.axis != .undecided else { return }
        if grip.follows { PhoneOverview.shared.abort() }
        if grip.axis == .sideways { PhoneTabSwipe.shared.cancel(); drag = .zero }
        grip.reset()
    }

    private var tabsButton: some View {
        Button { workspace.toggleTabOverview(); feedback += 1 } label: {
            Text("\(min(workspace.visibleTabs.count, 99))").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())   // V29.3: het getal rolt bij een nieuwe tab of Space
                .frame(width: 22, height: 22)
                .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(lineWidth: 1.6))
                .frame(width: 44, height: 44)
                .background(Circle().fill(theme.foreground.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle()).foregroundStyle(theme.foreground)
        .offset(x: tabsNudge)   // V29.3: de knop schuift een stukje mee met je vinger
        .contextMenu {
            Button { workspace.requestNewTab() } label: { Label("New Tab", systemImage: "plus") }
            Button { workspace.addPrivateTab() } label: { Label("New Private Tab", systemImage: "eyeglasses") }
            if !workspace.closedTabs.isEmpty { Button { workspace.reopenClosedTab() } label: { Label("Reopen Closed Tab", systemImage: "arrow.uturn.backward") } }
            Divider()
            Button(role: .destructive) { workspace.close(workspace.selected) } label: { Label("Close This Tab", systemImage: "xmark") }
        }
        // V29.2: opzij vegen over de tabsknop = naar de vorige/volgende Space.
        .simultaneousGesture(DragGesture(minimumDistance: 16).onChanged { v in
            guard V26Prefs.spacesEnabled(), workspace.spaces.count > 1, abs(v.translation.width) > abs(v.translation.height) else { return }
            tabsNudge = CGFloat(SpaceSwipe.rubber(Double(v.translation.width), limit: 16))
        }.onEnded { v in
            guard V26Prefs.spacesEnabled(), workspace.spaces.count > 1 else { tabsNudge = 0; return }
            var s = SpaceSwipe(); s.threshold = 40; s.track(dx: v.translation.width, dy: v.translation.height)
            let step = s.finish(velocityX: v.velocity.width)
            withAnimation(Motion.swipe(velocity: SpaceSwipe.springVelocity(Double(v.velocity.width), remaining: Double(tabsNudge)))) {
                if step != 0 { workspace.switchToNeighbourSpace(step) }
                tabsNudge = 0
            }
            if step != 0 { feedback += 1 }
        })
        .accessibilityLabel("\(workspace.visibleTabs.count) tabs").accessibilityIdentifier("phone.tabs")
        .accessibilityAction(named: "Next Space") { workspace.switchToNeighbourSpace(1) }
        .accessibilityAction(named: "Previous Space") { workspace.switchToNeighbourSpace(-1) }
    }

    private func circle(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(width: 44, height: 44)
                .background(Circle().fill(theme.foreground.opacity(0.08))).contentShape(Circle())
        }
        .buttonStyle(PressStyle()).foregroundStyle(theme.foreground).accessibilityLabel(label)
    }
}


/// Het "…"-menu als rustige lijst: vier snelle knoppen bovenaan, daaronder alles per onderwerp.
struct PhoneMenu: View {
    @ObservedObject var workspace: BrowserWorkspace
    @ObservedObject var session: WebSession
    @ObservedObject var settings: AppSettings
    @ObservedObject private var library = BrowserLibrary.shared
    let actions: WorkspaceActions
    /// Sluit het menu en voert de actie daarna uit (zodat een volgend venster netjes kan openen).
    let run: (@escaping () -> Void) -> Void
    @Environment(\.joeToepTheme) private var theme

    private var tab: BrowserTab { workspace.selected }
    private var hasMedia: Bool { session.isPlaying || session.isInPictureInPicture || NavigationPolicy.isPlaybackPage(session.currentURL) }

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    // V34.1: een tab zonder pagina (niet geladen, tegengehouden) heeft wél een adres om te delen of te bewaren.
                    if let url = session.shownURL {
                        ShareLink(item: url) { quickLabel("Share", "square.and.arrow.up") }.buttonStyle(.plain)
                    }
                    let saved = library.isBookmarked(session.shownURL)
                    quick(saved ? "Saved" : "Bookmark", saved ? "bookmark.fill" : "bookmark", enabled: session.shownURL != nil) { actions.toggleBookmark() }
                    quick("Find", "magnifyingglass", enabled: session.hasPage) { actions.find() }
                    quick("Settings", "gearshape") { actions.openSettings() }
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section("Page") {
                let desktop = session.effectivePresentation == .desktop, page = session.hasPage   // V34.1
                row(session.isReaderActive ? "Close Reader" : "Reader View", "doc.plaintext", enabled: page) { session.toggleReader() }
                row("Read Aloud", "speaker.wave.2", enabled: page) { session.readAloud() }   // V34.3
                let waiting = library.isSavedForLater(session.shownURL)
                row(waiting ? "Saved for Later" : "Save for Later", waiting ? "clock.fill" : "clock.badge.checkmark", enabled: page && !waiting) { workspace.saveForLater() }
                row(desktop ? "Mobile Website" : "Desktop Website", desktop ? "iphone" : "desktopcomputer") { session.requestSite(desktop ? .mobile : .desktop) }
                HStack {
                    Label("Zoom", systemImage: "textformat.size").foregroundStyle(theme.foreground)
                    Spacer()
                    Button { session.zoom(by: -0.1) } label: { Image(systemName: "minus").frame(width: 34, height: 30).contentShape(Rectangle()) }.buttonStyle(.borderless)
                    Button("\(Int((session.effectiveZoom * 100).rounded()))%") { session.resetZoom() }.buttonStyle(.borderless).monospacedDigit().frame(minWidth: 48)
                    Button { session.zoom(by: 0.1) } label: { Image(systemName: "plus").frame(width: 34, height: 30).contentShape(Rectangle()) }.buttonStyle(.borderless)
                }
                .tint(theme.foreground).disabled(!page).opacity(page ? 1 : 0.4)
                row("Site Settings", "slider.horizontal.3") { workspace.panel = .site }
                row("Note", "note.text") { workspace.panel = .note }
                if V26Prefs.assistantEnabled() { row("Summarise Page", "sparkles", enabled: page) { actions.toggleAssistant() } }
                if V26Prefs.boostsEnabled(), session.boostSite != nil {
                    row("Boost This Site", "paintbrush.pointed") { actions.editBoost() }
                    row("Zap Elements", "bolt", enabled: page) { actions.zap() }
                }
                row("Copy as Markdown", "text.quote", enabled: page) { workspace.copyMarkdown() }
                row("Copy Screenshot", "camera.viewfinder", enabled: page) { session.copyScreenshot() }
                row("Save as PDF", "doc.richtext", enabled: page) { session.sharePDF() }
            }
            if hasMedia {
                let extras = MediaExtras.shared.state(for: session)
                Section("Media") {
                    row(extras.audioOnly ? "Show Video" : "Audio Only", "waveform") { MediaExtras.shared.toggleAudioOnly(on: session) }
                    row(extras.loop ? "Stop Looping" : "Loop", "repeat") { MediaExtras.shared.toggleLoop(on: session) }
                    row("Volume Boost (\(Int(extras.boost * 100))%)", "speaker.plus") { MediaExtras.shared.setBoost(extras.boost >= 2.99 ? 1 : extras.boost + 0.5, on: session) }
                    row("Save Frame", "camera") { MediaExtras.shared.captureFrame(from: session) }
                    row("Sleep Timer, 30 min", "moon.zzz") { SpotifyCoordinator.shared.startSleepTimer(minutes: 30) }
                }
            }
            Section("Tab") {
                row("New Private Tab", "eyeglasses") { workspace.addPrivateTab() }
                row(session.isTabMuted ? "Unmute" : "Mute", session.isTabMuted ? "speaker.wave.2" : "speaker.slash") { session.toggleTabMuted() }
                row(tab.pinned ? "Unpin" : "Pin", tab.pinned ? "pin.slash" : "pin") { workspace.togglePin(tab) }
                if tab.leftPinnedPage { row("Back to Pinned Page", "arrow.uturn.left") { workspace.returnToPinnedPage(tab) } }
                row("Rename", "pencil") { workspace.panel = .rename(tab.id) }
                row("Duplicate", "plus.square.on.square") { workspace.duplicate(tab) }
            }
            // V34: wat de Mac in de menubalk heeft.
            Section("All Tabs") {
                row("Reopen Closed Tab", "arrow.uturn.backward", enabled: !workspace.closedTabs.isEmpty) { workspace.reopenClosedTab() }
                row("Tidy Tabs by Site", "wand.and.sparkles") { workspace.tidyTabs() }
                row("Close Duplicate Tabs", "square.on.square.dashed") { workspace.closeDuplicateTabs() }
                row("Sleep Idle Tabs", "moon.zzz") { workspace.sleepIdleTabs() }
                row("Task Manager", "gauge.with.dots.needle.33percent") { workspace.panel = .tasks }
                row("Pause Everything", "pause.circle") { MediaHub.shared.scan(); MediaHub.shared.pauseAll() }
            }
            Section("JoeToep") {
                row("Bookmarks & History", "books.vertical") { actions.showLibrary() }
                row("Later", "clock") { actions.showLater() }   // V34.3
                row("Downloads", "arrow.down.circle") { workspace.showDownloads = true }
                row("Force Refresh", "arrow.triangle.2.circlepath") { session.forceRefresh() }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(16)
        .scrollContentBackground(.hidden)
        .presentationBackground(theme.background)   // dekkend: goed leesbaar boven elke pagina
        .accessibilityIdentifier("phone.menu.list")
    }

    private func row(_ title: String, _ symbol: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button { run(action) } label: {
            Label(title, systemImage: symbol).foregroundStyle(theme.foreground).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }
    private func quick(_ title: String, _ symbol: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button { run(action) } label: { quickLabel(title, symbol) }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }
    private func quickLabel(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 18)).frame(height: 22)
            Text(title).font(.caption).lineLimit(1)
        }
        .foregroundStyle(theme.foreground)
        .frame(maxWidth: .infinity, minHeight: 68)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.foreground.opacity(0.07)))
        .contentShape(Rectangle())
    }
}
#endif

#if os(iOS)
/// V30: het mediapaneel achter de mediaknop: afspeelbediening van deze tab bovenaan, daaronder alles wat
/// in andere tabs (of Spotify) speelt.
struct PhoneMediaPanel: View {
    @ObservedObject var session: WebSession
    @ObservedObject var settings: AppSettings
    let actions: WorkspaceActions
    var body: some View {
        VStack(spacing: 0) {
            PlayerControlBar(session: session, settings: settings, availableWidth: 340, actions: actions,
                             showSettings: actions.openSettings, part: .media, fixedButtonSize: 40)
                .padding(.horizontal, 8).padding(.vertical, 10)
            Divider()
            MediaHubPanel()
        }
        .frame(width: 340)
    }
}
#endif
