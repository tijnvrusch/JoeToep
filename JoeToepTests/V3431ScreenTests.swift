#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import JoeToep

/// V34.3.1 — elk scherm van de Mac-app echt opbouwen en tekenen: licht en donker, leeg en vol, breed en smal. Een scherm dat
/// crasht, leeg blijft of zichzelf eindeloos opnieuw tekent, valt hier door de mand. Er komt geen venster in beeld.
/// Plaatjes bewaren: `TEST_RUNNER_JT_PLATEN=1 xcodebuild test …`, daarna staan ze in het testresultaat.
final class V3431ScreenTests: V342MacCase {
    /// Met het beeldscherm uit maakt macOS geen enkele animatie af. Elk venster houdt dan een werkthread vast; na 64 staat de hele app stil
    /// en mislukken ook alle tests hierna (stem, video omzetten, laden).
    override func setUp() async throws {
        try await super.setUp()
        try XCTSkipIf(CGDisplayIsAsleep(CGMainDisplayID()) != 0, "Het beeldscherm staat uit; zet het aan voor de schermtests")
    }
    private static let keep = ProcessInfo.processInfo.environment["JT_PLATEN"] != nil
    private var settings: AppSettings { AppSettings(defaults: store) }
    private var visualizer = VisualizerStyle.off
    private let actions = WorkspaceActions(newTab: {}, closeTab: {}, pictureInPicture: {}, closeWindow: {}, reload: {})

    private func threadTime() -> Double { var t = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }
    /// Tekent `view` in een onzichtbaar venster en geeft terug hoeveel verschillende kleuren erin zitten.
    private func draw(_ name: String, _ size: CGSize, moves: Bool = false, file: StaticString = #filePath, line: UInt = #line, @ViewBuilder _ view: () -> some View) async throws {
        for dark in [false, true] {
            let look = name + (dark ? " (donker)" : ""); var theme = JoeToepTheme(); theme.style = dark ? .youtube : .light; theme.visualizer = visualizer
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.alphaValue = 0; window.ignoresMouseEvents = true; window.isExcludedFromWindowsMenu = true
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: AnyView(view().frame(width: size.width, height: size.height).background(theme.background)
                .environment(\.joeToepTheme, theme).environment(\.colorScheme, dark ? .dark : .light).tint(theme.accent)))
            window.contentView = host; window.orderBack(nil)
            defer { window.contentView = nil; window.close() }
            try await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded()
            if !dark && !moves {
                // Staat het scherm eenmaal, dan hoort er niets meer te gebeuren. Eén rustig moment is genoeg; wie blijft tekenen, heeft dat nooit.
                var least = Double.infinity
                for _ in 0..<6 where least > 0.1 { let before = threadTime(); try await Task.sleep(for: .milliseconds(200)); least = min(least, threadTime() - before) }
                XCTAssertLessThan(least, 0.1, "\(look) blijft rekenen terwijl er niets verandert", file: file, line: line)
            }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds), look, file: file, line: line); host.cacheDisplay(in: host.bounds, to: rep)
            var colours = Set<Int>()
            for x in stride(from: 1, to: rep.pixelsWide, by: 3) where colours.count < 4 {
                for y in stride(from: 1, to: rep.pixelsHigh, by: 3) { if let c = rep.colorAt(x: x, y: y) { colours.insert(Int(c.redComponent * 31) << 10 | Int(c.greenComponent * 31) << 5 | Int(c.blueComponent * 31)) } }
            }
            XCTAssertGreaterThan(colours.count, 3, "\(look) is leeg", file: file, line: line)
            if Self.keep, let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) {
                let shot = XCTAttachment(data: data, uniformTypeIdentifier: "public.jpeg"); shot.name = look; shot.lifetime = .keepAlways; add(shot)
            }
        }
    }
    /// Een werkruimte waar van alles in zit: vastgezette, gegroepeerde, privé- en slapende tabs en twee Spaces.
    private func full() -> BrowserWorkspace {
        let ws = workspace()
        for i in 1...9 { ws.addTab(url: url("/pagina\(i)")); ws.selected.rename(to: i == 4 ? String(repeating: "Een heel lange naam voor een tab ", count: 5) : "Pagina \(i) 🎬") }
        ws.togglePin(ws.tabs[1]); ws.togglePin(ws.tabs[2])
        ws.newGroup(with: ws.tabs[4]); if let g = ws.visibleGroups.first { ws.setGroup(ws.tabs[5], to: g.id) }
        ws.addPrivateTab(); _ = ws.addSpace(named: "Werk", switchTo: false)
        ws.select(ws.tabs[6]); return ws
    }
    private func library() -> BrowserLibrary {
        let l = BrowserLibrary(defaults: store)
        for i in 1...12 { l.recordVisit(title: "Bezocht \(i)", url: url("/b\(i)")); l.saveForLater(title: "Later \(i)", url: url("/l\(i)")) }
        for i in 1...4 { l.toggleBookmark(title: "Bladwijzer \(i)", url: url("/m\(i)")) }
        return l
    }
    private let panel = CGSize(width: 620, height: 720), small = CGSize(width: 360, height: 420)

    // MARK: Instellingen
    private static let pages = ["General", "Appearance", "Menu bar & buttons", "Privacy & cookies", "Sync & devices", "New tab page", "Music & Spotify", "Top bar auto-hide",
        "Tabs, sidebar & search bar", "Ad blocking & SponsorBlock", "SponsorBlock", "Tabs", "Audio visualizer", "Focus filters", "Internals & diagnostics",
        "Playback & Picture in Picture", SettingHelp.v26Page, SettingHelp.v27Page, SettingHelp.v28Page, SettingHelp.v29Page]
    func testEverySettingsPage() async throws {
        let ws = workspace(), model = settings
        try await draw("Instellingen", panel) { SettingsView(settings: model, session: ws.selected.session) }
        for name in Self.pages { try await draw("Instellingen, \(name)", panel) { NavigationStack { SettingsView(settings: model, session: ws.selected.session).page(name).formStyle(.grouped) } } }
    }
    func testEverySettingsPageInAdvancedModeOnASmallWindow() async throws {
        setting(["advancedModeV22": true]); let ws = workspace(), model = settings
        try await draw("Uitgebreid", small) { SettingsView(settings: model, session: ws.selected.session) }
        for name in Self.pages { try await draw("Uitgebreid, \(name)", small) { NavigationStack { SettingsView(settings: model, session: ws.selected.session).page(name).formStyle(.grouped) } } }
    }
    /// Elk zoekresultaat opent een pagina die bestaat.
    func testEverySearchResultLeadsToARealPage() {
        let words = "abcdefghijklmnopqrstuvwxyz".map(String.init), found = Set(words.flatMap { SettingHelp.search($0, advanced: true).map(\.page) })
        XCTAssertFalse(found.isEmpty); XCTAssertEqual(found.subtracting(Self.pages), [], "deze pagina kent Instellingen niet; je komt dan bij Afspelen uit")
    }

    // MARK: Hoofdschermen
    func testStartAndSearch() async throws {
        let ws = full(), model = settings, empty = workspace(); empty.addTab(url: nil)
        try await draw("Nieuw tabblad", CGSize(width: 1200, height: 800), moves: true) { NewTabPage(session: empty.selected.session, settings: model) }
        try await draw("Nieuw tabblad, smal", small, moves: true) { NewTabPage(session: empty.selected.session, settings: model) }
        try await draw("Nieuw tabblad aanpassen", panel) { NewTabCustomizeView() }
        try await draw("Zoekbalk", CGSize(width: 900, height: 600), moves: true) { CommandBarOverlay(workspace: ws, settings: model) }
        for platform in MediaPlatform.allCases.prefix(3).map(Optional.some) + [nil] {
            try await draw("Overlay \(platform?.rawValue ?? "")", CGSize(width: 1000, height: 700), moves: true) { OverlayDashboard(workspace: ws, token: .constant(platform), editing: .constant(false), open: { _ in }, close: {}) }
        }
        try await draw("Welkom", CGSize(width: 900, height: 700)) { OnboardingView(settings: model) }
    }
    func testTabsAndSidebar() async throws {
        let ws = full(), model = settings, one = BrowserWorkspace(store: TabSessionStore(defaults: UserDefaults(suiteName: suite + ".leeg")!))
        for (name, w) in [("vol", ws), ("één tab", one)] {
            try await draw("Zijbalk, \(name)", CGSize(width: 250, height: 800)) { SidebarView(workspace: w, settings: model, actions: self.actions, topInset: 40) }
            setting(["sidebarWidthV21": 190.0]); defer { setting(["sidebarWidthV21": 250.0]) }
            try await draw("Zijbalk smal, \(name)", CGSize(width: 190, height: 400)) { SidebarView(workspace: w, settings: model, actions: self.actions, topInset: 0) }
            try await draw("Tabbalk, \(name)", CGSize(width: 1100, height: 44)) { TabBarView(workspace: w, settings: model, editing: .constant(false)) }
            try await draw("Tabbalk smal, \(name)", CGSize(width: 520, height: 44)) { TabBarView(workspace: w, settings: model, editing: .constant(false)) }
            try await draw("Adres typen, \(name)", CGSize(width: 900, height: 44)) { TabBarView(workspace: w, settings: model, editing: .constant(true)) }
            for width in [520.0, 700, 1300] { try await draw("Knoppenbalk \(Int(width)), \(name)", CGSize(width: width, height: 52)) { PlayerControlBar(session: w.selected.session, settings: model, availableWidth: width, actions: self.actions, showSettings: {}) } }
        }
        try await draw("Tabvoorbeeld", CGSize(width: 300, height: 160)) { TabHoverPreview(tab: ws.selected) }
    }
    func testPagesSideBySideAndPeek() async throws {
        let ws = full(), model = settings
        ws.openSplit(with: ws.tabs[7]); try await draw("Split View", CGSize(width: 1100, height: 700), moves: true) { WorkspaceTabStack(workspace: ws, settings: model, actions: self.actions) }
        try await draw("Split View, smal", CGSize(width: 420, height: 760), moves: true) { WorkspaceTabStack(workspace: ws, settings: model, actions: self.actions) }
        try await draw("Peek", CGSize(width: 900, height: 600), moves: true) { PeekOverlay(workspace: ws, tab: ws.tabs[3], settings: model) }
        try await draw("Splitkop", CGSize(width: 500, height: 40)) { SplitPaneHeader(workspace: ws, tab: ws.tabs[3], focused: true) }
    }

    /// In elk van de negen thema's moet je alles kunnen lezen (WCAG: 4,5 voor tekst, 3 voor bijschriften en knoppen).
    func testEveryThemeIsReadable() throws {
        func light(_ c: Color) throws -> Double {
            let n = try XCTUnwrap(NSColor(c).usingColorSpace(.sRGB)); func part(_ v: CGFloat) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(n.redComponent) + 0.7152 * part(n.greenComponent) + 0.0722 * part(n.blueComponent)
        }
        func contrast(_ a: Color, _ b: Color) throws -> Double { let x = try light(a), y = try light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
        for style in ThemeStyle.allCases {
            var theme = JoeToepTheme(); theme.style = style
            XCTAssertGreaterThan(try contrast(theme.foreground, theme.background), 4.5, "tekst in \(style.title)")
            XCTAssertGreaterThan(try contrast(theme.secondary, theme.background), 3, "bijschrift in \(style.title)")
        }
    }

    // MARK: Panelen
    func testPanels() async throws {
        let ws = full(), session = ws.selected.session, model = settings, shelf = library()
        try await draw("Bibliotheek", panel) { LibraryView(library: shelf, workspace: ws) }
        let none = BrowserLibrary(defaults: UserDefaults(suiteName: suite + ".leeg")!); try await draw("Bibliotheek, leeg", small) { LibraryView(library: none, workspace: ws) }
        try await draw("Downloads", panel) { DownloadsView() }
        try await draw("Downloads, snel", small) { DownloadsQuickList(showAll: {}) }
        try await draw("Downloaden", panel) { DownloadSheet(session: session) }
        try await draw("Taakbeheer", panel) { TaskManagerView(workspace: ws) }
        try await draw("Makersgereedschap", panel, moves: true) { CreatorToolsView(session: session) }
        try await draw("Assistent", panel) { PageAssistantPanel(workspace: ws) }
        try await draw("Boost", panel) { BoostEditorView(workspace: ws, session: session) }
        try await draw("Space bewerken", panel) { SpaceEditorSheet(workspace: ws, spaceID: ws.activeSpaceID) }
        try await draw("Media", panel) { MediaHubPanel() }
        try await draw("Snelheid", small) { SpeedPanel(session: session, settings: model) }
        for p in [WorkspacePanel.rename(ws.selected.id), .note, .site, .tasks] { try await draw("Paneel \(p.id.prefix(6))", small) { PanelSheet(workspace: ws, panel: p) } }
        ws.addPrivateTab(); try await draw("Site, nieuw tabblad", small) { PanelSheet(workspace: ws, panel: .site) }
    }
    func testNoticesAndSmallParts() async throws {
        let ws = full(), session = ws.selected.session, bar = CGSize(width: 520, height: 90)
        for kind in [SessionNotice.Kind.information, .success, .warning, .error] {
            var notice = SessionNotice(kind: kind, title: "Titel", message: String(repeating: "Uitleg in gewone taal. ", count: 4)); notice.action = kind == .warning ? "Toch openen" : nil
            try await draw("Melding \(kind)", bar) { NoticeBanner(notice: notice, dismiss: {}) }
        }
        for kind in [PageProblem.Kind.offline, .stopped, .failed("Geen antwoord"), .filtered(.shorts), .filtered(.posts), .filtered(.premium)] {
            try await draw("Probleem \(kind)", panel) { PageProblemView(problem: PageProblem(kind: kind, url: self.url("/x")), act: {}) }
        }
        for state in [NetworkMonitor.State.checking, .offline, .online(expensive: false, constrained: false), .online(expensive: true, constrained: true)] {
            try await draw("Verbinding \(state)", bar, moves: true) { ConnectionPill(state: state, isLoading: false, isBuffering: true, resolution: "1080p") }
        }
        try await draw("Zoeken in pagina", bar) { FindBar(session: session, visible: .constant(true)) }
        try await draw("Leesbalk", bar) { ReaderBar(session: session) }
        try await draw("Zappen", bar) { ZapBanner(session: session) }
        try await draw("Mediaknop", bar) { MediaHubButton(size: 32, iconSize: 15) }
        try await draw("Downloadknop", bar) { DownloadsButton(showAll: {}) }
        try await draw("PiP-knop", bar) { PiPButton(session: session, size: 32) }
        try await draw("Merk", bar) { BrandMark() }
        session.simulatePlayingForTests(true); visualizer = VisualizerStyle.allCases.last!; try await draw("Visualizer", bar, moves: true) { AudioVisualizer(playing: true).environment(\.scenePhase, .active) }; visualizer = .off
        try await draw("Speelt nu", CGSize(width: 260, height: 160), moves: true) { SidebarNowPlaying(workspace: ws) }
    }
}
#endif
