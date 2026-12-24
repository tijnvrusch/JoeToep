// V21 — Verticale tabs in een zijbalk, zoals Arc en Dia (Mac en iPad).
//
// Van boven naar beneden: venster-knopjes + navigatie · adres-"pil" (opent de zwevende zoekbalk)
// · vastgezette tabs als tegels · groepen (in-/uitklapbaar, met kleur) · losse tabs · "+ Nieuwe tab"
// · onderaan de overige knoppen en een mini Now Playing. Slepen zet tabs in een groep, bij de
// vastgezette tabs of weer los. De zijbalk kan in-/uitklappen (⌘S) en automatisch verschijnen
// als je de muis naar de linkerrand beweegt.
import SwiftUI
import Combine
#if os(iOS)
import UIKit
#endif

enum SidebarPrefs {
    static func enabled(_ setting: Bool) -> Bool {
        #if os(macOS)
        return setting
        #else
        return setting && UIDevice.current.userInterfaceIdiom == .pad
        #endif
    }
}

struct SidebarView: View {
    @ObservedObject var workspace: BrowserWorkspace
    @ObservedObject var settings: AppSettings
    var actions: WorkspaceActions
    var topInset: CGFloat
    /// Mac: ruimte voor de venster-knopjes links in de bovenste rij.
    var leadingInset: CGFloat = 0
    @AppStorage("sidebarWidthV21") private var width = 250.0
    @AppStorage("sidebarShowNowPlayingV21") private var showNowPlaying = true
    @AppStorage("sidebarShowURLV21") private var showURL = true
    // V26: Spaces (Arc).
    @AppStorage(V26Prefs.Key.spacesEnabled) private var spacesEnabled = true
    @AppStorage(V26Prefs.Key.spaceSwitcher) private var spaceSwitcher = true
    // V28: ruimte en rust (zie Design/Air.swift).
    @AppStorage(Air.key) private var spacing = 1.0
    @AppStorage(Air.cardKey) private var floatingPage = true
    @AppStorage(Air.quietKey) private var quiet = true
    @AppStorage(Air.mediaButtonsKey) private var mediaButtonsOnlyWithMedia = true
    private var air: CGFloat { Air.clamp(spacing) }
    @AppStorage(V29Prefs.sidebarSwipe) private var sidebarSwipe = true
    @State private var hovering = false
    /// V29.3: de Spaces als pagina's naast elkaar (zie SpacePager.swift); alleen de pager leest de veegstand.
    @State private var pager = SpacePagerModel()
    private func switchSpace(_ step: Int) { workspace.switchToNeighbourSpace(step) }
    #if os(iOS)
    /// iPad: met één vinger opzij vegen over de lijst (verticaal scrollen blijft gewoon werken).
    private var spaceDragGesture: some Gesture {
        DragGesture(minimumDistance: 24).onChanged { v in
            guard spacesEnabled, workspace.spaces.count > 1 else { return }
            if !pager.tracking { pager.begin() }
            pager.drag(dx: v.translation.width, dy: v.translation.height)
        }.onEnded { v in
            guard spacesEnabled, workspace.spaces.count > 1 else { pager.cancel(); return }
            pager.end(velocity: v.velocity.width, switchTo: switchSpace)
        }
    }
    #endif
    @AppStorage(V26Prefs.Key.pinnedEverywhere) private var pinnedEverywhere = true
    @AppStorage(V26Prefs.Key.splitEnabled) private var splitEnabled = true
    /// V22.2: breedte bij het begin van het verslepen van de rand.
    @State private var dragStartWidth: Double?
    @Environment(\.joeToepTheme) private var theme
    @Environment(\.openWindow) private var openWindow

    private var pinnedFixed: Bool { spacesEnabled && pinnedEverywhere && !workspace.pinnedTabs.isEmpty }

    var body: some View {
        VStack(spacing: 12 * air) {
            header
            if showURL { addressPill }
            // V29.3: vastgezette tabs (in elke Space) blijven staan; alleen de lijst van de Space schuift, zoals Arc.
            if pinnedFixed { SidebarSpacePage(workspace: workspace, space: workspace.activeSpaceID, hovering: hovering, part: .pinned) }
            SpacePager(workspace: workspace, model: pager) { id in
                ScrollView {
                    SidebarSpacePage(workspace: workspace, space: id, hovering: hovering, part: pinnedFixed ? .list : .all)
                }
                .scrollIndicators(.never)
            }
            #if os(iOS)
            .simultaneousGesture(spaceDragGesture)
            #endif
            footer
        }
        .padding(.top, topInset)
        .frame(width: width)
        .background { if !floatingPage { SidebarBackdrop(workspace: workspace) } }   // V28: anders ligt één vlak achter alles
        .onHover { hovering = $0 }
        #if os(macOS)
        .background {
            if spacesEnabled && sidebarSwipe && workspace.spaces.count > 1 {
                SidebarSwipe(pager: pager, switchTo: switchSpace)   // V29.3: pagina's volgen je vingers
            }
        }
        #endif
        .overlay(alignment: .trailing) { resizeHandle }
        .accessibilityIdentifier("sidebar")
    }

    // MARK: Bovenkant

    private var header: some View {
        HStack(spacing: 0) {
            PlayerControlBar(session: workspace.selected.session, settings: settings, availableWidth: width, actions: actions,
                             showSettings: actions.openSettings, part: .leading, fixedButtonSize: 28)
                .id(workspace.selectedID)
            Spacer(minLength: 0)
        }
        .padding(.leading, 6 + leadingInset).padding(.trailing, 6)
        .frame(height: 36)
        .background(WindowDragArea())
    }

    private var addressPill: some View {
        Button { workspace.requestEditAddress() } label: {
            HStack(spacing: 8) {
                Image(systemName: workspace.selected.isPrivate ? "eyeglasses" : "magnifyingglass").font(.caption)
                Text(workspace.selected.currentURL?.host?.replacingOccurrences(of: "www.", with: "") ?? "Search or enter address")
                    .font(.callout).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(theme.secondary)
            .padding(.horizontal, 12).frame(height: 36 * air)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.foreground.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .help("Search or enter address (⌘L)")
    }

    // MARK: Onderkant

    private var footer: some View {
        VStack(spacing: 12 * air) {
            if showNowPlaying { SidebarNowPlaying(workspace: workspace) }
            if spacesEnabled && spaceSwitcher {
                // V29: met één Space pas zichtbaar als je de zijbalk aanwijst (de plek blijft vrij, dus niets verspringt).
                SpaceSwitcherBar(workspace: workspace).opacity(workspace.spaces.count > 1 || hovering || !quiet ? 1 : 0)
                    .allowsHitTesting(workspace.spaces.count > 1 || hovering || !quiet)
            }
            // V29: past altijd; de mediaknoppen zitten achter één knop.
            PlayerControlBar(session: workspace.selected.session, settings: settings, availableWidth: width, actions: actions,
                             showSettings: actions.openSettings, part: .trailing, fixedButtonSize: 30, hidesIdleMediaButtons: mediaButtonsOnlyWithMedia)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(workspace.selectedID)
            .padding(.horizontal, 8)
        }
        .padding(.bottom, 12 * air)
    }

    private var resizeHandle: some View {
        Rectangle().fill(Color.clear).frame(width: 6).contentShape(Rectangle())
            #if os(macOS)
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            #endif
            .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                // V22.2: vanaf de breedte bij het begin van het slepen rekenen (translation is cumulatief).
                let start = dragStartWidth ?? width
                if dragStartWidth == nil { dragStartWidth = width }
                width = min(420, max(190, start + value.translation.width))
            }.onEnded { _ in dragStartWidth = nil })
    }

}

/// V29.3: de inhoud van één Space in de zijbalk (vastgezette tabs, kop, groepen, losse tabs).
/// Een eigen view zonder closures, zodat SwiftUI hem overslaat als alleen de veegstand verandert.
struct SidebarSpacePage: View {
    enum Part { case all, pinned, list }
    @ObservedObject var workspace: BrowserWorkspace
    let space: UUID
    var hovering = false
    var part: Part = .all
    @AppStorage("sidebarPinnedColumnsV21") private var pinnedColumns = 4
    @AppStorage("sidebarCompactRowsV21") private var compactRows = false
    @AppStorage(V26Prefs.Key.spacesEnabled) private var spacesEnabled = true
    @AppStorage(Air.key) private var spacing = 1.0
    @AppStorage(Air.quietKey) private var quiet = true
    private var air: CGFloat { Air.clamp(spacing) }
    @State private var renaming: UUID?
    @State private var renameText = ""
    @State private var dropTarget: String?
    /// V29.3: de selectie glijdt van rij naar rij (elke pagina een eigen naamruimte).
    @Namespace private var selection
    @Environment(\.joeToepTheme) private var theme

    private var pinned: [BrowserTab] { workspace.pinnedTabs(space: space) }
    private var spaceInfo: BrowserSpace? { workspace.spaces.first { $0.id == space } }

    var body: some View {
        if part == .pinned {
            pinnedGrid.padding(.horizontal, 10)
        } else {
            VStack(alignment: .leading, spacing: 16 * air) {
                if part == .all && (!pinned.isEmpty || dropTarget == "pinned") { pinnedGrid }
                if spacesEnabled && (workspace.spaces.count > 1 || !quiet) { SpaceTitleRow(workspace: workspace, space: spaceInfo, showsMenu: hovering || !quiet) }
                ForEach(workspace.groups(space: space)) { group in groupSection(group) }
                looseSection
            }
            .padding(.horizontal, 10)
            .padding(.top, 2).padding(.bottom, 16 * air)
            // V29.3: nieuwe tabs schuiven erin, gesloten tabs vallen weg, de selectie glijdt mee.
            .animation(Motion.spring(0.34), value: workspace.selectedID)
            .animation(Motion.spring(0.34), value: workspace.tabs(in: nil, space: space).map(\.id))
        }
    }

    // MARK: Vastgezette tabs (tegels)

    private var pinnedGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8 * air), count: max(2, pinnedColumns)), spacing: 8 * air) {
            ForEach(pinned) { tab in
                PinnedTile(tab: tab, session: tab.session, selected: tab.id == workspace.selectedID)
                    .onTapGesture { DispatchQueue.main.async { if Date().timeIntervalSince(TabAudioIcon.lastAction) > 0.4 { workspace.select(tab) } } }
                    .contextMenu { tabMenu(tab) }
                    .draggable(tab.id.uuidString)
                    .accessibilityAddTraits(tab.id == workspace.selectedID ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { workspace.select(tab) }   // V33
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 12).fill(dropTarget == "pinned" ? theme.accent.opacity(0.15) : .clear))
        .dropDestination(for: String.self) { items, _ in
            guard let tab = tab(from: items) else { return false }
            // V22.2: via setPinned → herordenen + opslaan (niet alleen de vlag omzetten).
            workspace.setPinned(tab, true); return true
        } isTargeted: { dropTarget = $0 ? "pinned" : (dropTarget == "pinned" ? nil : dropTarget) }
    }

    @ViewBuilder private func groupSection(_ group: TabGroup) -> some View {
        let members = workspace.tabs(in: group.id, space: space)
        VStack(alignment: .leading, spacing: 4 * air) {
            HStack(spacing: 8) {
                Image(systemName: group.collapsed ? "chevron.right" : "chevron.down").font(.caption2.weight(.bold))
                    .foregroundStyle(theme.secondary).frame(width: 12)
                Circle().fill(group.swiftUIColor).frame(width: 8, height: 8)
                if renaming == group.id {
                    TextField("Group name", text: $renameText).textFieldStyle(.plain).font(.callout.weight(.semibold))
                        .onSubmit { workspace.renameGroup(group.id, to: renameText); renaming = nil }
                } else {
                    Text(group.name).font(.callout.weight(.semibold)).lineLimit(1)
                }
                Spacer()
                Text("\(members.count)").font(.caption2).foregroundStyle(theme.secondary)
            }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(Motion.quick()) { workspace.toggleGroupCollapsed(group.id) } }
            .accessibilityAction(named: "Expand or collapse") { workspace.toggleGroupCollapsed(group.id) }   // V33
            .contextMenu {
                Button("Rename") { renameText = group.name; renaming = group.id }
                Menu("Colour") {
                    ForEach(TabGroup.palette, id: \.self) { c in Button(c.capitalized) { workspace.recolorGroup(group.id, to: c) } }
                }
                Button("New tab in group") { workspace.addTab(url: nil); workspace.setGroup(workspace.selected, to: group.id) }
                Divider()
                Button("Ungroup tabs") { workspace.removeGroup(group.id, closingTabs: false) }
                Button("Close group", role: .destructive) { workspace.removeGroup(group.id, closingTabs: true) }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(dropTarget == group.id.uuidString ? group.swiftUIColor.opacity(0.2) : .clear))
            .dropDestination(for: String.self) { items, _ in
                guard let tab = tab(from: items) else { return false }
                workspace.setGroup(tab, to: group.id); return true
            } isTargeted: { dropTarget = $0 ? group.id.uuidString : (dropTarget == group.id.uuidString ? nil : dropTarget) }
            if !group.collapsed {
                ForEach(members) { tab in row(tab, accent: group.swiftUIColor).padding(.leading, 10) }
            }
        }
    }

    private var looseSection: some View {
        VStack(alignment: .leading, spacing: 4 * air) {
            HStack {
                Text("Tabs").font(.caption.weight(.semibold)).foregroundStyle(theme.secondary)
                    .opacity(hovering || !quiet || !pinned.isEmpty || !workspace.groups(space: space).isEmpty ? 1 : 0)   // V29
                Spacer()
                if hovering && workspace.tabs(in: nil, space: space).count > 3 {
                    Button { withAnimation(Motion.quick()) { _ = workspace.tidyTabs() } } label: { Image(systemName: "wand.and.sparkles") }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(theme.secondary).help("Group these tabs by site")   // V29
                }
                Button("Clear") { withAnimation(Motion.quick()) { workspace.clearLooseTabs() } }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(theme.secondary)
                    .opacity(hovering || !quiet ? 1 : 0)   // V28: rustig tot je de zijbalk gebruikt
                    .allowsHitTesting(hovering || !quiet)   // V29: onzichtbaar = niet aanklikbaar
                    .help("Close all loose tabs (pinned tabs and groups stay)")
            }
            .padding(.horizontal, 8).padding(.bottom, 2)
            .dropDestination(for: String.self) { items, _ in
                guard let tab = tab(from: items) else { return false }
                // V22.2: via setPinned → herordenen + opslaan.
                workspace.setGroup(tab, to: nil); workspace.setPinned(tab, false); return true
            }
            Button { workspace.requestNewTab() } label: {
                Label("New Tab", systemImage: "plus").font(.callout)
                    .foregroundStyle(theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).frame(height: (compactRows ? 30 : 38) * air)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sidebar.newTab")
            ForEach(workspace.tabs(in: nil, space: space)) { tab in row(tab, accent: nil).transition(.opacity.combined(with: .offset(y: -6))) }
        }
    }

    private func row(_ tab: BrowserTab, accent: Color?) -> some View {
        SidebarTabRow(tab: tab, session: tab.session, selected: tab.id == workspace.selectedID, compact: compactRows, air: air, quiet: quiet,
                      accent: accent, selectionSpace: selection, close: { workspace.close(tab) }, select: { workspace.select(tab) })
            .onTapGesture {
                // V22.2: zelfde bewaking als TabBarView.tapped(): een klik op het geluid-icoontje is geen tab-klik.
                if TabAudioIcon.selecting { workspace.select(tab); return }
                DispatchQueue.main.async { if Date().timeIntervalSince(TabAudioIcon.lastAction) >= 0.4 { workspace.select(tab) } }
            }
            .contextMenu { tabMenu(tab) }
            .draggable(tab.id.uuidString) { Text(tab.title).padding(6) }
            .dropDestination(for: String.self) { items, _ in
                guard let raw = items.first, let id = UUID(uuidString: raw), let moved = workspace.tabs.first(where: { $0.id == id }) else { return false }
                moved.pinned = tab.pinned; moved.groupID = tab.groupID; moved.spaceID = tab.spaceID   // V26: ook dezelfde Space
                return workspace.moveTab(id: id, before: tab.id)
            }
            .middleClick { workspace.close(tab) }
    }

    private func tabMenu(_ tab: BrowserTab) -> some View {
        TabMenu(workspace: workspace, tab: tab) { g in renameText = g.name; renaming = g.id }   // V29: gedeeld menu
    }

    private func tab(from items: [String]) -> BrowserTab? {
        guard let raw = items.first, let id = UUID(uuidString: raw) else { return nil }
        return workspace.tabs.first { $0.id == id }
    }
}

/// Eén tab als rij in de zijbalk.
struct SidebarTabRow: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var session: WebSession
    let selected: Bool
    var compact = false
    var air: CGFloat = 1
    var quiet = true
    var accent: Color?
    /// V29.3: gedeelde naamruimte, zodat de selectie van rij naar rij glijdt.
    var selectionSpace: Namespace.ID? = nil
    let close: () -> Void
    /// V22: naar deze tab wisselen (voor het geluid-icoontje).
    var select: (() -> Void)? = nil
    @State private var hovering = false
    @State private var showPreview = false             // V31
    @State private var previewTask: Task<Void, Never>?
    @Environment(\.joeToepTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if session.isLoading && !session.isPlaying { ProgressView().controlSize(.mini) }
                else if TabAudioIcon.isActionable(tab, session) {
                    Button { TabAudioIcon.perform(tab, session, select: { select?() }) } label: {
                        Image(systemName: TabAudioIcon.symbol(tab, session, hovering: hovering, base: icon))
                            .themedIcon(theme, size: 12, active: session.isPlaying).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                else { Image(systemName: icon).themedIcon(theme, size: 12, active: session.isPlaying) }
            }
            .frame(width: 18)
            Text(tab.title).font(.callout.weight(selected ? .medium : .regular)).lineLimit(1)
                .foregroundStyle(selected ? theme.foreground : theme.foreground.opacity(session.isAsleep ? 0.5 : 0.85))   // V33: slapend = gedimd
            Spacer(minLength: 0)
            if session.isPlaying {
                Button { session.remoteToggle() } label: { Image(systemName: "pause.fill").font(.caption2) }
                    .buttonStyle(.plain).foregroundStyle(theme.accent).help("Pause")
            }
            if hovering || (selected && !quiet) {
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 22, height: 22).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(theme.secondary).accessibilityLabel("Close tab")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: (compact ? 30 : 38) * air)
        .background {
            ZStack {
                if hovering && !selected { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.foreground.opacity(0.06)) }
                if selected {
                    let fill = RoundedRectangle(cornerRadius: 11, style: .continuous).fill((accent ?? theme.foreground).opacity(0.12))
                    if let selectionSpace { fill.matchedGeometryEffect(id: "selection", in: selectionSpace) } else { fill }
                }
            }
        }
        .contentShape(Rectangle())
        #if os(macOS)
        .onHover { inside in
            hovering = inside
            // V31 (Arc): muis even stil op een tab → klein voorbeeld van de pagina ernaast.
            previewTask?.cancel()
            guard inside, !selected, V31Prefs.hoverPreview else { showPreview = false; return }
            previewTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(550))
                if !Task.isCancelled && hovering { showPreview = true }
            }
        }
        .onDisappear { previewTask?.cancel(); showPreview = false }
        .popover(isPresented: $showPreview, arrowEdge: .trailing) { TabHoverPreview(tab: tab) }
        #else
        .help(tab.fullTitle)
        #endif
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        // V33: de rij was voor VoiceOver en hulpbediening een knop die niets deed.
        .accessibilityAction { select?() }
        .accessibilityAction(named: "Close tab", close)
        .accessibilityValue(session.isAsleep ? "Asleep" : "")
    }
    private var icon: String {
        if session.isAsleep { return "moon.zzz" }   // V33
        if session.isInPictureInPicture { return "pip" }
        if session.isPlaying { return session.isTabMuted ? "speaker.slash" : "speaker.wave.2" }
        if tab.isPrivate { return "eyeglasses" }
        return NavigationPolicy.isPlaybackPage(tab.currentURL) ? "play.rectangle" : "globe"
    }
}

enum V31Prefs {
    static let hoverKey = "tabHoverPreviewV31"
    static var hoverPreview: Bool { UserDefaults.standard.object(forKey: hoverKey) as? Bool ?? true }
}
#if os(macOS)
/// V31: voorbeeld van een tab in de zijbalk (het plaatje dat het taboverzicht ook gebruikt).
struct TabHoverPreview: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var previews = TabPreviewStore.shared
    /// V31.2: je eigen tabnaam gaat voor de paginatitel, net als in de zijbalk zelf.
    private var name: String { tab.customTitle ?? tab.fullTitle }
    private var host: String? { tab.currentURL?.host?.replacingOccurrences(of: "www.", with: "") }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image = previews.images[tab.id] {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(width: 260, height: 160, alignment: .top)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Text(name).font(.callout.weight(.medium)).lineLimit(2)
            if let host, host != name { Text(host).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(10).frame(width: 280, alignment: .leading)
        .allowsHitTesting(false)
    }
}
#endif

/// Vastgezette tab als tegel (bovenaan de zijbalk).
struct PinnedTile: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var session: WebSession
    let selected: Bool
    @Environment(\.joeToepTheme) private var theme
    var body: some View {
        VStack(spacing: 2) {
            ZStack(alignment: .topTrailing) {
                Text(String((tab.currentURL?.host?.replacingOccurrences(of: "www.", with: "") ?? tab.title).prefix(1)).uppercased())
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(selected ? Color.white : theme.foreground)
                    .frame(maxWidth: .infinity).frame(height: 44)
                if session.isPlaying { Circle().fill(theme.accent).frame(width: 7, height: 7).padding(4) }
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? theme.accent : theme.foreground.opacity(0.06)))
        .help(tab.fullTitle)
        .accessibilityLabel(tab.fullTitle)
    }
}

/// V33 — welke tabs nu spelen. De werkruimte meldt alleen tabwissels, niet dat een video start of stopt; daardoor bleef de
/// speler in de zijbalk soms op Spotify staan terwijl er een tab speelde.
@MainActor
final class PlayingTabs: ObservableObject {
    @Published private(set) var ids: Set<UUID> = []
    private var watch: AnyCancellable?
    init(_ workspace: BrowserWorkspace) {
        watch = workspace.$tabs
            .map { tabs in Publishers.MergeMany(tabs.map { $0.session.$isPlaying.removeDuplicates().map { _ in () } }).prepend(()) }
            .switchToLatest()
            .receive(on: DispatchQueue.main)   // @Published meldt vóór de wijziging; hierna klopt de stand
            .sink { [weak self, weak workspace] in
                guard let self, let workspace else { return }
                let now = Set(workspace.tabs.filter { $0.session.isPlaying }.map(\.id))
                if now != ids { ids = now }
            }
    }
}

/// Now Playing onderaan de zijbalk: wat er speelt (hier of Spotify).
/// V33 (zoals Arc): blijft staan als je pauzeert, toont de voortgang, en geeft bij aanwijzen 10 s terug/vooruit.
struct SidebarNowPlaying: View {
    @ObservedObject var workspace: BrowserWorkspace
    @ObservedObject private var spotify = SpotifyController.shared
    @State private var lastID: UUID?
    @StateObject private var playingTabs: PlayingTabs
    @State private var hovering = false
    @Environment(\.joeToepTheme) private var theme
    init(workspace: BrowserWorkspace) {
        self.workspace = workspace
        _playingTabs = StateObject(wrappedValue: PlayingTabs(workspace))
    }
    var body: some View {
        let playing = workspace.tabs.first { playingTabs.ids.contains($0.id) }
        // De gekozen tab zie je al; een gepauzeerde video elders blijft hier klaarstaan.
        let media = playing ?? workspace.tabs.first { $0.id == lastID && $0.id != workspace.selectedID && NavigationPolicy.isPlaybackPage($0.currentURL) }
        let track = spotify.current?.hasTrack == true
        Group {
            if let media, playing != nil || spotify.current?.playing != true || !track {
                MediaCard(tab: media, session: media.session, hovering: hovering, select: { workspace.select(media) }, dismiss: { lastID = nil })
            } else if track {
                HStack(spacing: 8) {
                    Image(systemName: "music.note").foregroundStyle(theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spotify.current?.track ?? "").font(.caption.weight(.semibold)).lineLimit(1)
                        Text(spotify.current?.artist ?? "").font(.caption2).foregroundStyle(theme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if hovering { MediaCard.button("backward.end.fill", "Previous track") { spotify.perform(.previous) } }
                    MediaCard.button(spotify.current?.playing == true ? "pause.fill" : "play.fill", "Play or pause") { spotify.perform(.playPause) }
                    if hovering { MediaCard.button("forward.end.fill", "Next track") { spotify.perform(.next) } }
                }
                .modifier(MediaCard.Frame())
            }
        }
        .onHover { hovering = $0 }
        .task(id: playing?.id) {
            // Pas onthouden als er echt even gespeeld is: YouTube meldt bij het laden soms een tel "speelt" terwijl
            // JoeToep het starten tegenhoudt.
            guard let id = playing?.id else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { lastID = id }
        }
    }
}

private struct MediaCard: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var session: WebSession
    let hovering: Bool
    let select: () -> Void, dismiss: () -> Void
    @State private var fraction = 0.0
    @State private var clock = ""
    @Environment(\.joeToepTheme) private var theme
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: session.isPlaying ? "play.rectangle.fill" : "play.rectangle").foregroundStyle(theme.accent).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.title).font(.caption.weight(.semibold)).lineLimit(1)
                Text(session.isPlaying ? (clock.isEmpty ? "Playing" : clock) : "Paused").font(.caption2).foregroundStyle(theme.secondary).lineLimit(1).monospacedDigit()
            }
            Spacer(minLength: 0)
            if hovering && !session.isAsleep { Self.button("gobackward.10", "Back 10 seconds") { session.remoteSeek(by: -10) } }
            Self.button(session.isPlaying ? "pause.fill" : "play.fill", session.isPlaying ? "Pause" : "Play") {
                if session.isAsleep { session.wake(play: true) } else { session.releaseQuiet(); session.remoteToggle() }
            }
            if hovering && !session.isAsleep { Self.button("goforward.10", "Forward 10 seconds") { session.remoteSeek(by: 10) } }
            if hovering && !session.isPlaying { Self.button("xmark", "Hide", dismiss) }
        }
        .modifier(Frame())
        .overlay(alignment: .bottomLeading) {
            if fraction > 0 {
                GeometryReader { g in Capsule().fill(theme.accent.opacity(0.8)).frame(width: max(2, g.size.width * fraction), height: 2).frame(maxHeight: .infinity, alignment: .bottom) }
                    .padding(.horizontal, 22).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .onTapGesture(perform: select)
        .onReceive(session.resumePointPublisher) { p in
            guard let p, let d = p.duration, d > 0 else { fraction = 0; clock = ""; return }
            fraction = min(1, max(0, p.time / d)); clock = MediaClock.text(p.time) + " / " + MediaClock.text(d)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.title).accessibilityAction(named: "Show tab", select)
    }
    static func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.caption).frame(width: 24, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
    struct Frame: ViewModifier {
        @Environment(\.joeToepTheme) private var theme
        func body(content: Content) -> some View {
            content.padding(.horizontal, 12).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.foreground.opacity(0.05)))
                .contentShape(Rectangle()).padding(.horizontal, 10)
        }
    }
}
