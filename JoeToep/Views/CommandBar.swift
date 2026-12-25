// V21 — Zwevende zoek-/adresbalk (zoals Arc): verschijnt boven de huidige pagina, die heel licht
// getint wordt. Typ een adres, een zoekterm, of de naam van een platform + Tab ("youtube ⇥")
// om daar te zoeken. Standaard zoekt hij op YouTube. Ook: naar open tabs springen, favorieten
// en geschiedenis. ⌘T = nieuwe tab, ⌘L / klik op de actieve tab = adres van deze tab wijzigen.
import SwiftUI
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif

/// V28: zo hoog als de inhoud, met een maximum (daarboven scrolt de inhoud).
struct FittingHeight: Layout {
    let maximum: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let ideal = view.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, maximum, proposal.height ?? maximum))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

struct CommandBarOverlay: View {
    @ObservedObject var workspace: BrowserWorkspace
    @ObservedObject var settings: AppSettings
    @ObservedObject private var library = BrowserLibrary.shared
    @AppStorage(MediaPlatform.preferenceKey) private var defaultPlatformRaw = "auto"
    @AppStorage("commandBarTintV21") private var tint = 0.12
    @AppStorage(Air.hintsKey) private var showHints = false
    @AppStorage(Air.overlayWidthKey) private var overlayWidth = 700.0
    /// V29: op de iPhone een dekkende, rustige achtergrond in plaats van glas boven een drukke pagina.
    private var solid: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
    /// V29: gedeeld met de iPhone-balk, zodat de adrespil vloeiend overgaat in dit veld.
    var addressNamespace: Namespace.ID? = nil
    @State private var text = ""
    @State private var token: MediaPlatform?
    @State private var selection = 0
    @State private var customizing = false
    @StateObject private var index = CommandIndex()              // V32: slim zoeken
    @StateObject private var live = SearchSuggestions()          // V32: suggesties tijdens het typen
    @ObservedObject private var overlayStore = OverlayLayoutStore.shared
    @FocusState private var focused: Bool
    #if os(iOS)
    @State private var canPaste = false   // V34
    #endif
    @Environment(\.joeToepTheme) private var theme

    private var editsCurrent: Bool { workspace.commandBarEditsCurrent }
    private var platform: MediaPlatform { token ?? MediaPlatform.resolved(defaultPlatformRaw, engine: settings.searchEngine) }

    enum Suggestion: Identifiable {
        case open(URL), search(MediaPlatform, String), tab(BrowserTab), item(LibraryItem, String), command(PaletteCommand), site(SearchShortcut, String), browse(String), math(String), suggest(MediaPlatform, String)
        var id: String {
            switch self {
            case .open(let u): "open:" + u.absoluteString
            case .search(let p, let q): "search:\(p.rawValue):\(q)"
            case .tab(let t): "tab:" + t.id.uuidString
            case .item(let i, let kind): kind + ":" + i.url.absoluteString
            case .command(let c): "cmd:" + c.title
            case .site(let s, let q): "site:\(s.keyword):\(q)"
            case .browse(let q): "browse:" + q
            case .math(let v): "math:" + v
            case .suggest(_, let q): "suggest:" + q
            }
        }
    }

    private var suggestions: [Suggestion] {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var list: [Suggestion] = []
        var commandMatches: [PaletteCommand] = []
        if q.isEmpty {
            if CommandBarPrefs.showTabs {
                list += workspace.tabs.filter { $0.id != workspace.selectedID }.sorted { $0.lastActive > $1.lastActive }.prefix(4).map(Suggestion.tab)
            }
            list += library.recentVideos(4).map { .item($0, "history") }
            return Array(list.prefix(CommandBarPrefs.maxSuggestions))
        }
        // V21: opdrachten ("> pin", of gewoon "clear", "audio only", "sidebar" …).
        if token == nil {
            let isCommand = q.hasPrefix(">")
            let needle = (isCommand ? String(q.dropFirst()) : q).trimmingCharacters(in: .whitespaces).lowercased()
            let matches = PaletteCommand.all.filter { c in
                if needle.isEmpty { return isCommand }
                if c.title.lowercased().contains(needle) || c.keywords.contains(where: { $0.hasPrefix(needle) }) { return true }
                // V33: na ">" ook met losse woorden of een tikfout ("> tab sleep", "> duplciate").
                return isCommand && CommandRanking.score(needle, RankedPage(title: c.title + " " + c.keywords.joined(separator: " "), url: URL(string: "about:blank")!)) != nil
            }
            if isCommand { return Array(matches.prefix(CommandBarPrefs.maxSuggestions)).map(Suggestion.command) }
            commandMatches = Array(matches.prefix(needle.count >= 3 ? 2 : 0))
        }
        // V26: Enter = altijd eerst het adres (als je een webadres typte) of de zoekopdracht — nooit een
        // toevallig passende opdracht ("clear", "audio" …). Opdrachten staan daarna in de lijst.
        if token == nil, let url = MediaPlatform.directURL(q) { list.append(.open(url)) }
        // V32: een som → het antwoord bovenaan; Enter kopieert het.
        if token == nil, let value = QuickMath.evaluate(q) { list.append(.math(QuickMath.format(value))) }
        // V29: "w otters" → Wikipedia; staat boven de gewone zoekopdracht omdat je het trefwoord bewust typte.
        if token == nil, let hit = SearchShortcuts.match(q, in: SearchShortcuts.load()) { list.append(.site(hit.shortcut, hit.query)) }
        // V29: een volledig webadres ga je niet zoeken.
        if !(token == nil && q.contains("://") && MediaPlatform.directURL(q) != nil) { list.append(.search(platform, q)) }
        // V31: Arc Search — JoeToep leest de beste pagina's en maakt één overzicht.
        if token == nil, q.count >= 3, MediaPlatform.directURL(q) == nil, V26Prefs.assistantEnabled(), !workspace.selected.isPrivate { list.append(.browse(q)) }
        list += commandMatches.map(Suggestion.command)
        // V32: woorden in elke volgorde, accenten en een tikfout tellen niet; vaak en pas bezocht bovenaan.
        if CommandBarPrefs.showTabs {
            let others = workspace.tabs.filter { $0.id != workspace.selectedID }
            let scored = others.compactMap { tab -> (BrowserTab, Double)? in
                let page = RankedPage(title: (tab.customTitle.map { $0 + " " } ?? "") + tab.fullTitle, url: tab.currentURL ?? URL(string: "about:blank")!)
                return CommandRanking.score(q, page).map { (tab, $0) }
            }
            list += scored.sorted { $0.1 > $1.1 }.prefix(3).map { .tab($0.0) }
        }
        if CommandBarPrefs.showHistory {
            list += index.top(q, limit: 5).map { .item(LibraryItem(title: $0.title, url: $0.url), $0.bookmarked ? "bookmark" : "history") }
        }
        // Dubbele adressen eruit.
        // V29: ook dezelfde pagina als tab, bladwijzer én geschiedenis is één regel (de tab wint).
        var seen = Set<String>(), pages = Set<String>()
        list = list.filter { s in
            guard seen.insert(s.id).inserted else { return false }
            let page: String? = switch s {
            case .open(let url): SiteName.pageKey(url)
            case .tab(let t): SiteName.pageKey(t.currentURL)
            case .item(let i, _): SiteName.pageKey(i.url)
            default: nil
            }
            return page.map { pages.insert($0).inserted } ?? true
        }
        list = Array(list.prefix(CommandBarPrefs.maxSuggestions))
        // V32: suggesties achteraan, zodat de regel die je al koos niet verspringt als ze binnenkomen.
        if !live.items.isEmpty, CommandRanking.fold(q).hasPrefix(CommandRanking.fold(live.query)) || CommandRanking.fold(live.query).hasPrefix(CommandRanking.fold(q)) {
            list += live.items.filter { CommandRanking.fold($0) != CommandRanking.fold(q) }.map { .suggest(platform, $0) }
        }
        return list
    }
    /// V32: de rest van een vaak bezocht adres, grijs achter wat je typt. Tab of → neemt het over; Enter blijft zoeken.
    private var completionRest: String? {
        guard token == nil, !text.isEmpty, let host = index.completion(text) else { return nil }
        return String(host.dropFirst(text.count))
    }
    private func acceptCompletion() -> Bool {
        guard let rest = completionRest else { return false }
        text = text.lowercased() + rest; return true
    }
    /// V32: grijze aanvulling achter wat je typt; de getypte letters staan er onzichtbaar voor, zodat alles aansluit.
    @ViewBuilder private var ghost: some View {
        if let rest = completionRest {
            (Text(text).foregroundColor(.clear) + Text(rest).foregroundColor(theme.secondary.opacity(0.7)))
                .font(.system(size: 19, weight: .regular)).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    #if os(iOS)
    private func handleKey(_ key: CommandTextField.Key) -> Bool {
        switch key {
        case .tab: return tabToSearch() || acceptCompletion()
        case .right: return acceptCompletion()
        case .up: if dashboardBlocksSuggestions { return false }; selection = max(selection - 1, 0); return true
        case .down: if dashboardBlocksSuggestions { return false }; selection = min(selection + 1, max(0, suggestions.count - 1)); return true
        case .escape: if customizing { withAnimation(Motion.quick()) { customizing = false } } else { close() }; return true
        case .deleteWhenEmpty: guard token != nil else { return false }; withAnimation(Motion.quick()) { token = nil }; return true
        }
    }
    #endif
    private func refreshLive() {
        live.update(text, platform: platform, engine: settings.searchEngine, allowed: !workspace.selected.isPrivate && QuickMath.evaluate(text) == nil)
    }

    var body: some View {
        ZStack(alignment: solid ? .bottom : .top) {
            (solid ? theme.background : Color.black.opacity(tint)).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityLabel("Close")
            panel
                .padding(.top, solid ? 0 : topPadding)
                .padding(.bottom, solid ? 4 : 0)
                .padding(.horizontal, 12)
            // V22: Escape sluit altijd eerst de zoekbalk (ook als het tekstveld geen focus heeft) —
            // anders verliet het venster fullscreen.
            Button("") { if customizing { withAnimation(Motion.quick()) { customizing = false } } else { close() } }
                .keyboardShortcut(.cancelAction)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .closesOnEscape { if customizing { withAnimation(Motion.quick()) { customizing = false } } else { close() } }
        .onDisappear { live.stop() }
        .onAppear {
            index.rebuild()
            #if os(iOS)
            canPaste = UIPasteboard.general.hasStrings || UIPasteboard.general.hasURLs   // vraagt geen toestemming
            #endif
            token = workspace.commandBarToken; workspace.commandBarToken = nil; selection = 0
            text = editsCurrent ? (workspace.selected.currentURL?.absoluteString ?? "") : ""
            DispatchQueue.main.async { focused = true }
            #if os(macOS)
            // V22.2: een pagina die net klaar is met laden kan de toetsenbordfocus wegpakken, terwijl
            // SwiftUI nog denkt dat het veld focus heeft → de eerste 3 s echt controleren en herstellen.
            // (iPhone en iPad: CommandTextField regelt zijn eigen focus.)
            for delay in stride(from: 0.2, through: 3.0, by: 0.4) {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    guard workspace.showCommandBar, !customizing else { return }
                    if !(NSApp.keyWindow?.firstResponder is NSTextView) { focused = false; DispatchQueue.main.async { focused = true } }
                }
            }
            #endif
        }
        // V22.2: ⌘L terwijl de ⌘T-overlay al open is (of andersom) → veld opnieuw vullen zoals bij onAppear.
        .onChange(of: workspace.commandBarEditsCurrent) { _, now in
            token = workspace.commandBarToken; workspace.commandBarToken = nil; selection = 0; customizing = false
            text = now ? (workspace.selected.currentURL?.absoluteString ?? "") : ""
            DispatchQueue.main.async { focused = true }
        }
        #if os(macOS)
        .onExitCommand { close() }
        #endif
        .transition(.opacity)
        .accessibilityElement(children: .contain)   // V29: anders overschrijft deze naam die van de knoppen erin
        .accessibilityIdentifier("commandBar")
    }

    private var topPadding: CGFloat {
        #if os(macOS)
        90
        #else
        UIDevice.current.userInterfaceIdiom == .phone ? 8 : 80
        #endif
    }

    private var dashboard: some View {
        OverlayDashboard(workspace: workspace, token: $token, editing: $customizing, open: open, close: close)
    }
    /// V29: het zoekveld zelf. Op de iPhone staat het onderaan boven het toetsenbord en groeit het uit de adresbalk.
    @ViewBuilder private var fieldRow: some View {
        let row = Group {
            HStack(spacing: 10) {
                if let token {
                    Label(token.title, systemImage: token.symbol)
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(theme.accent.opacity(0.9)))
                        .foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                        .onTapGesture { withAnimation(Motion.quick()) { self.token = nil } }
                } else {
                    Image(systemName: editsCurrent ? "link" : "magnifyingglass").foregroundStyle(theme.secondary)
                }
                Group {
                    #if os(iOS)
                    CommandTextField(text: $text, placeholder: placeholder, selectAllOnBegin: editsCurrent,
                                     onSubmit: { if !dashboardBlocksSuggestions { commit(selection) } }, onKey: handleKey)
                        .background(alignment: .leading) { ghost }
                    #else
                    TextField(placeholder, text: $text)
                        .textFieldStyle(.plain)
                        .background(alignment: .leading) { ghost }
                        .font(.system(size: 19, weight: .regular))
                        .focused($focused)
                        .autocorrectionDisabled()
                        // V22.2: leeg veld met dashboard → er is geen zichtbare suggestie, dus Return/pijlen doen niets.
                        .onSubmit { if !dashboardBlocksSuggestions { commit(selection) } }
                        .onKeyPress(.tab) { tabToSearch() || acceptCompletion() ? .handled : .ignored }
                        .onKeyPress(.rightArrow) {
                            #if os(macOS)
                            // Alleen met de cursor achteraan; anders loopt → gewoon door de tekst.
                            if let e = NSApp.keyWindow?.firstResponder as? NSTextView, e.selectedRange().location < (e.string as NSString).length || e.selectedRange().length > 0 { return .ignored }
                            #endif
                            return acceptCompletion() ? .handled : .ignored
                        }
                        .onKeyPress(.downArrow) {
                            if dashboardBlocksSuggestions { return .ignored }
                            selection = min(selection + 1, max(0, suggestions.count - 1)); return .handled
                        }
                        .onKeyPress(.upArrow) {
                            if dashboardBlocksSuggestions { return .ignored }
                            selection = max(selection - 1, 0); return .handled
                        }
                        .onKeyPress(.delete) {
                            // Backspace op een leeg veld haalt het platform-label weg.
                            if text.isEmpty, token != nil { withAnimation(Motion.quick()) { token = nil }; return .handled }
                            return .ignored
                        }
                        // V22.2: tijdens aanpassen sluit Esc eerst de aanpasmodus (zoals de andere Esc-paden).
                        .onKeyPress(.escape) {
                            if customizing { withAnimation(Motion.quick()) { customizing = false } } else { close() }
                            return .handled
                        }
                        .accessibilityIdentifier("commandBar.field")
                    #endif
                }
                .onChange(of: text) { _, _ in selection = 0; refreshLive() }
                .onChange(of: token) { _, _ in refreshLive() }
                #if os(iOS)
                // V34: zonder Tab-toets kon je het grijze adres niet overnemen; nu met één tik.
                if completionRest != nil {
                    Button { _ = acceptCompletion() } label: { Image(systemName: "arrow.right.to.line").font(.system(size: 15, weight: .medium)).foregroundStyle(theme.accent).frame(width: 32, height: 32).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Complete address").accessibilityIdentifier("commandBar.complete")
                }
                // Plakken met één tik: een adres opent meteen, tekst komt in het veld.
                if text.isEmpty, token == nil, canPaste {
                    Button {
                        let board = UIPasteboard.general
                        guard let first = (board.string ?? board.url?.absoluteString)?.trimmingCharacters(in: .whitespacesAndNewlines), !first.isEmpty else { return }
                        if let url = MediaPlatform.directURL(first) { open(url) } else { text = first }
                    } label: { Image(systemName: "doc.on.clipboard").font(.system(size: 15)).foregroundStyle(theme.secondary).frame(width: 32, height: 32).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Paste").accessibilityIdentifier("commandBar.paste")
                }
                #endif
                if !text.isEmpty {
                    Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(theme.secondary) }
                        .buttonStyle(.plain)
                }
                if showsDashboard {
                    // V22: dashboard aanpassen (slepen, aan/uit).
                    Button { withAnimation(Motion.quick()) { customizing.toggle() } } label: {
                        Image(systemName: customizing ? "checkmark.circle.fill" : "slider.horizontal.3")
                            .foregroundStyle(customizing ? theme.accent : theme.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Customize this overlay")
                    .accessibilityIdentifier("commandBar.customize")
                }
            }
        }
        if solid {
            row.padding(.horizontal, 18).frame(minHeight: 50)
                .background(Capsule().fill(theme.foreground.opacity(0.08)))
                .modifier(AddressMorph(namespace: addressNamespace))
                .padding(.horizontal, 2).padding(.vertical, 8)
        } else {
            row.padding(.horizontal, 22).padding(.vertical, 18)
        }
    }
    @ViewBuilder private var results: some View {
            if showsDashboard {
                // V28: precies zo hoog als nodig (geen leeg vlak meer); pas scrollen als het niet past.
                FittingHeight(maximum: dashboardMaxHeight) { ScrollView { dashboard }.scrollIndicators(.never) }
            } else {
            platformChips
            if !suggestions.isEmpty {
                Divider().opacity(0.4)
                // V29: precies zo hoog als de suggesties (voorheen altijd 360 pt, ook bij twee regels).
                FittingHeight(maximum: solid ? 520 : 360) { ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, s in
                            row(s, selected: index == selection)
                                .onTapGesture { commit(index) }
                                #if os(macOS)
                                .onHover { if $0 { selection = index } }
                                #endif
                        }
                    }
                    .padding(6)
                }
                .scrollIndicators(.never) }
            }
            }
    }
    private var panel: some View {
        VStack(spacing: 0) {
            if solid {
                results.transition(.opacity.combined(with: .move(edge: .bottom)))
                fieldRow
            } else {
                fieldRow
                results
            }
            if showHints { hintBar }
        }
        .frame(maxWidth: CGFloat(overlayWidth))
        .modifier(CommandBarSurface(solid: solid))
        .animation(Motion.quick(0.2), value: token)
    }

    /// V22: leeg zoekveld bij een nieuwe tab → het aanpasbare dashboard.
    private var showsDashboard: Bool {
        overlayStore.dashboardEnabled && !editsCurrent && text.isEmpty && token == nil || customizing
    }
    /// V22.2: dashboard zichtbaar en niets getypt → suggesties zijn verborgen en mogen niet uitgevoerd worden.
    private var dashboardBlocksSuggestions: Bool {
        showsDashboard && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var dashboardMaxHeight: CGFloat {
        #if os(macOS)
        560
        #else
        UIDevice.current.userInterfaceIdiom == .phone ? 520 : 620
        #endif
    }

    private var placeholder: String {
        if let token { return "Search \(token.title)" }
        if solid { return "Search or enter an address" }
        return editsCurrent ? "Search or enter an address" : "Search \(platform.title), type a site, or name a platform + Tab"
    }

    /// Snel een platform kiezen (ook zonder toetsenbord, bijv. op iPhone).
    private var platformChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(MediaPlatform.allCases) { p in
                    Button { withAnimation(Motion.quick()) { token = (token == p ? nil : p) }; focused = true } label: {
                        Label(p.title, systemImage: p.symbol).font(.caption.weight(.medium))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Capsule().fill(p == platform && token != nil ? theme.accent.opacity(0.85) : theme.foreground.opacity(0.07)))
                            .foregroundStyle(p == platform && token != nil ? Color.white : theme.foreground)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 10)
        }
        .scrollIndicators(.hidden)
    }

    private var hintBar: some View {
        HStack(spacing: 14) {
            #if os(macOS)
            Label("open", systemImage: "return")
            Label("platform", systemImage: "arrow.right.to.line")
            Label("choose", systemImage: "arrow.up.arrow.down")
            Label("close", systemImage: "escape")
            #else
            Text("Tip: type a platform name and press Tab on a keyboard")
            #endif
            Spacer()
        }
        .font(.caption2).foregroundStyle(theme.secondary)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    @ViewBuilder private func row(_ s: Suggestion, selected: Bool) -> some View {
        HStack(spacing: 10) {
            switch s {
            case .open(let url):
                icon("globe"); Text("Open \(url.host ?? url.absoluteString)").lineLimit(1); Spacer()
                Text(url.absoluteString).font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
            case .search(let p, let q):
                icon(p.symbol); Text("Search \(p.title) for “\(q)”").lineLimit(1); Spacer()
            case .tab(let tab):
                icon("square.on.square"); Text(tab.customTitle ?? tab.fullTitle).lineLimit(1); Spacer()   // V31.2: eigen tabnaam
                Text("Switch to tab").font(.caption).foregroundStyle(theme.secondary)
            case .item(let item, let kind):
                icon(kind == "bookmark" ? "bookmark" : "clock.arrow.circlepath"); Text(item.title).lineLimit(1); Spacer()
                Text(item.url.host ?? "").font(.caption).foregroundStyle(theme.secondary).lineLimit(1)
            case .site(let s, let q):
                icon("magnifyingglass"); Text("Search \(s.name) for “\(q)”").lineLimit(1); Spacer()
            case .browse(let q):
                icon("sparkle.magnifyingglass"); Text("Browse for Me: “\(q)”").lineLimit(1); Spacer()
                Text("Overview").font(.caption).foregroundStyle(theme.secondary)
            case .math(let value):
                icon("equal"); Text(value).font(.body.weight(.semibold).monospacedDigit()).lineLimit(1).textSelection(.disabled); Spacer()
                Text("Copy").font(.caption).foregroundStyle(theme.secondary)
            case .suggest(let p, let q):
                icon("magnifyingglass"); Text(q).lineLimit(1); Spacer()
                #if os(macOS)
                Text(p.title).font(.caption).foregroundStyle(theme.secondary)
                #else
                Text(p.title).font(.caption).foregroundStyle(theme.secondary).padding(.trailing, 32)
                #endif
            case .command(let c):
                icon(c.symbol); Text(c.title).lineLimit(1); Spacer()
                Text("Action").font(.caption).foregroundStyle(theme.secondary)
            }
        }
        #if os(iOS)
        // V34: ↖ zet de suggestie in het veld, zodat je hem kunt aanvullen (zoals in Google en Safari).
        .overlay(alignment: .trailing) {
            if case .suggest(_, let q) = s {
                Button { text = q + " " } label: { Image(systemName: "arrow.up.left").font(.system(size: 14, weight: .medium)).foregroundStyle(theme.secondary).frame(width: 44, height: 40).contentShape(Rectangle()) }
                    .buttonStyle(.plain).padding(.trailing, -12).accessibilityLabel("Edit “\(q)”")
            }
        }
        #endif
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? theme.foreground.opacity(0.09) : .clear))
        .contentShape(Rectangle())
    }
    private func icon(_ name: String) -> some View {
        Image(systemName: name).frame(width: 20).foregroundStyle(theme.secondary)
    }

    // MARK: Acties

    /// "youtube" + Tab → YouTube-label; wat je daarna typt is de zoekterm.
    private func tabToSearch() -> Bool {
        guard CommandBarPrefs.tabToSearch, token == nil, let p = SearchToken.platform(for: text) else { return false }
        withAnimation(Motion.quick()) { token = p }
        text = ""
        return true
    }

    private func commit(_ index: Int) {
        let list = suggestions
        guard !list.isEmpty else { close(); return }
        switch list[min(index, list.count - 1)] {
        case .open(let url): open(url)
        case .search(let p, let q), .suggest(let p, let q):
            #if os(macOS)
            if p == .spotify, SpotifyController.shared.isInstalled, NewTabStore.shared.layout.spotifySearchInApp {
                SpotifyController.shared.openInSpotifyApp(uri: "spotify:search:" + (q.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? q))
                close(); return
            }
            #endif
            if let url = p.url(for: q, webEngine: settings.searchEngine) { open(url) } else { close() }
        case .tab(let tab): workspace.select(tab); close()
        case .item(let item, _): open(item.url)
        case .site(let s, let q): if let url = s.url(for: q) { open(url) } else { close() }
        case .browse(let q): close(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { workspace.browseQuery = q }
        case .math(let value):
            Clipboard.copy(text: value); close()
            workspace.selected.session.showNotice(.success, "Copied", value)
        case .command(let c): close(); DispatchQueue.main.async { c.run(workspace) }
        }
    }

    private func open(_ url: URL) {
        if editsCurrent { workspace.selected.session.showsNewTabPage = false; workspace.selected.session.load(url) }
        else { workspace.addTab(url: url) }
        close()
    }
    private func close() {
        withAnimation(Motion.fade(0.15)) { workspace.showCommandBar = false }
    }
}


struct AddressMorph: ViewModifier {
    let namespace: Namespace.ID?
    func body(content: Content) -> some View {
        if let namespace { content.matchedGeometryEffect(id: "address", in: namespace) } else { content }
    }
}

private struct CommandBarSurface: ViewModifier {
    let solid: Bool
    func body(content: Content) -> some View {
        if solid { content } else {
            content.joeToepGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous)).shadow(color: .black.opacity(0.25), radius: 30, y: 12)
        }
    }
}

/// V21 — Acties die je in de zoekbalk kunt typen (Arc-stijl command palette).
struct PaletteCommand {
    let title: String
    let symbol: String
    let keywords: [String]
    let run: @MainActor (BrowserWorkspace) -> Void

    @MainActor static var all: [PaletteCommand] { base + platformSpecific + deviceCommands + v26Commands }
    /// V26: Split View, pagina-assistent, Boosts en Spaces ("> split", "summarise", "space work" …).
    @MainActor private static var v26Commands: [PaletteCommand] {
        var list: [PaletteCommand] = []
        if V26Prefs.splitEnabled() {
            list.append(PaletteCommand(title: "Split View (Open / Close)", symbol: "rectangle.split.2x1", keywords: ["split", "side by side", "two tabs", "naast"]) {
                $0.toggleSplit() })
            list.append(PaletteCommand(title: "Swap Split View Panes", symbol: "arrow.left.arrow.right", keywords: ["swap", "split"]) { $0.swapSplitPanes() })
        }
        if V26Prefs.assistantEnabled() {
            list.append(PaletteCommand(title: "Summarise Page (Page Assistant)", symbol: "sparkles",
                                       keywords: ["summarise", "summarize", "summary", "assistant", "ask", "ai", "samenvatten"]) { $0.showAssistant = true })
        }
        if V26Prefs.boostsEnabled() {
            list.append(PaletteCommand(title: "Boost This Site…", symbol: "paintbrush.pointed", keywords: ["boost", "css", "customise", "customize", "style"]) { ws in
                if ws.selected.session.boostSite != nil { ws.showBoostEditor = true } })
            list.append(PaletteCommand(title: "Zap Elements (hide parts of this page)", symbol: "bolt", keywords: ["zap", "hide", "remove element"]) {
                $0.selected.session.startZap() })
        }
        if V26Prefs.spacesEnabled() {
            list.append(PaletteCommand(title: "New Space", symbol: "plus.square.on.square", keywords: ["space", "new space", "ruimte"]) { _ = $0.addSpace() })
            // V27: zelfde naam (bijv. hernoemd) → volgnummer erachter, zodat elk commando uniek blijft.
            var seenNames: [String: Int] = [:]
            for space in SpaceStore.load() {
                seenNames[space.name, default: 0] += 1
                let label = seenNames[space.name]! > 1 ? "\(space.name) (\(seenNames[space.name]!))" : space.name
                let symbol = space.symbolIsEmoji ? "square.stack" : space.symbol
                list.append(PaletteCommand(title: "Switch to Space “\(label)”", symbol: symbol, keywords: ["space", space.name.lowercased()]) {
                    $0.switchSpace(to: space.id) })
                list.append(PaletteCommand(title: "Move Tab to Space “\(label)”", symbol: "arrow.right.square", keywords: ["move", "space", space.name.lowercased()]) {
                    $0.moveTab($0.selected, toSpace: space.id) })
            }
        }
        return list
    }
    /// "Verder op iPhone" / "Hier verder (van Mac)" voor elk verbonden apparaat.
    @MainActor private static var deviceCommands: [PaletteCommand] {
        let sync = TabSyncService.shared
        // V27: één regel per apparaatnaam. Hetzelfde apparaat kon met een oud én een nieuw id in de lijst staan
        // (bijv. na opnieuw installeren), waardoor "Continue on eiFoon" dubbel verscheen; het laatst geziene id wint.
        var newest: [String: String] = [:]   // naam → id
        for (id, name) in sync.devices where id != sync.deviceID {
            let seen = sync.peerStates[id]?.lastSeen ?? .distantPast
            if let other = newest[name], (sync.peerStates[other]?.lastSeen ?? .distantPast) >= seen { continue }
            newest[name] = id
        }
        return newest.map { (key: $0.value, value: $0.key) }.sorted { $0.value < $1.value }.flatMap { id, name in [
            PaletteCommand(title: "Continue on \(name)", symbol: "arrow.up.forward.app", keywords: ["continue", "send", "handoff", name.lowercased()]) {
                $0.continuePlayback(on: id) },
            PaletteCommand(title: "Take Over from \(name)", symbol: "arrow.down.backward.circle", keywords: ["take over", "here", "handoff", name.lowercased()]) {
                $0.takeOverFrom(device: id) },
        ] }
    }
    @MainActor private static var platformSpecific: [PaletteCommand] {
        #if os(macOS)
        return [PaletteCommand(title: "Print Page", symbol: "printer", keywords: ["print"]) { $0.selected.session.printPage() }]
        #else
        return [PaletteCommand(title: "Find on Page", symbol: "text.magnifyingglass", keywords: ["find", "search page"]) { $0.selected.session.presentFind() }]
        #endif
    }
    @MainActor private static let base: [PaletteCommand] = [
        PaletteCommand(title: "Pin / Unpin Tab", symbol: "pin", keywords: ["pin", "unpin"]) { $0.togglePin($0.selected) },
        // V29
        PaletteCommand(title: "All Tabs", symbol: "square.grid.2x2", keywords: ["overview", "tabs", "grid"]) { $0.toggleTabOverview() },
        PaletteCommand(title: "Tidy Tabs by Site", symbol: "wand.and.sparkles", keywords: ["tidy", "group", "sort", "opruimen"]) { $0.tidyTabs() },
        PaletteCommand(title: "Close Duplicate Tabs", symbol: "square.on.square.dashed", keywords: ["duplicates", "double", "dubbel"]) { $0.closeDuplicateTabs() },
        PaletteCommand(title: "Rename Tab…", symbol: "pencil", keywords: ["rename", "name", "hernoem"]) { $0.panel = .rename($0.selectedID) },
        PaletteCommand(title: "Back to Pinned Page", symbol: "arrow.uturn.left", keywords: ["pinned", "reset"]) { $0.returnToPinnedPage($0.selected) },
        PaletteCommand(title: "Note for This Page", symbol: "note.text", keywords: ["note", "notitie"]) { $0.panel = .note },
        PaletteCommand(title: "Task Manager", symbol: "gauge.with.dots.needle.33percent", keywords: ["task", "memory", "cpu", "performance", "geheugen", "taakbeheer"]) { $0.panel = .tasks },   // V33
        PaletteCommand(title: "Sleep Idle Tabs", symbol: "moon.zzz", keywords: ["sleep", "memory", "slaap", "suspend"]) { $0.sleepIdleTabs() },
        PaletteCommand(title: "Site Settings", symbol: "slider.horizontal.3", keywords: ["site", "cookies", "permissions", "clear data"]) { $0.panel = .site },
        PaletteCommand(title: "Copy as Markdown", symbol: "text.quote", keywords: ["markdown", "copy"]) { $0.copyMarkdown() },
        PaletteCommand(title: "Copy Screenshot", symbol: "camera.viewfinder", keywords: ["screenshot", "capture"]) { $0.selected.session.copyScreenshot() },
        PaletteCommand(title: "Downloads", symbol: "arrow.down.circle", keywords: ["downloads", "files"]) { $0.showDownloads = true },
        PaletteCommand(title: "Mute / Unmute Tab", symbol: "speaker.slash", keywords: ["mute", "unmute", "dempen"]) { $0.selected.session.toggleTabMuted() },
        PaletteCommand(title: "Duplicate Tab", symbol: "plus.square.on.square", keywords: ["duplicate", "copy tab"]) { $0.duplicate($0.selected) },
        PaletteCommand(title: "Close Tab", symbol: "xmark", keywords: ["close"]) { $0.close($0.selected) },
        PaletteCommand(title: "Clear Loose Tabs", symbol: "sparkles", keywords: ["clear", "clean"]) { $0.clearLooseTabs() },
        PaletteCommand(title: "Reopen Closed Tab", symbol: "arrow.uturn.backward", keywords: ["reopen", "undo", "restore"]) { $0.reopenClosedTab() },
        PaletteCommand(title: "New Private Tab", symbol: "eyeglasses", keywords: ["private", "incognito"]) { $0.addPrivateTab() },
        PaletteCommand(title: "New Group with This Tab", symbol: "folder.badge.plus", keywords: ["group", "folder"]) { $0.newGroup(with: $0.selected) },
        PaletteCommand(title: "Show / Hide Sidebar", symbol: "sidebar.left", keywords: ["sidebar", "vertical"]) { _ in
            NotificationCenter.default.post(name: .joeToepToggleSidebar, object: nil) },
        PaletteCommand(title: "Picture in Picture", symbol: "pip", keywords: ["pip", "picture", "float"]) { $0.selected.session.togglePictureInPicture() },
        PaletteCommand(title: "Audio Only (hide video)", symbol: "waveform", keywords: ["audio", "hide video", "battery"]) { MediaExtras.shared.toggleAudioOnly(on: $0.selected.session) },
        PaletteCommand(title: "Loop Video", symbol: "repeat", keywords: ["loop", "repeat"]) { MediaExtras.shared.toggleLoop(on: $0.selected.session) },
        PaletteCommand(title: "Volume Boost 200%", symbol: "speaker.plus", keywords: ["boost", "louder", "volume"]) { MediaExtras.shared.setBoost(2, on: $0.selected.session) },
        PaletteCommand(title: "Volume Boost Off", symbol: "speaker", keywords: ["boost off", "normal volume"]) { MediaExtras.shared.setBoost(1, on: $0.selected.session) },
        PaletteCommand(title: "Save Current Frame", symbol: "camera", keywords: ["screenshot", "frame", "snapshot"]) { MediaExtras.shared.captureFrame(from: $0.selected.session) },
        PaletteCommand(title: "Reader Mode", symbol: "doc.plaintext", keywords: ["reader", "read"]) { $0.selected.session.toggleReader() },
        PaletteCommand(title: "Read This Page Aloud", symbol: "speaker.wave.2", keywords: ["read aloud", "listen", "voice", "speak"]) { $0.selected.session.readAloud() },   // V34.3
        PaletteCommand(title: "Save for Later", symbol: "clock.badge.checkmark", keywords: ["later", "read later", "watch later", "save"]) { $0.saveForLater() },
        PaletteCommand(title: "Show Later", symbol: "clock", keywords: ["later", "saved", "queue"]) { ws in
            ws.libraryOpensLater = true; NotificationCenter.default.post(name: .joeToepShowLibrary, object: nil) },
        PaletteCommand(title: "Reload Page", symbol: "arrow.clockwise", keywords: ["reload", "refresh"]) { $0.selected.session.reload() },
        PaletteCommand(title: "Force Refresh Player", symbol: "arrow.triangle.2.circlepath", keywords: ["force", "restart"]) { $0.selected.session.forceRefresh() },
        PaletteCommand(title: "Pause Everything", symbol: "pause.circle", keywords: ["pause all", "stop", "silence"]) { _ in MediaHub.shared.scan(); MediaHub.shared.pauseAll() },
        PaletteCommand(title: "Spotify Play / Pause", symbol: "music.note", keywords: ["spotify", "music"]) { _ in SpotifyController.shared.perform(.playPause) },
        PaletteCommand(title: "Sleep Timer 30 min", symbol: "moon.zzz", keywords: ["sleep", "timer"]) { _ in SpotifyCoordinator.shared.startSleepTimer(minutes: 30) },
        PaletteCommand(title: "Copy Link", symbol: "link", keywords: ["copy", "url", "link"]) { ws in if let url = ws.selected.currentURL { Clipboard.copy(url) } },
        PaletteCommand(title: "Settings", symbol: "gearshape", keywords: ["settings", "preferences", "options"]) { ws in
            NotificationCenter.default.post(name: .joeToepOpenSettings, object: ws.selected.session) },
    ]
}


/// V22.2: open panelen (zoekbalk, instellingen, …) melden zich hier aan. Op de Mac sluit Esc
/// via een app-brede monitor altijd het bovenste paneel — ook als de webview de focus heeft.
@MainActor
enum EscapeStack {
    struct Entry { let id: UUID; let action: () -> Void; let windowNumber: Int? }
    static var handlers: [Entry] = []
    static func push(_ id: UUID, windowNumber: Int? = nil, _ action: @escaping () -> Void) {
        pop(id); handlers.append(Entry(id: id, action: action, windowNumber: windowNumber))
    }
    static func pop(_ id: UUID) { handlers.removeAll { $0.id == id } }
    /// Heeft dit venster (nil = onbekend) een open paneel?
    static func hasPanel(in windowNumber: Int?) -> Bool { top(in: windowNumber) != nil }
    private static func top(in windowNumber: Int?) -> Entry? {
        handlers.last { $0.windowNumber == nil || windowNumber == nil || $0.windowNumber == windowNumber }
    }
    /// true als er iets gesloten werd.
    @discardableResult
    static func handle(in windowNumber: Int? = nil) -> Bool {
        guard let entry = top(in: windowNumber) else { return false }
        entry.action(); return true
    }
}

private struct ClosesOnEscape: ViewModifier {
    let action: () -> Void
    @State private var id = UUID()
    @State private var appeared = false
    @State private var windowNumber: Int?
    func body(content: Content) -> some View {
        content
            #if os(macOS)
            // V22.2: het venster waarin dit paneel ÉCHT staat (niet het venster dat toevallig key was).
            // Alleen registreren met een bekend venster én zolang het paneel zichtbaar is.
            .background(WindowNumberReader { number in
                windowNumber = number
                if appeared, let number { EscapeStack.push(id, windowNumber: number, action) }
            })
            #endif
            .onAppear {
                appeared = true
                #if os(macOS)
                if let windowNumber { EscapeStack.push(id, windowNumber: windowNumber, action) }
                #else
                EscapeStack.push(id, action)
                #endif
            }
            .onDisappear { appeared = false; EscapeStack.pop(id) }
    }
}

#if os(macOS)
/// Meldt het windowNumber van het venster waarin deze (onzichtbare) view staat, ook bij verhuizen.
private struct WindowNumberReader: NSViewRepresentable {
    let onChange: (Int?) -> Void
    func makeNSView(context: Context) -> NSView { Probe(onChange) }
    func updateNSView(_ nsView: NSView, context: Context) {}
    final class Probe: NSView {
        let onChange: (Int?) -> Void
        init(_ onChange: @escaping (Int?) -> Void) { self.onChange = onChange; super.init(frame: .zero) }
        required init?(coder: NSCoder) { self.onChange = { _ in }; super.init(coder: coder) }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let number = window?.windowNumber else { return }
            DispatchQueue.main.async { [onChange] in onChange(number) }
        }
    }
}
#endif

extension View {
    func closesOnEscape(_ action: @escaping () -> Void) -> some View { modifier(ClosesOnEscape(action: action)) }
}
