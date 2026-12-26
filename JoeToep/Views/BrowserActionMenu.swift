import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// V34.4 — De gedeelde functielijst (`BrowserAction`) gekoppeld aan de app: wat is de stand, wat doet een functie, en hoe staat hij in een menu.

extension ActionContext.Device {
    /// Het apparaat waar de app nu op draait.
    static let current: ActionContext.Device = {
        #if os(macOS)
        return .mac
        #else
        return UIDevice.current.userInterfaceIdiom == .phone ? .phone : .pad
        #endif
    }()
}

extension ActionContext {
    /// De stand van de tab die je nu ziet.
    @MainActor init(_ ws: BrowserWorkspace) {
        let tab = ws.selected, s = tab.session, extras = MediaExtras.shared.state(for: s), address = s.shownURL
        device = .current
        hasPage = s.hasPage && !s.showsNewTabPage
        hasAddress = ["http", "https"].contains(address?.scheme?.lowercased() ?? "") && !s.showsNewTabPage
        hasMedia = s.isPlaying || s.siteMedia || s.isInPictureInPicture || NavigationPolicy.isPlaybackPage(s.currentURL)
        canBoost = s.boostSite != nil && !s.showsNewTabPage
        canGoBack = s.canGoBack; canGoForward = s.canGoForward
        tabs = ws.visibleTabs.count; closedTabs = ws.closedTabs.count; spaces = ws.spaces.count
        pinned = tab.pinned; leftPinnedPage = tab.leftPinnedPage; muted = s.isTabMuted
        readerOpen = s.isReaderActive; desktopSite = s.effectivePresentation == .desktop; assistantOpen = ws.showAssistant; zapping = s.isZapping
        bookmarked = BrowserLibrary.shared.isBookmarked(address); savedForLater = BrowserLibrary.shared.isSavedForLater(address)
        inPictureInPicture = s.isInPictureInPicture; audioOnly = extras.audioOnly; looping = extras.loop; boost = extras.boost
        sleepTimerRunning = SpotifyCoordinator.shared.sleepEnds != nil
        zoom = s.effectiveZoom
        splitOpen = ws.split != nil
        splitEnabled = V26Prefs.splitEnabled() && device != .phone   // op de iPhone is er geen plek voor twee pagina's
        spacesEnabled = V26Prefs.spacesEnabled(); assistantEnabled = V26Prefs.assistantEnabled(); boostsEnabled = V26Prefs.boostsEnabled()
        hasSidebar = SidebarPrefs.enabled(UserDefaults.standard.bool(forKey: "sidebarTabsV21"))
    }
}

extension BrowserAction {
    /// Eén uitvoering per functie, welk menu hem ook start.
    @MainActor func run(_ ws: BrowserWorkspace) {
        let tab = ws.selected, s = tab.session, context = ActionContext(ws)
        guard isOffered(context) else { return }
        switch self {
        case .newTab: ws.requestNewTab()
        case .newPrivateTab: ws.addPrivateTab()
        case .newWindow: NotificationCenter.default.post(name: WindowOpener.notification, object: nil)
        case .reopenClosedTab: ws.reopenClosedTab()
        case .duplicateTab: ws.duplicate(tab)
        case .renameTab: ws.panel = .rename(tab.id)
        case .pinTab: ws.togglePin(tab)
        case .muteTab: s.toggleTabMuted()
        case .backToPinnedPage: ws.returnToPinnedPage(tab)
        case .newGroup: _ = ws.newGroup(with: tab)
        case .closeTab: ws.closeFront()
        case .closeOtherTabs: withAnimation(Motion.quick()) { ws.closeOthers(tab) }
        case .closeDuplicateTabs: withAnimation(Motion.quick()) { _ = ws.closeDuplicateTabs() }
        case .clearLooseTabs: withAnimation(Motion.quick()) { ws.clearLooseTabs() }
        case .tidyTabs: withAnimation(Motion.quick()) { _ = ws.tidyTabs() }
        case .sleepIdleTabs: ws.sleepIdleTabs()
        case .taskManager: ws.panel = .tasks
        case .showAllTabs: ws.toggleTabOverview()
        case .recentTab: ws.selectRecent()

        case .home: s.goHome()
        case .back: s.goBack()
        case .forward: s.goForward()
        case .reload: s.reload()
        case .forceRefresh: s.forceRefresh()
        case .openAddress: ws.requestEditAddress()
        case .findOnPage: ws.findRequests += 1
        case .share: break   // een deelknop is een `ShareLink`; zie `ActionButton`
        case .copyLink:
            guard let url = s.shownURL else { return }
            s.copyLink(url)
        case .copyMarkdown: ws.copyMarkdown(tab)
        case .copyScreenshot: s.copyScreenshot()
        case .savePDF:
            #if os(macOS)
            s.savePDFWithPanel()
            #else
            s.sharePDF()
            #endif
        case .print: s.printPage()
        case .openInBrowser:
            guard let url = s.shownURL else { return }
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            UIApplication.shared.open(url)
            #endif
        case .readerView: s.toggleReader()
        case .readAloud: s.readAloud()
        case .siteLayout: s.requestSite(context.desktopSite ? .mobile : .desktop)
        case .zoomIn: s.zoom(by: 0.1)
        case .zoomOut: s.zoom(by: -0.1)
        case .actualSize: s.resetZoom()
        case .siteSettings: ws.panel = .site
        case .note: ws.panel = .note
        case .assistant: withAnimation(Motion.quick()) { ws.showAssistant.toggle() }
        case .boostSite: if s.boostSite != nil { ws.showBoostEditor = true }
        case .zap: s.isZapping ? s.stopZap() : s.startZap()

        case .bookmark: ws.toggleBookmark(tab)
        case .saveForLater: ws.toggleSavedForLater(tab)
        case .library: ws.libraryOpensLater = false; NotificationCenter.default.post(name: .joeToepShowLibrary, object: ws)
        case .later: ws.libraryOpensLater = true; NotificationCenter.default.post(name: .joeToepShowLibrary, object: ws)
        case .downloads: ws.showDownloads = true

        case .pictureInPicture: s.togglePictureInPicture()
        case .audioOnly: MediaExtras.shared.toggleAudioOnly(on: s)
        case .loopVideo: MediaExtras.shared.toggleLoop(on: s)
        case .volumeBoost: MediaExtras.shared.setBoost(context.boost >= 2.99 ? 1 : context.boost + 0.5, on: s)
        case .saveFrame: MediaExtras.shared.captureFrame(from: s)
        case .sleepTimer:
            if context.sleepTimerRunning { SpotifyCoordinator.shared.cancelSleepTimer(); s.showNotice(.information, "Sleep timer cancelled", "") }
            else { SpotifyCoordinator.shared.startSleepTimer(minutes: 30); s.showNotice(.success, "Sleep timer set", "Everything pauses in 30 minutes.") }
        case .pauseEverything: MediaHub.shared.scan(); MediaHub.shared.pauseAll()
        case .spotify: SpotifyController.shared.perform(.playPause)

        case .splitView: withAnimation(Motion.quick(0.22)) { ws.toggleSplit() }
        case .swapPanes: ws.swapSplitPanes()
        case .newSpace: withAnimation(Motion.quick()) { _ = ws.addSpace() }
        case .nextSpace: withAnimation(Motion.quick()) { ws.switchToNeighbourSpace(1) }
        case .previousSpace: withAnimation(Motion.quick()) { ws.switchToNeighbourSpace(-1) }
        case .sidebar: NotificationCenter.default.post(name: .joeToepToggleSidebar, object: nil)
        case .settings: ws.showCommandBar = false; NotificationCenter.default.post(name: .joeToepOpenSettings, object: s)
        }
    }

    /// Naam en symbool voor in een menu.
    func label(_ context: ActionContext = ActionContext()) -> some View { Label(title(context), systemImage: symbol(context)) }
}

extension WebSession {
    /// Kopieert een adres en zegt dat het gelukt is, waar je het ook koos.
    func copyLink(_ url: URL) { Clipboard.copy(url); showNotice(.success, "Link copied", url.host ?? url.absoluteString) }
}

extension BrowserWorkspace {
    /// Een bladwijzer zetten of weghalen, met melding. V34.4: ook voor een pagina die niet laadde; de knop deed daar niets.
    func toggleBookmark(_ tab: BrowserTab) {
        guard let url = tab.session.shownURL, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        let library = BrowserLibrary.shared
        library.toggleBookmark(title: tab.fullTitle, url: url)
        tab.session.showNotice(.success, library.isBookmarked(url) ? "Bookmark added" : "Bookmark removed", tab.fullTitle)
    }
    /// V34.4: nog een keer = weer uit de lijst, net als bij een bladwijzer.
    func toggleSavedForLater(_ tab: BrowserTab) {
        let library = BrowserLibrary.shared, url = tab.session.shownURL
        guard library.isSavedForLater(url) else { saveForLater(tab); return }
        library.removeLater(url)
        tab.session.showNotice(.information, "Removed from Later", tab.fullTitle, action: "Undo") { [weak self, weak tab] in if let self, let tab { self.saveForLater(tab) } }
    }
    /// Het venster waar deze tab in zit (een menu kent alleen zijn eigen tab).
    static func owner(of session: WebSession) -> BrowserWorkspace? {
        registry.allObjects.first { ws in ws.tabs.contains { $0.session === session } } ?? active
    }
}

/// Eén functie als menuregel. Kan hij nu niets, dan is hij grijs.
struct ActionButton: View {
    let action: BrowserAction, context: ActionContext, workspace: BrowserWorkspace
    init(_ action: BrowserAction, _ context: ActionContext, _ workspace: BrowserWorkspace) { self.action = action; self.context = context; self.workspace = workspace }
    var body: some View {
        if action == .share {
            if context.hasAddress, let url = workspace.selected.session.shownURL { ShareLink(item: url) { action.label(context) } }
        } else if action.isOffered(context) {
            Button(role: action == .closeTab ? .destructive : nil) { action.run(workspace) } label: { action.label(context) }.disabled(!action.isAvailable(context))
        }
    }
}

/// Het ⋯-menu op de Mac: dezelfde kopjes als op de iPhone. Wat je vaak gebruikt staat meteen in beeld, de rest in een submenu.
struct MoreMenuContent: View {
    @ObservedObject var workspace: BrowserWorkspace
    @ObservedObject var session: WebSession
    @ObservedObject private var library = BrowserLibrary.shared
    @ObservedObject private var extras = MediaExtras.shared

    var body: some View {
        let context = ActionContext(workspace)
        let button = { (action: BrowserAction) in ActionButton(action, context, workspace) }
        Section { button(.newTab); button(.newPrivateTab); button(.reopenClosedTab) }
        Section { button(.bookmark); button(.saveForLater); button(.findOnPage); button(.share) }
        if context.hasMedia { Section(BrowserAction.media.title) { ForEach(BrowserAction.media.actions) { button($0) } } }
        Section {
            ForEach([BrowserAction.page, BrowserAction.tab, BrowserAction.allTabs]) { group in
                Menu(group.title) { ForEach(group.actions) { button($0) } }
            }
        }
        Section { button(.zoomIn); button(.zoomOut); button(.actualSize); button(.reload); button(.forceRefresh) }
        Section { button(.library); button(.later); button(.downloads) }
        Section { button(.settings) }
    }
}

extension KeyCombo {
    var shortcut: KeyboardShortcut {
        var m: EventModifiers = []
        if modifiers.contains(.command) { m.insert(.command) }
        if modifiers.contains(.shift) { m.insert(.shift) }
        if modifiers.contains(.option) { m.insert(.option) }
        if modifiers.contains(.control) { m.insert(.control) }
        let k: KeyEquivalent = switch key { case .char(let c): KeyEquivalent(c); case .tab: .tab; case .escape: .escape }
        return KeyboardShortcut(k, modifiers: m)
    }
}

extension BrowserAction {
    /// Een regel in de menubalk (of een onzichtbare sneltoets op de iPad): naam en toets uit de lijst.
    func menuItem(enabled: Bool = true, _ run: @escaping () -> Void) -> some View {
        Button(menuTitle, action: run).keyboardShortcut(keys?.shortcut).disabled(!enabled)
    }
    /// Een regel in "Shortcuts" in de instellingen.
    var shortcutRow: some View { LabeledContent(menuTitle.replacingOccurrences(of: "…", with: ""), value: keys?.label ?? "") }
}
