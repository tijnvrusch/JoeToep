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
    static var simple: Bool { simple(UserDefaults.standard.object(forKey: key) as? Bool ?? true) }   // V34.4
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
                        Button { session.goHome() } label: { BrowserAction.home.label() }
                        if session.canGoForward { Button { session.goForward() } label: { BrowserAction.forward.label() } }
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
            let context = ActionContext(workspace)
            if context.hasAddress { ActionButton(.copyLink, context, workspace); ActionButton(.share, context, workspace); ActionButton(.bookmark, context, workspace) }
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
            let context = ActionContext(workspace)
            ForEach([BrowserAction.newTab, .newPrivateTab, .reopenClosedTab]) { ActionButton($0, context, workspace) }
            Divider()
            ActionButton(.closeTab, context, workspace)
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

    var body: some View {
        let context = ActionContext(workspace)
        List {
            Section {
                HStack(spacing: 10) {
                    // V34.1: een tab zonder pagina (niet geladen, tegengehouden) heeft wél een adres om te delen of te bewaren.
                    ForEach(BrowserAction.quick) { action in
                        if action != .share { quick(action, context) }
                        else if context.hasAddress, let url = session.shownURL { ShareLink(item: url) { quickLabel(action, context) }.buttonStyle(.plain) }
                    }
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            // V34.4: dezelfde kopjes, namen en volgorde als het ⋯-menu op de Mac (`BrowserAction.groups`).
            ForEach(BrowserAction.groups) { group in
                if group != BrowserAction.media || context.hasMedia {
                    Section(group.title) {
                        ForEach(group.actions.filter { $0.isOffered(context) }) { action in
                            row(action, context)
                            if action == .siteLayout { zoomRow(context.hasPage) }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(16)
        .scrollContentBackground(.hidden)
        .presentationBackground(theme.background)   // dekkend: goed leesbaar boven elke pagina
        .accessibilityIdentifier("phone.menu.list")
    }

    private func zoomRow(_ page: Bool) -> some View {
        HStack {
            Label("Zoom", systemImage: "textformat.size").foregroundStyle(theme.foreground)
            Spacer()
            Button { session.zoom(by: -0.1) } label: { Image(systemName: "minus").frame(width: 34, height: 30).contentShape(Rectangle()) }.buttonStyle(.borderless).accessibilityLabel(BrowserAction.zoomOut.menuTitle)
            Button("\(Int((session.effectiveZoom * 100).rounded()))%") { session.resetZoom() }.buttonStyle(.borderless).monospacedDigit().frame(minWidth: 48)
            Button { session.zoom(by: 0.1) } label: { Image(systemName: "plus").frame(width: 34, height: 30).contentShape(Rectangle()) }.buttonStyle(.borderless).accessibilityLabel(BrowserAction.zoomIn.menuTitle)
        }
        .tint(theme.foreground).disabled(!page).opacity(page ? 1 : 0.4)
    }
    private func row(_ action: BrowserAction, _ context: ActionContext) -> some View {
        let enabled = action.isAvailable(context)
        return Button { run { action.run(workspace) } } label: {
            action.label(context).foregroundStyle(theme.foreground).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }
    private func quick(_ action: BrowserAction, _ context: ActionContext) -> some View {
        let enabled = action.isAvailable(context)
        return Button { run { action.run(workspace) } } label: { quickLabel(action, context) }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }
    private func quickLabel(_ action: BrowserAction, _ context: ActionContext) -> some View {
        VStack(spacing: 6) {
            Image(systemName: action.symbol(context)).font(.system(size: 18)).frame(height: 22)
            Text(action.shortTitle(context)).font(.caption).lineLimit(1)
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
