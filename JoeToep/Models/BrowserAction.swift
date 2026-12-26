import Foundation

/// V34.4 — Elke functie van JoeToep staat hier één keer: naam, symbool, sneltoets, zoekwoorden en wanneer hij iets kan.
/// Alle menu's putten hieruit: de Mac-menubalk, het ⋯-menu, het iPhone-menu, het tabmenu, het tab-overzicht, de zoekbalk en de
/// snelle acties. Zo heet een functie overal hetzelfde. Voorheen had elk menu zijn eigen lijst en liepen ze uit elkaar
/// ("Reader View", "Reader Mode" en "Reader" waren hetzelfde). Alleen Foundation, dus ook op Linux te testen.
enum BrowserAction: String, CaseIterable, Identifiable {
    // Tabs
    case newTab, newPrivateTab, newWindow, reopenClosedTab, duplicateTab, renameTab, pinTab, muteTab, backToPinnedPage, newGroup
    case closeTab, closeOtherTabs, closeDuplicateTabs, clearLooseTabs, tidyTabs, sleepIdleTabs, taskManager, showAllTabs, recentTab
    // Pagina
    case home, back, forward, reload, forceRefresh, openAddress, findOnPage, share, copyLink, copyMarkdown, copyScreenshot, savePDF, print, openInBrowser
    case readerView, readAloud, siteLayout, zoomIn, zoomOut, actualSize, siteSettings, note, assistant, boostSite, zap
    // Bewaren
    case bookmark, saveForLater, library, later, downloads
    // Media
    case pictureInPicture, audioOnly, loopVideo, volumeBoost, saveFrame, sleepTimer, pauseEverything, spotify
    // Indeling
    case splitView, swapPanes, newSpace, nextSpace, previousSpace, sidebar, settings

    var id: String { rawValue }

    /// `on` = de naam als de functie al aan staat ("Pin Tab" → "Unpin Tab"); `both` = in de menubalk, die de stand niet kent.
    /// `short` = voor tegels, waar weinig plek is.
    private struct Info {
        var title: String, symbol: String
        var on: String?, onSymbol: String?, both: String?
        var short: String?, shortOn: String?
        var keys: KeyCombo?, words: [String]
        init(_ title: String, _ symbol: String, on: String? = nil, _ onSymbol: String? = nil, both: String? = nil,
             short: String? = nil, shortOn: String? = nil, keys: KeyCombo? = nil, words: [String] = []) {
            self.title = title; self.symbol = symbol; self.on = on; self.onSymbol = onSymbol; self.both = both
            self.short = short; self.shortOn = shortOn; self.keys = keys; self.words = words
        }
    }

    private var info: Info {
        switch self {
        case .newTab: Info("New Tab", "plus", keys: .init("t"), words: ["new"])
        case .newPrivateTab: Info("New Private Tab", "eyeglasses", short: "Private Tab", keys: .init("n", .shift), words: ["private", "incognito"])
        case .newWindow: Info("New Window", "macwindow.badge.plus", keys: .init("n"), words: ["window"])
        case .reopenClosedTab: Info("Reopen Closed Tab", "arrow.uturn.backward", short: "Reopen Tab", keys: .init("t", .shift), words: ["reopen", "undo", "restore"])
        case .duplicateTab: Info("Duplicate Tab", "plus.square.on.square", keys: .init("d", .shift), words: ["duplicate", "copy tab"])
        case .renameTab: Info("Rename Tab…", "pencil", keys: .init("e", .option), words: ["rename", "name", "hernoem"])
        case .pinTab: Info("Pin Tab", "pin", on: "Unpin Tab", "pin.slash", both: "Pin / Unpin Tab", words: ["pin", "unpin"])
        case .muteTab: Info("Mute Tab", "speaker.slash", on: "Unmute Tab", "speaker.wave.2", both: "Mute / Unmute Tab", keys: .init("m", .control, command: false), words: ["mute", "unmute", "dempen"])
        case .backToPinnedPage: Info("Back to Pinned Page", "arrow.uturn.left", short: "Pinned Page", words: ["pinned", "reset"])
        case .newGroup: Info("New Group with This Tab", "folder.badge.plus", short: "New Group", words: ["group", "folder"])
        case .closeTab: Info("Close Tab", "xmark", keys: .init("w"), words: ["close"])
        case .closeOtherTabs: Info("Close Other Tabs", "xmark.square", short: "Close Others", keys: .init("w", .option), words: ["close others"])
        case .closeDuplicateTabs: Info("Close Duplicate Tabs", "square.on.square.dashed", short: "Close Duplicates", words: ["duplicates", "double", "dubbel"])
        case .clearLooseTabs: Info("Clear Loose Tabs", "eraser", short: "Clear Tabs", words: ["clear", "clean"])
        case .tidyTabs: Info("Tidy Tabs by Site", "wand.and.stars", short: "Tidy Tabs", words: ["tidy", "group", "sort", "opruimen"])
        case .sleepIdleTabs: Info("Sleep Idle Tabs", "moon.zzz", short: "Sleep Tabs", words: ["sleep", "memory", "slaap", "suspend"])
        case .taskManager: Info("Task Manager", "gauge.with.dots.needle.33percent", keys: .init(.escape, .shift, command: false), words: ["task", "memory", "cpu", "performance", "geheugen", "taakbeheer"])
        case .showAllTabs: Info("Show All Tabs", "square.grid.2x2", short: "All Tabs", keys: .init("t", .option), words: ["overview", "all tabs", "tabs", "grid"])
        case .recentTab: Info("Switch to Recent Tab", "arrow.left.arrow.right.square", short: "Recent Tab", keys: .init(.tab, .option, command: false), words: ["recent", "previous", "last tab"])

        case .home: Info("Home", "house", words: ["home", "start"])
        case .back: Info("Back", "chevron.backward", keys: .init("["), words: ["back", "terug"])
        case .forward: Info("Forward", "chevron.forward", keys: .init("]"), words: ["forward", "vooruit"])
        case .reload: Info("Reload Page", "arrow.clockwise", short: "Reload", keys: .init("r"), words: ["reload", "refresh"])
        case .forceRefresh: Info("Force Refresh", "arrow.triangle.2.circlepath", keys: .init("r", .shift), words: ["force", "restart", "player"])
        case .openAddress: Info("Open Address…", "character.cursor.ibeam", short: "Address", keys: .init("l"), words: ["address", "url", "location"])
        case .findOnPage: Info("Find on Page…", "text.magnifyingglass", short: "Find", keys: .init("f"), words: ["find", "search page", "zoek"])
        case .share: Info("Share…", "square.and.arrow.up", short: "Share", words: ["share", "send"])
        case .copyLink: Info("Copy Link", "link", keys: .init("c", .shift), words: ["copy", "url", "link"])
        case .copyMarkdown: Info("Copy Link as Markdown", "text.quote", short: "Copy Markdown", keys: .init("c", [.option, .shift]), words: ["markdown", "copy"])
        case .copyScreenshot: Info("Copy Screenshot", "camera.viewfinder", short: "Screenshot", keys: .init("2", .shift), words: ["screenshot", "capture"])
        case .savePDF: Info("Save as PDF…", "doc.richtext", short: "Save PDF", keys: .init("p", .shift), words: ["pdf", "export", "save"])
        case .print: Info("Print…", "printer", short: "Print", keys: .init("p"), words: ["print", "afdrukken"])
        case .openInBrowser: Info("Open in Default Browser", "safari", short: "Default Browser", words: ["browser", "safari", "external"])
        case .readerView: Info("Reader View", "doc.plaintext", on: "Close Reader View", both: "Reader View", short: "Reader", shortOn: "Close Reader", keys: .init("r", .option), words: ["reader", "read", "article"])
        case .readAloud: Info("Read Aloud", "speaker.wave.2.bubble.left", words: ["read aloud", "listen", "voice", "speak", "voorlezen"])
        case .siteLayout: Info("Desktop Website", "desktopcomputer", on: "Mobile Website", "iphone", both: "Desktop / Mobile Website", words: ["desktop", "mobile", "layout"])
        case .zoomIn: Info("Zoom In", "plus.magnifyingglass", keys: .init("+"), words: ["zoom", "larger", "bigger"])
        case .zoomOut: Info("Zoom Out", "minus.magnifyingglass", keys: .init("-"), words: ["zoom", "smaller"])
        case .actualSize: Info("Actual Size", "1.magnifyingglass", keys: .init("0"), words: ["zoom", "100%", "reset zoom"])
        case .siteSettings: Info("Site Settings…", "slider.horizontal.3", short: "Site Settings", words: ["site", "cookies", "permissions", "clear data"])
        case .note: Info("Note for This Page…", "note.text", short: "Note", keys: .init("n", .option), words: ["note", "notitie"])
        case .assistant: Info("Page Assistant", "sparkles", on: "Close Page Assistant", both: "Page Assistant", short: "Assistant", shortOn: "Close Assistant", keys: .init("e"),
                              words: ["summarise", "summarize", "summary", "assistant", "ask", "ai", "samenvatten"])
        case .boostSite: Info("Boost This Site…", "paintbrush.pointed", short: "Boost Site", keys: .init("b", .option), words: ["boost", "css", "customise", "customize", "style"])
        case .zap: Info("Zap Elements", "bolt", on: "Stop Zapping", "bolt.slash", both: "Zap Elements", short: "Zap", keys: .init("z", .option), words: ["zap", "hide", "remove element"])

        case .bookmark: Info("Add Bookmark", "bookmark", on: "Remove Bookmark", "bookmark.slash", both: "Add / Remove Bookmark", short: "Bookmark", shortOn: "Remove", keys: .init("d"), words: ["bookmark", "favourite", "bladwijzer"])
        case .saveForLater: Info("Save for Later", "clock.badge.checkmark", on: "Remove from Later", "clock.badge.xmark", both: "Save for Later", keys: .init("l", .shift),
                                 words: ["later", "read later", "watch later", "save"])
        case .library: Info("Bookmarks & History", "books.vertical", short: "History", keys: .init("y"), words: ["history", "bookmarks", "library", "geschiedenis"])
        case .later: Info("Later", "clock", words: ["later", "show later", "saved", "queue"])
        case .downloads: Info("Downloads", "arrow.down.circle", keys: .init("l", .option), words: ["downloads", "files"])

        case .pictureInPicture: Info("Picture in Picture", "pip.enter", on: "Close Picture in Picture", "pip.exit", both: "Picture in Picture", shortOn: "Close PiP", keys: .init("z", .option, command: false), words: ["pip", "picture", "float"])
        case .audioOnly: Info("Audio Only", "waveform", on: "Show Video", "play.rectangle", both: "Audio Only", words: ["audio", "hide video", "battery"])
        case .loopVideo: Info("Loop Video", "repeat", on: "Stop Looping", both: "Loop Video", keys: .init("l", .option, command: false), words: ["loop", "repeat"])
        case .volumeBoost: Info("Volume Boost", "speaker.plus", words: ["boost", "louder", "volume"])
        case .saveFrame: Info("Save Current Frame", "camera", short: "Save Frame", words: ["screenshot", "frame", "snapshot"])
        case .sleepTimer: Info("Sleep Timer (30 min)", "timer", on: "Cancel Sleep Timer", both: "Sleep Timer", short: "Sleep Timer", shortOn: "Cancel Timer", words: ["sleep", "timer"])
        case .pauseEverything: Info("Pause Everything", "pause.circle", short: "Pause All", keys: .init(".", .option), words: ["pause all", "stop", "silence"])
        case .spotify: Info("Spotify Play / Pause", "music.note", short: "Spotify", keys: .init("p", .option), words: ["spotify", "music"])

        case .splitView: Info("Split View", "rectangle.split.2x1", on: "Close Split View", both: "Split View", shortOn: "Close Split", keys: .init("\\", .shift), words: ["split", "side by side", "two tabs", "naast"])
        case .swapPanes: Info("Swap Split View Panes", "rectangle.2.swap", short: "Swap Panes", words: ["swap", "split"])
        case .newSpace: Info("New Space", "rectangle.stack.badge.plus", keys: .init("n", .control), words: ["space", "new space", "ruimte"])
        case .nextSpace: Info("Next Space", "arrow.right.square", keys: .init("]", .control), words: ["space", "next"])
        case .previousSpace: Info("Previous Space", "arrow.left.square", keys: .init("[", .control), words: ["space", "previous"])
        case .sidebar: Info("Show / Hide Sidebar", "sidebar.left", short: "Sidebar", keys: .init("s"), words: ["sidebar", "vertical"])
        case .settings: Info("Settings…", "gearshape", short: "Settings", keys: .init(","), words: ["settings", "preferences", "options"])
        }
    }

    /// Naam zonder dat de stand bekend is (menubalk, sneltoetslijst).
    var menuTitle: String { info.both ?? info.title }
    var symbol: String { info.symbol }
    var keys: KeyCombo? { info.keys }
    var keywords: [String] { info.words }

    func title(_ c: ActionContext) -> String {
        if self == .volumeBoost { return "Volume Boost (\(Int((c.boost * 100).rounded()))%)" }
        if self == .actualSize { return "Actual Size (\(Int((c.zoom * 100).rounded()))%)" }
        return isOn(c) ? info.on ?? info.title : info.title
    }
    func symbol(_ c: ActionContext) -> String { isOn(c) ? info.onSymbol ?? info.symbol : info.symbol }
    /// Voor tegels: korte naam, zonder "…".
    func shortTitle(_ c: ActionContext) -> String {
        if self == .volumeBoost { return "Boost \(Int((c.boost * 100).rounded()))%" }
        if self == .actualSize { return "\(Int((c.zoom * 100).rounded()))%" }
        let name = isOn(c) ? info.shortOn ?? info.on ?? info.short ?? info.title : info.short ?? info.title
        return name.replacingOccurrences(of: "…", with: "")
    }

    func isOn(_ c: ActionContext) -> Bool {
        switch self {
        case .pinTab: c.pinned
        case .muteTab: c.muted
        case .readerView: c.readerOpen
        case .siteLayout: c.desktopSite
        case .assistant: c.assistantOpen
        case .zap: c.zapping
        case .bookmark: c.bookmarked
        case .saveForLater: c.savedForLater
        case .pictureInPicture: c.inPictureInPicture
        case .audioOnly: c.audioOnly
        case .loopVideo: c.looping
        case .sleepTimer: c.sleepTimerRunning
        case .splitView: c.splitOpen
        default: false
        }
    }

    /// Kan dit toestel de functie, en staat hij aan in de instellingen? Zo niet, dan laat geen enkel menu hem zien.
    func isOffered(_ c: ActionContext) -> Bool {
        switch self {
        case .newWindow: c.device != .phone
        case .sidebar: c.hasSidebar
        case .splitView: c.splitEnabled
        case .swapPanes: c.splitEnabled && c.splitOpen
        case .newSpace: c.spacesEnabled
        case .nextSpace, .previousSpace: c.spacesEnabled && c.spaces > 1
        case .assistant: c.assistantEnabled
        case .boostSite, .zap: c.boostsEnabled
        case .backToPinnedPage: c.leftPinnedPage
        default: true
        }
    }
    /// Kan hij nu iets doen? Een menu maakt hem anders grijs, de zoekbalk laat hem weg.
    func isAvailable(_ c: ActionContext) -> Bool {
        guard isOffered(c) else { return false }
        switch self {
        case .reopenClosedTab: return c.closedTabs > 0
        case .closeOtherTabs, .closeDuplicateTabs, .clearLooseTabs, .tidyTabs, .recentTab: return c.tabs > 1
        case .back: return c.canGoBack
        case .forward: return c.canGoForward
        case .findOnPage, .copyScreenshot, .savePDF, .print, .readerView, .readAloud, .siteLayout, .zoomIn, .zoomOut, .actualSize, .assistant, .pictureInPicture, .audioOnly, .loopVideo, .volumeBoost, .saveFrame:
            return c.hasPage
        case .bookmark, .saveForLater, .share, .copyLink, .copyMarkdown, .openInBrowser, .note: return c.hasAddress
        case .boostSite: return c.canBoost
        case .zap: return c.canBoost && c.hasPage
        default: return true
        }
    }

    // MARK: Waar staat wat

    /// Een kopje met functies. Het iPhone-menu en het ⋯-menu op de Mac en iPad gebruiken dezelfde kopjes in dezelfde volgorde.
    struct Group: Identifiable, Equatable {
        let title: String, actions: [BrowserAction]
        var id: String { title }
    }
    /// Bovenaan het menu, meteen bij de hand.
    static let quick: [BrowserAction] = [.share, .bookmark, .findOnPage, .settings]
    static let page = Group(title: "Page", actions: [.readerView, .readAloud, .saveForLater, .siteLayout, .siteSettings, .note, .assistant, .boostSite, .zap,
                                                     .copyLink, .copyMarkdown, .copyScreenshot, .savePDF, .print, .openInBrowser])
    static let media = Group(title: "Media", actions: [.pictureInPicture, .audioOnly, .loopVideo, .volumeBoost, .saveFrame, .sleepTimer])
    static let tab = Group(title: "Tab", actions: [.newTab, .newPrivateTab, .duplicateTab, .renameTab, .pinTab, .muteTab, .backToPinnedPage, .closeTab])
    static let allTabs = Group(title: "All Tabs", actions: [.showAllTabs, .reopenClosedTab, .tidyTabs, .closeDuplicateTabs, .closeOtherTabs, .sleepIdleTabs, .taskManager, .pauseEverything,
                                                            .splitView, .swapPanes, .newSpace])
    static let app = Group(title: "JoeToep", actions: [.library, .later, .downloads, .reload, .forceRefresh])
    static let groups = [page, media, tab, allTabs, app]

    /// Wat de zoekbalk kent: alles, behalve wat daar zinloos is (het adres openen doe je er al).
    static let commands = allCases.filter { ![.openAddress, .share].contains($0) }
}

/// Wat een menu moet weten om de juiste naam te tonen en om te weten of een functie nu iets kan.
struct ActionContext: Equatable {
    enum Device { case mac, pad, phone }
    var device = Device.mac
    var hasPage = true, hasAddress = true, hasMedia = false, canBoost = true
    var canGoBack = false, canGoForward = false
    var tabs = 1, closedTabs = 0, spaces = 1
    var pinned = false, leftPinnedPage = false, muted = false
    var readerOpen = false, desktopSite = false, assistantOpen = false, zapping = false, bookmarked = false, savedForLater = false
    var inPictureInPicture = false, audioOnly = false, looping = false, sleepTimerRunning = false
    var boost = 1.0, zoom = 1.0
    var splitOpen = false, hasSidebar = true
    var splitEnabled = true, spacesEnabled = true, assistantEnabled = true, boostsEnabled = true
}

/// Een sneltoets, los van SwiftUI. De menubalk, de iPad-sneltoetsen en de lijst in de instellingen gebruiken dezelfde.
struct KeyCombo: Hashable {
    enum Key: Hashable { case char(Character), tab, escape }
    struct Modifiers: OptionSet, Hashable {
        let rawValue: Int
        static let command = Modifiers(rawValue: 1), shift = Modifiers(rawValue: 2), option = Modifiers(rawValue: 4), control = Modifiers(rawValue: 8)
    }
    let key: Key, modifiers: Modifiers
    /// ⌘ hoort er bijna altijd bij; `command: false` voor de uitzonderingen.
    init(_ key: Character, _ extra: Modifiers = [], command: Bool = true) { self.init(.char(key), extra, command: command) }
    init(_ key: Key, _ extra: Modifiers = [], command: Bool = true) { self.key = key; modifiers = command ? extra.union(.command) : extra }

    /// Zoals macOS het schrijft: ⌃⌥⇧⌘ en dan de toets.
    var label: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        switch key { case .char(let c): return s + String(c).uppercased(); case .tab: return s + "⇥"; case .escape: return s + "⎋" }
    }
}
