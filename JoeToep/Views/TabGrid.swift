// V29 — iPhone en iPad: alle tabs als grote kaarten, per Space. Tik = openen, veeg opzij of ✕ = sluiten,
// lang indrukken = menu, slepen = herordenen.
#if os(iOS)
import SwiftUI

struct TabGrid: View {
    @ObservedObject var workspace: BrowserWorkspace
    @AppStorage(V26Prefs.Key.spacesEnabled) private var spacesEnabled = true
    @State private var query = ""
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    /// V29.3: de Spaces als pagina's naast elkaar (zie SpacePager.swift): de buur-Space schuift live mee.
    @State private var pager = SpacePagerModel()
    @State private var spaceHaptic = 0
    @Namespace private var spaceDot
    private var canSwipeSpaces: Bool { spacesEnabled && workspace.spaces.count > 1 && !searching }
    private var spaceSwipe: some Gesture {
        DragGesture(minimumDistance: 28).onChanged { v in   // na de kaartveeg (24), zodat die eerst kan claimen
            guard canSwipeSpaces, !pager.cardSwiping else { return }
            if !pager.tracking { pager.begin() }
            let was = pager.passedThreshold
            pager.drag(dx: v.translation.width, dy: v.translation.height)
            if pager.passedThreshold != was { spaceHaptic += 1 }
        }.onEnded { v in
            defer { pager.cardSwiping = false }
            guard pager.tracking else { return }
            guard canSwipeSpaces else { pager.cancel(); return }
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
        return workspace.tabs.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.fullTitle.localizedCaseInsensitiveContains(q) || ($0.currentURL?.absoluteString.localizedCaseInsensitiveContains(q) ?? false) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    SpacePager(workspace: workspace, model: pager) { id in
                        TabGridPage(workspace: workspace, space: id, query: "", wide: wide, pager: pager)
                    }
                } else {
                    TabGridPage(workspace: workspace, space: workspace.activeSpaceID, query: query, wide: wide, pager: pager)
                }
            }
            // Een veeg op een kaart blijft "sluiten" (die kaart meldt zich); elders = andere Space.
            .simultaneousGesture(spaceSwipe)
            footer
        }
        .background { SidebarBackdrop(workspace: workspace).ignoresSafeArea() }
        .sensoryFeedback(.selection, trigger: spaceHaptic)
        .sensoryFeedback(.impact(weight: .medium), trigger: workspace.activeSpaceID)
        .closesOnEscape { dismiss() }
        // V29.2: een veld op de pagina eronder (bijv. van een nieuwe Space) mag hier geen toetsenbord tonen.
        .onAppear { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tabGrid")
    }

    private var header: some View {
        HStack(spacing: 12) {
            if searching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.secondary)
                    TextField("Search all tabs", text: $query).focused($searchFocused).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.go).onSubmit { if let first = shown.first { open(first) } }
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
                    Button { withAnimation(Motion.quick()) { _ = workspace.tidyTabs() } } label: { Label("Tidy Tabs by Site", systemImage: "wand.and.sparkles") }
                    Button { withAnimation(Motion.quick()) { _ = workspace.closeDuplicateTabs() } } label: { Label("Close Duplicate Tabs", systemImage: "square.on.square.dashed") }
                    Button { workspace.reopenClosedTab(); dismiss() } label: { Label("Reopen Closed Tab", systemImage: "arrow.uturn.backward") }.disabled(workspace.closedTabs.isEmpty)
                    Button { workspace.addPrivateTab(); dismiss() } label: { Label("New Private Tab", systemImage: "eyeglasses") }
                    if spacesEnabled {
                        Divider()
                        Button { workspace.editingSpaceID = workspace.activeSpaceID } label: { Label("Edit This Space", systemImage: "pencil") }
                        Button { withAnimation(Motion.quick()) { _ = workspace.addSpace() } } label: { Label("New Space", systemImage: "plus.square.on.square") }
                    }
                    Divider()
                    Button(role: .destructive) { withAnimation(Motion.quick()) { workspace.closeOthers(workspace.selected) } } label: { Label("Close Other Tabs", systemImage: "xmark.square") }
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
            icon("plus", "New tab") { dismiss(); workspace.requestNewTab() }.accessibilityIdentifier("tabGrid.new")
            Button { dismiss() } label: { Text("Done").font(.callout.weight(.semibold)).padding(.horizontal, 18).frame(height: 44).background(Capsule().fill(theme.foreground.opacity(0.08))).contentShape(Capsule()) }
                .buttonStyle(PressStyle(scale: 0.94)).accessibilityIdentifier("tabGrid.done")
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 2)
        .contentShape(Rectangle()).simultaneousGesture(spaceSwipe)   // V29.2
    }

    private func iconImage(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(theme.foreground)
            .frame(width: 44, height: 44).background(Circle().fill(theme.foreground.opacity(0.08))).contentShape(Circle())
    }
    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { iconImage(symbol) }.buttonStyle(PressStyle()).accessibilityLabel(label)
    }
    private func dismiss() { workspace.showTabGrid = false }
    private func open(_ tab: BrowserTab) { workspace.select(tab); dismiss() }
}

/// V29.3: de kaarten van één Space (of de zoekresultaten over alle Spaces).
private struct TabGridPage: View {
    @ObservedObject var workspace: BrowserWorkspace
    let space: UUID
    let query: String
    let wide: Bool
    let pager: SpacePagerModel
    @ObservedObject private var previews = TabPreviewStore.shared
    @State private var closed = 0

    private var shown: [BrowserTab] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return workspace.tabs(space: space) }
        // Zoeken gaat over alle Spaces.
        return workspace.tabs.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.fullTitle.localizedCaseInsensitiveContains(q) || ($0.currentURL?.absoluteString.localizedCaseInsensitiveContains(q) ?? false) }
    }

    var body: some View {
        let tabs = shown
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 220 : 150), spacing: 16)], spacing: 20) {
                    ForEach(tabs) { tab in
                        TabCard(tab: tab, session: tab.session, image: previews.images[tab.id], selected: tab.id == workspace.selectedID,
                                open: { open(tab) }, close: { close(tab) }, swiping: { pager.cardSwiping = true })
                            .contextMenu { TabMenu(workspace: workspace, tab: tab) }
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
                if tabs.isEmpty && !query.isEmpty { ContentUnavailableView.search(text: query).padding(.top, 60) }
            }
            .scrollIndicators(.never).scrollDismissesKeyboard(.immediately)
            .onAppear { if tabs.contains(where: { $0.id == workspace.selectedID }) { proxy.scrollTo(workspace.selectedID, anchor: .center) } }
        }
        // V29.3: sluiten/openen verend in plaats van stap voor stap.
        .animation(Motion.spring(0.34), value: tabs.map(\.id))
        .sensoryFeedback(.impact(weight: .light), trigger: closed)
    }
    private func open(_ tab: BrowserTab) { workspace.select(tab); workspace.showTabGrid = false }
    private func close(_ tab: BrowserTab) { closed += 1; workspace.close(tab) }
}

/// Eén kaart: voorbeeld met daaronder de titel.
private struct TabCard: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var session: WebSession
    let image: UIImage?
    let selected: Bool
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
                            Image(uiImage: image).resizable().aspectRatio(contentMode: .fill).frame(maxHeight: .infinity, alignment: .top)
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
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.foreground.opacity(selected ? 0.6 : 0.08), lineWidth: selected ? 1.5 : 0.5))
                .overlay(alignment: .topTrailing) {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 24, height: 24).background(Circle().fill(.black.opacity(0.5))).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Close \(tab.title)")
                }
            HStack(spacing: 5) {
                if session.isPlaying { Image(systemName: "speaker.wave.2.fill").font(.caption2).foregroundStyle(theme.accent) }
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
            .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) * 1.8 { drag = v.translation.width; swiping() } }
            .onEnded { v in
                if abs(drag) > 90 { close() }
                withAnimation(Motion.quick()) { drag = 0 }
            })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tabGrid.card")
        .accessibilityAction(named: "Open", open)
    }
}
#endif
