// V29 — iPhone en iPad: alle tabs als grote kaarten, per Space. Tik = openen, veeg opzij of ✕ = sluiten,
// lang indrukken = menu, slepen = herordenen.
#if os(iOS)
import SwiftUI

/// V34.3: sluiten ongedaan maken en meerdere tabs tegelijk kiezen.
@MainActor @Observable
final class TabGridModel {
    /// Wat je net sloot, laatste achteraan. Meer achter elkaar sluiten = in één keer terug.
    private(set) var closed: [BrowserWorkspace.ClosedBatch] = []
    var closedCount: Int { closed.reduce(0) { $0 + $1.count } }
    private(set) var selecting = false
    private(set) var picked: Set<UUID> = []
    @ObservationIgnored private var hide: Task<Void, Never>?

    func closing(in workspace: BrowserWorkspace, _ work: () -> Void) {
        guard let batch = workspace.undoable(work) else { return }
        withAnimation(Motion.spring(0.34)) { closed.append(batch) }
        hide?.cancel()
        hide = Task { [weak self] in
            // Met VoiceOver duurt het langer voor je bij de knop bent.
            var seconds = UIAccessibility.isVoiceOverRunning ? 20.0 : 6
            #if DEBUG
            let test = UserDefaults.standard.double(forKey: "testUndoSecondsV343"); if test > 0 { seconds = test }   // V34.3.1: een trage testmachine kijkt soms pas na 7 s
            #endif
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.forget()
        }
    }
    func forget() { hide?.cancel(); withAnimation(Motion.quick()) { closed = [] } }
    /// Laatste eerst: zo klopt elke plek weer precies.
    func undo(in workspace: BrowserWorkspace) {
        let batches = closed; hide?.cancel()
        withAnimation(Motion.spring(0.34)) { closed = []; batches.reversed().forEach { workspace.restore($0) } }
    }
    func start(_ tab: UUID? = nil) { withAnimation(Motion.quick()) { selecting = true; picked = tab.map { [$0] } ?? [] } }
    func stop() { withAnimation(Motion.quick()) { selecting = false; picked = [] } }
    func toggle(_ id: UUID) { if picked.remove(id) == nil { picked.insert(id) } }
    func pick(_ ids: [UUID]) { picked = Set(ids) }
    /// Alleen wat er nog is (een ander apparaat kan er intussen een gesloten hebben).
    func chosen(in workspace: BrowserWorkspace) -> [BrowserTab] { workspace.tabs.filter { picked.contains($0.id) } }
}

struct TabGrid: View {
    @ObservedObject var workspace: BrowserWorkspace
    @State private var grid = TabGridModel()   // V34.3
    @AppStorage(V26Prefs.Key.spacesEnabled) private var spacesEnabled = true
    @State private var query = ""
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    /// V29.3: de Spaces als pagina's naast elkaar (zie SpacePager.swift): de buur-Space schuift live mee.
    @State private var pager = SpacePagerModel()
    @State private var spaceHaptic = 0
    @Namespace private var spaceDot
    private var canSwipeSpaces: Bool { spacesEnabled && workspace.spaces.count > 1 && !searching && !grid.selecting }
    private var spaceSwipe: some Gesture {
        DragGesture(minimumDistance: 28).onChanged { v in   // na de kaartveeg (24), zodat die eerst kan claimen
            // V34.3: bij een snelle veeg meldt de kaart zich soms net ná ons; dan ging de tab dicht én je naar een andere Space.
            if pager.cardSwiping { if pager.tracking { pager.cancel() }; return }
            guard canSwipeSpaces else { return }
            if !pager.tracking { pager.begin() }
            let was = pager.passedThreshold
            pager.drag(dx: v.translation.width, dy: v.translation.height)
            if pager.passedThreshold != was { spaceHaptic += 1 }
        }.onEnded { v in
            defer { pager.cardSwiping = false }
            guard pager.tracking else { return }
            guard canSwipeSpaces, !pager.cardSwiping else { pager.cancel(); return }
            pager.end(velocity: v.velocity.width) { workspace.switchToNeighbourSpace($0) }
        }
    }
    @Environment(\.joeToepTheme) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var wide: Bool { sizeClass == .regular }
    private var shown: [BrowserTab] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return workspace.visibleTabs }
        // Zoeken gaat over alle Spaces.
        return TabSearch.tabs(q, in: workspace.tabs)   // V34: net zo slim als de zoekbalk
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    SpacePager(workspace: workspace, model: pager) { id in
                        TabGridPage(workspace: workspace, space: id, query: "", wide: wide, pager: pager, grid: grid)
                    }
                } else {
                    TabGridPage(workspace: workspace, space: workspace.activeSpaceID, query: query, wide: wide, pager: pager, grid: grid)
                }
            }
            // Een veeg op een kaart blijft "sluiten" (die kaart meldt zich); elders = andere Space.
            .simultaneousGesture(spaceSwipe)
            // V34.3: net gesloten → één tik terug.
            .overlay(alignment: .bottom) { if grid.closedCount > 0 && !grid.selecting { undoPill.transition(.move(edge: .bottom).combined(with: .opacity)) } }
            if grid.selecting { selectFooter.transition(.opacity) } else { footer.transition(.opacity) }
        }
        .background {
            // V34.3: een tik naast een knop hoort hier te blijven; hij kwam bij de balk eronder terecht.
            SidebarBackdrop(workspace: workspace).ignoresSafeArea()
            Color.clear.contentShape(Rectangle()).onTapGesture {}.ignoresSafeArea().accessibilityHidden(true)
        }
        .sensoryFeedback(.selection, trigger: spaceHaptic)
        .sensoryFeedback(.impact(weight: .medium), trigger: workspace.activeSpaceID)
        .sensoryFeedback(.selection, trigger: grid.picked)
        .closesOnEscape { if grid.selecting { grid.stop() } else { dismiss() } }
        // V29.2: een veld op de pagina eronder (bijv. van een nieuwe Space) mag hier geen toetsenbord tonen.
        .onAppear { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tabGrid")
    }

    private var header: some View {
        HStack(spacing: 12) {
            if grid.selecting { selectHeader } else if searching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.secondary)
                    TextField("Search all tabs", text: $query).focused($searchFocused).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.go).onSubmit {
                            if let first = shown.first { open(first) }
                            else if let hit = TabSearch.closed(query, in: workspace.closedTabs).first { workspace.reopenClosedTab(at: hit.index); dismiss() }
                        }
                        .accessibilityIdentifier("tabGrid.search")
                }
                .padding(.horizontal, 14).frame(height: 40).background(Capsule().fill(theme.foreground.opacity(0.08)))
                Button("Cancel") { query = ""; withAnimation(Motion.quick()) { searching = false } }.buttonStyle(.plain).foregroundStyle(theme.secondary)
            } else {
                // V29.3: titel en aantal schuiven mee met de pagina's (iets trager, zodat ze over elkaar heen vloeien).
                SpacePager(workspace: workspace, model: pager, parallax: 0.45, fade: 1.4, maxFade: 1) { id in
                    HStack(spacing: 12) {
                        Text(spacesEnabled ? (workspace.spaces.first { $0.id == id }?.name ?? "Tabs") : "Tabs").font(.title2.weight(.semibold)).lineLimit(1)
                        Text("\(workspace.tabs(space: id).count)").font(.title3).foregroundStyle(theme.secondary).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 44)
                icon("magnifyingglass", "Search tabs") { withAnimation(Motion.quick()) { searching = true }; searchFocused = true }
                Menu {
                    Button { grid.start() } label: { Label("Select Tabs", systemImage: "checkmark.circle") }   // V34.3
                    Button { withAnimation(Motion.quick()) { _ = workspace.tidyTabs() } } label: { Label("Tidy Tabs by Site", systemImage: "wand.and.sparkles") }
                    Button { grid.closing(in: workspace) { withAnimation(Motion.quick()) { _ = workspace.closeDuplicateTabs() } } } label: { Label("Close Duplicate Tabs", systemImage: "square.on.square.dashed") }
                    // V34: ook hier slapen en taakbeheer.
                    Button { workspace.sleepIdleTabs() } label: { Label("Sleep Idle Tabs", systemImage: "moon.zzz") }
                    Button { workspace.panel = .tasks } label: { Label("Task Manager", systemImage: "gauge.with.dots.needle.33percent") }
                    Button { workspace.reopenClosedTab(); dismiss() } label: { Label("Reopen Closed Tab", systemImage: "arrow.uturn.backward") }.disabled(workspace.closedTabs.isEmpty)
                    Button { workspace.addPrivateTab(); dismiss() } label: { Label("New Private Tab", systemImage: "eyeglasses") }
                    if spacesEnabled {
                        Divider()
                        Button { workspace.editingSpaceID = workspace.activeSpaceID } label: { Label("Edit This Space", systemImage: "pencil") }
                        Button { withAnimation(Motion.quick()) { _ = workspace.addSpace() } } label: { Label("New Space", systemImage: "plus.square.on.square") }
                    }
                    Divider()
                    Button(role: .destructive) { grid.closing(in: workspace) { withAnimation(Motion.quick()) { workspace.closeOthers(workspace.selected) } } } label: { Label("Close Other Tabs", systemImage: "xmark.square") }
                } label: { iconImage("ellipsis") }
                .accessibilityLabel("Tab actions")
            }
        }
        .frame(height: 44).padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 8)
        .contentShape(Rectangle()).gesture(spaceSwipe)   // V29.2
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if spacesEnabled && workspace.spaces.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(workspace.spaces) { space in
                            let active = space.id == workspace.activeSpaceID
                            Button { withAnimation(Motion.quick()) { workspace.switchSpace(to: space.id) } } label: {
                                Group { if space.symbolIsEmoji { Text(space.symbol) } else { Image(systemName: space.symbol) } }
                                    .font(.system(size: 15, weight: .medium)).frame(width: 40, height: 40)
                                    .foregroundStyle(active ? TabGroup.color(named: space.color) : theme.secondary)
                                    .background {   // V29.3: de cirkel glijdt naar de nieuwe Space
                                        if active { Circle().fill(TabGroup.color(named: space.color).opacity(0.18)).matchedGeometryEffect(id: "space", in: spaceDot) }
                                    }
                                    .contentShape(Circle())
                            }
                            .buttonStyle(PressStyle()).accessibilityLabel(space.name).accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.never)
            } else { Spacer() }
            icon("plus", "New tab") { PhoneOverview.shared.plainExit = true; dismiss(); workspace.requestNewTab() }.accessibilityIdentifier("tabGrid.new")
                .contextMenu { plusMenu }   // V34.3
            Button { dismiss() } label: { Text("Done").font(.callout.weight(.semibold)).padding(.horizontal, 18).frame(height: 44).background(Capsule().fill(theme.foreground.opacity(0.08))).contentShape(Capsule()) }
                .buttonStyle(PressStyle(scale: 0.94)).accessibilityIdentifier("tabGrid.done")
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 2)
        .contentShape(Rectangle()).simultaneousGesture(spaceSwipe)   // V29.2
    }

    // MARK: V34.3 — vasthouden op +, ongedaan maken en meerdere tabs kiezen

    @ViewBuilder private var plusMenu: some View {
        Button { workspace.addPrivateTab(); dismiss() } label: { Label("New Private Tab", systemImage: "eyeglasses") }
        if !workspace.closedTabs.isEmpty {
            Section("Recently Closed") {
                ForEach(Array(workspace.closedTabs.prefix(8).enumerated()), id: \.element.id) { index, saved in
                    Button { grid.forget(); workspace.reopenClosedTab(at: index); dismiss() } label: {
                        Text(saved.customTitle ?? saved.title ?? TabTitleSummarizer.fallbackTitle(for: saved.url))
                    }
                }
            }
        }
    }
    private var undoPill: some View {
        HStack(spacing: 4) {
            Text(grid.closedCount == 1 ? "Tab closed" : "\(grid.closedCount) tabs closed").font(.callout).contentTransition(.numericText()).padding(.leading, 18)
            Button { grid.undo(in: workspace) } label: {
                Text("Undo").font(.callout.weight(.semibold)).foregroundStyle(theme.accent).padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.94)).accessibilityIdentifier("tabGrid.undo")
        }
        .foregroundStyle(theme.foreground).joeToepGlass(in: Capsule()).shadow(color: .black.opacity(0.16), radius: 12, y: 4).padding(.bottom, 10)
        .accessibilityElement(children: .contain)
    }
    private var selectHeader: some View {
        let ids = workspace.visibleTabs.map(\.id), all = !ids.isEmpty && grid.picked.isSuperset(of: ids)
        return HStack(spacing: 12) {
            Text(grid.picked.isEmpty ? "Select Tabs" : "\(grid.picked.count) selected").font(.title2.weight(.semibold)).lineLimit(1)
                .contentTransition(.numericText()).accessibilityIdentifier("tabGrid.selected")
            Spacer(minLength: 8)
            Button(all ? "Select None" : "Select All") { withAnimation(Motion.quick()) { grid.pick(all ? [] : ids) } }
                .font(.callout.weight(.medium)).buttonStyle(.plain).frame(height: 44).contentShape(Rectangle()).accessibilityIdentifier("tabGrid.selectAll")
        }
        .foregroundStyle(theme.foreground)
    }
    private var selectFooter: some View {
        let chosen = grid.chosen(in: workspace), none = chosen.isEmpty
        return HStack(spacing: 12) {
            icon("clock.badge.checkmark", "Save for later and close") { finish { workspace.saveForLaterAndClose(chosen) } }
                .modifier(Dimmed(off: !chosen.contains { ["http", "https"].contains($0.currentURL?.scheme ?? "") })).accessibilityIdentifier("tabGrid.saveSelected")
            if spacesEnabled && workspace.spaces.count > 1 {
                Menu {
                    ForEach(workspace.spaces.filter { $0.id != workspace.activeSpaceID }) { space in
                        Button(space.name) { workspace.moveTabs(chosen, toSpace: space.id); grid.stop() }
                    }
                } label: { iconImage("square.stack.3d.up") }
                .accessibilityLabel("Move to Space").modifier(Dimmed(off: none))
            }
            icon("xmark", "Close selected tabs") { finish { workspace.close(chosen) } }
                .modifier(Dimmed(off: none)).accessibilityIdentifier("tabGrid.closeSelected")
            Spacer()
            Button { grid.stop() } label: { Text("Done").font(.callout.weight(.semibold)).padding(.horizontal, 18).frame(height: 44).background(Capsule().fill(theme.foreground.opacity(0.08))).contentShape(Capsule()) }
                .buttonStyle(PressStyle(scale: 0.94)).accessibilityIdentifier("tabGrid.selectDone")
        }
        .foregroundStyle(theme.foreground).padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 2)
    }
    private struct Dimmed: ViewModifier {
        let off: Bool
        func body(content: Content) -> some View { content.disabled(off).opacity(off ? 0.35 : 1) }
    }
    private func finish(_ work: () -> Void) { grid.closing(in: workspace, work); grid.stop() }

    private func iconImage(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(theme.foreground)
            .frame(width: 44, height: 44).background(Circle().fill(theme.foreground.opacity(0.08))).contentShape(Circle())
    }
    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { iconImage(symbol) }.buttonStyle(PressStyle()).accessibilityLabel(label)
    }
    private func dismiss() { workspace.showTabGrid = false }
    private func open(_ tab: BrowserTab) { workspace.openFromGrid(tab) }
}

extension BrowserWorkspace {
    /// V34.1: kaart openen. De wissel eronder gaat zonder eigen animatie; de zwevende pagina doet het werk.
    func openFromGrid(_ tab: BrowserTab) {
        var t = Transaction(); t.disablesAnimations = PhoneOverview.shared.animates
        withTransaction(t) { select(tab); showTabGrid = false }
    }
}

/// V29.3: de kaarten van één Space (of de zoekresultaten over alle Spaces).
private struct TabGridPage: View {
    @ObservedObject var workspace: BrowserWorkspace
    let space: UUID
    let query: String
    let wide: Bool
    let pager: SpacePagerModel
    let grid: TabGridModel
    @ObservedObject private var previews = TabPreviewStore.shared
    @State private var closed = 0
    @Environment(\.joeToepTheme) private var theme

    private var shown: [BrowserTab] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return workspace.tabs(space: space) }
        // Zoeken gaat over alle Spaces.
        return TabSearch.tabs(q, in: workspace.tabs)   // V34: net zo slim als de zoekbalk
    }

    var body: some View {
        let tabs = shown
        let closedHits = query.trimmingCharacters(in: .whitespaces).isEmpty ? [] : TabSearch.closed(query, in: workspace.closedTabs)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 220 : 150), spacing: 16)], spacing: 20) {
                    ForEach(tabs) { tab in
                        TabCard(tab: tab, session: tab.session, image: previews.images[tab.id], selected: tab.id == workspace.selectedID,
                                picked: grid.selecting ? grid.picked.contains(tab.id) : nil,
                                open: { if grid.selecting { grid.toggle(tab.id) } else { open(tab) } }, close: { close(tab) }, swiping: { pager.cardSwiping = true })
                            .contextMenu {
                                if !grid.selecting {
                                    TabMenu(workspace: workspace, tab: tab, closing: { grid.closing(in: workspace, $0) })
                                    Button { grid.start(tab.id) } label: { Label("Select Tabs", systemImage: "checkmark.circle") }   // V34.3
                                }
                            }
                            .draggable(tab.id.uuidString)
                            .dropDestination(for: String.self) { items, _ in
                                guard let raw = items.first, let id = UUID(uuidString: raw) else { return false }
                                return withAnimation(Motion.quick()) { workspace.moveTab(id: id, before: tab.id) }
                            }
                            .id(tab.id)
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 28)
                if !closedHits.isEmpty { closedList(closedHits) }
                if tabs.isEmpty && closedHits.isEmpty && !query.isEmpty { ContentUnavailableView.search(text: query).padding(.top, 60) }
            }
            .scrollIndicators(.never).scrollDismissesKeyboard(.immediately)
            .onAppear { if tabs.contains(where: { $0.id == workspace.selectedID }) { proxy.scrollTo(workspace.selectedID, anchor: .center) } }
        }
        // V29.3: sluiten/openen verend in plaats van stap voor stap.
        .animation(Motion.spring(0.34), value: tabs.map(\.id))
        .sensoryFeedback(.impact(weight: .light), trigger: closed)
    }
    /// V34: tijdens het zoeken ook tabs die je pas sloot; tik = helemaal terug, met geschiedenis.
    private func closedList(_ hits: [TabSearch.ClosedHit]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Recently Closed").font(.footnote.weight(.semibold)).foregroundStyle(theme.secondary).padding(.horizontal, 14).padding(.bottom, 4)
            ForEach(hits) { hit in
                Button { workspace.reopenClosedTab(at: hit.index); workspace.showTabGrid = false } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.uturn.backward").foregroundStyle(theme.secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(hit.title).font(.callout).lineLimit(1)
                            Text(hit.host).font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.98))
            }
        }
        .foregroundStyle(theme.foreground).padding(.horizontal, 4).padding(.top, 10).padding(.bottom, 28)
    }
    private func open(_ tab: BrowserTab) { workspace.openFromGrid(tab) }
    private func close(_ tab: BrowserTab) { closed += 1; grid.closing(in: workspace) { workspace.close(tab) } }
}

/// Eén kaart: voorbeeld met daaronder de titel.
private struct TabCard: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var session: WebSession
    let image: UIImage?
    let selected: Bool
    /// V34.3: tijdens het kiezen van meerdere tabs: aangevinkt of niet (nil = gewoon overzicht).
    var picked: Bool? = nil
    let open: () -> Void
    let close: () -> Void
    var swiping: () -> Void = {}
    @State private var drag: CGFloat = 0
    @Environment(\.joeToepTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Color.clear.aspectRatio(0.82, contentMode: .fit)
                .background {
                    ZStack(alignment: .top) {
                        theme.foreground.opacity(0.06)
                        if let image, !tab.isPrivate {
                            // V34: bovenkant van de pagina bovenaan; die viel er vaak af omdat het plaatje hoger is dan de kaart.
                            Color.clear.overlay(alignment: .top) { Image(uiImage: image).resizable().aspectRatio(contentMode: .fill) }
                        } else if !tab.isPrivate, let thumb = tab.currentURL.flatMap({ WidgetShared.thumbnail(for: $0) }) {
                            // V34: nog niet geladen video: het plaatje van YouTube zelf.
                            AsyncImage(url: thumb) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: { Color.clear }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            // Nog niet geladen: de eerste letter van de site.
                            Group {
                                if tab.isPrivate { Image(systemName: "eyeglasses").font(.system(size: 28, weight: .light)) }
                                else { Text(SiteName.label(SiteName.site(tab.currentURL) ?? tab.title).prefix(1)).font(.system(size: 40, weight: .medium, design: .rounded)) }
                            }
                            .foregroundStyle(theme.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                // V34: hoe ver je in de video bent.
                .overlay(alignment: .bottomLeading) {
                    if let p = session.resumePoint, let d = p.duration, d > 0, NavigationPolicy.isPlaybackPage(tab.currentURL) {
                        GeometryReader { g in Rectangle().fill(theme.accent).frame(width: g.size.width * MediaClock.fraction(p.time, of: d), height: 3).frame(maxHeight: .infinity, alignment: .bottom) }
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.foreground.opacity(selected ? 0.6 : 0.08), lineWidth: selected ? 1.5 : 0.5))
                .overlay(alignment: .topTrailing) {
                    if let picked {   // V34.3
                        Image(systemName: picked ? "checkmark.circle.fill" : "circle").font(.system(size: 24, weight: .medium))
                            .symbolRenderingMode(.palette).foregroundStyle(.white, picked ? theme.accent : .white)
                            .background(Circle().fill(.black.opacity(picked ? 0 : 0.35))).contentTransition(.symbolEffect(.replace))
                            .shadow(color: .black.opacity(0.3), radius: 3).padding(9).accessibilityHidden(true)
                    } else {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 24, height: 24).background(Circle().fill(.black.opacity(0.5))).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Close \(tab.title)")
                    }
                }
                .modifier(OverviewSlot(id: tab.id))   // V34.1: leeg zolang de pagina nog hierheen vliegt
            HStack(spacing: 5) {
                if session.isPlaying && !session.isTabMuted { Image(systemName: "speaker.wave.2.fill").font(.caption2).foregroundStyle(theme.accent) }
                if session.isTabMuted { Image(systemName: "speaker.slash.fill").font(.caption2).foregroundStyle(theme.secondary).accessibilityLabel("Muted") }   // V34
                if session.isAsleep { Image(systemName: "moon.zzz.fill").font(.caption2).foregroundStyle(theme.secondary).accessibilityLabel("Asleep") }   // V33
                if tab.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(theme.secondary) }
                Text(tab.title).font(.footnote.weight(selected ? .semibold : .regular)).lineLimit(1)
            }
            .foregroundStyle(theme.foreground).padding(.horizontal, 4)
        }
        .contentShape(Rectangle())
        .offset(x: drag).opacity(1 - min(0.8, Double(abs(drag)) / 180))
        .onTapGesture(perform: open)
        // Alleen duidelijk horizontale vegen, zodat verticaal scrollen altijd wint.
        .simultaneousGesture(DragGesture(minimumDistance: 24)
            .onChanged { v in if picked == nil, abs(v.translation.width) > abs(v.translation.height) * 1.8 { drag = v.translation.width; swiping() } }
            .onEnded { v in
                if picked == nil, abs(drag) > 90 { close() }
                withAnimation(Motion.quick()) { drag = 0 }
            })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.title.isEmpty ? "New Tab" : tab.title).accessibilityAddTraits(picked ?? selected ? .isSelected : [])   // V34.1
        .accessibilityIdentifier("tabGrid.card")
        .accessibilityAction(named: "Open", open)
    }
}
#endif
