#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import JoeToep

/// V34.4 — De gedeelde functielijst in de echte app: de menubalk, de zoekbalk, het ⋯-menu, de snelle acties, en elke functie
/// één keer echt uitgevoerd op een echte pagina.
/// Niet uitgevoerd, omdat ze buiten de app iets doen terwijl jij aan het werk bent: afdrukken, PDF bewaren (venster van macOS),
/// openen in je standaardbrowser, Spotify en "Pause Everything".
final class V344MacTests: V342MacCase {
    private var board: [NSPasteboardItem] = []
    override func setUp() async throws {
        try await super.setUp()
        // Jouw klembord komt na elke test precies zo terug.
        board = (NSPasteboard.general.pasteboardItems ?? []).map { old in let n = NSPasteboardItem(); for t in old.types { if let d = old.data(forType: t) { n.setData(d, forType: t) } }; return n }
    }
    override func tearDown() async throws {
        NSPasteboard.general.clearContents(); if !board.isEmpty { NSPasteboard.general.writeObjects(board) }
        try await super.tearDown()
    }
    private var desk: BrowserWorkspace?
    /// Een werkruimte met één echte, geladen pagina.
    private func loaded(_ body: String = "") async throws -> BrowserWorkspace {
        let server = try MacPages(); addTeardownBlock { server.stop() }
        let ws = workspace(); desk = ws; ws.addTab(url: server.url("/een")); await open(ws.selected, server.url("/een"))
        await until(10, "pagina vastgelegd") { ws.selected.session.hasPage }
        ws.selected.session.showsNewTabPage = false
        if !body.isEmpty { _ = await js(ws.selected.session, "document.body.innerHTML=`\(body)`;1") }
        addTeardownBlock { @MainActor in ws.tabs.forEach { $0.session.closeTab() } }
        return ws
    }
    private func title(_ a: BrowserAction, _ ws: BrowserWorkspace) -> String { a.title(ActionContext(ws)) }
    private func can(_ a: BrowserAction, _ ws: BrowserWorkspace) -> Bool { a.isAvailable(ActionContext(ws)) }

    // MARK: Menubalk

    private func menuItems() -> [NSMenuItem] {
        func flat(_ m: NSMenu) -> [NSMenuItem] { m.items.flatMap { [$0] + ($0.submenu.map(flat) ?? []) } }
        return NSApp.mainMenu.map(flat) ?? []
    }
    private func combo(_ i: NSMenuItem) -> String {
        guard let c = i.keyEquivalent.first else { return "" }
        let m = i.keyEquivalentModifierMask, upper = i.keyEquivalent != i.keyEquivalent.lowercased()
        let key = c == "\u{1b}" ? "⎋" : c == "\t" || c == "\u{19}" ? "⇥" : String(c).uppercased()
        return (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) || upper ? "⇧" : "") + (m.contains(.command) ? "⌘" : "") + key
    }
    /// Alles wat de Mac kan staat in de menubalk, met de naam en de toets uit de lijst.
    func testTheMenuBarFollowsTheList() async throws {
        await until(20, "menubalk") { self.menuItems().contains { $0.title == BrowserAction.sleepIdleTabs.menuTitle } }
        let items = menuItems()
        // Met reden niet in de menubalk: knoppen in de balk of het tabmenu, en Spotify heeft daar een eigen menu.
        let elsewhere: Set<BrowserAction> = [.backToPinnedPage, .newGroup, .clearLooseTabs, .home, .share, .openInBrowser, .siteLayout, .swapPanes, .spotify]
        for a in BrowserAction.allCases where !elsewhere.contains(a) {
            let found = items.filter { $0.title == a.menuTitle }
            XCTAssertFalse(found.isEmpty, "\(a.menuTitle) staat niet in de menubalk")
            if let keys = a.keys, a != .openAddress { XCTAssertTrue(found.contains { combo($0) == keys.label }, "\(a.menuTitle): \(found.map(combo)) in plaats van \(keys.label)") }
        }
    }
    func testNoShortcutIsUsedTwiceInTheMenuBar() async {
        await until(20, "menubalk") { self.menuItems().contains { $0.title == BrowserAction.sleepIdleTabs.menuTitle } }
        let used = Dictionary(grouping: menuItems().filter { !$0.isHidden && !$0.keyEquivalent.isEmpty && !$0.isAlternate }, by: combo)
        for (keys, items) in used { XCTAssertEqual(Set(items.map(\.title)).count, 1, "\(keys): \(items.map(\.title))") }
    }

    // MARK: Stand van de tab

    func testTheContextKnowsAnEmptyTab() {
        let ws = workspace(), c = ActionContext(ws)
        XCTAssertEqual(c.device, .mac); XCTAssertFalse(c.hasPage); XCTAssertEqual(c.tabs, ws.visibleTabs.count)
        for a: BrowserAction in [.findOnPage, .readerView, .print, .zoomIn, .pictureInPicture] { XCTAssertFalse(a.isAvailable(c), a.rawValue) }
    }
    func testAPageThatCouldNotLoadCanBeBookmarkedAndSaved() async {
        let ws = workspace(); ws.addTab(url: url("/weg")); let s = ws.selected.session; s.restoredURL = url("/weg"); s.showsNewTabPage = false
        XCTAssertFalse(s.hasPage)
        let library = BrowserLibrary.shared, was = library.isBookmarked(url("/weg")), later = library.isSavedForLater(url("/weg"))
        XCTAssertFalse(was || later)
        BrowserAction.bookmark.run(ws); XCTAssertTrue(library.isBookmarked(url("/weg"))); XCTAssertEqual(title(.bookmark, ws), "Remove Bookmark")
        BrowserAction.bookmark.run(ws); XCTAssertFalse(library.isBookmarked(url("/weg")))
        BrowserAction.saveForLater.run(ws); XCTAssertTrue(library.isSavedForLater(url("/weg"))); XCTAssertEqual(title(.saveForLater, ws), "Remove from Later")
        BrowserAction.saveForLater.run(ws); XCTAssertFalse(library.isSavedForLater(url("/weg"))); XCTAssertEqual(title(.saveForLater, ws), "Save for Later")
    }
    func testRemovingFromLaterCanBeUndone() async throws {
        let ws = try await loaded(), s = ws.selected.session, address = s.currentURL
        BrowserAction.saveForLater.run(ws); BrowserAction.saveForLater.run(ws); XCTAssertFalse(BrowserLibrary.shared.isSavedForLater(address))
        XCTAssertEqual(s.notice?.action, "Undo"); s.notice?.perform?(); XCTAssertTrue(BrowserLibrary.shared.isSavedForLater(address))
        BrowserLibrary.shared.removeLater(address)
    }

    // MARK: Elke functie doet iets

    func testTabFunctions() async throws {
        let ws = try await loaded(), first = ws.selected
        BrowserAction.pinTab.run(ws); XCTAssertTrue(first.pinned); XCTAssertEqual(title(.pinTab, ws), "Unpin Tab"); BrowserAction.pinTab.run(ws); XCTAssertFalse(first.pinned)
        BrowserAction.muteTab.run(ws); XCTAssertTrue(first.session.isTabMuted); XCTAssertEqual(title(.muteTab, ws), "Unmute Tab"); BrowserAction.muteTab.run(ws); XCTAssertFalse(first.session.isTabMuted)
        BrowserAction.renameTab.run(ws); XCTAssertEqual(ws.panel, .rename(first.id)); ws.panel = nil
        var n = ws.tabs.count
        BrowserAction.duplicateTab.run(ws); XCTAssertEqual(ws.tabs.count, n + 1); XCTAssertNotEqual(ws.selectedID, first.id); n += 1; ws.select(first)
        XCTAssertTrue(can(.closeDuplicateTabs, ws)); BrowserAction.closeDuplicateTabs.run(ws); await until(5, "dubbele dicht") { ws.tabs.count == n - 1 }
        BrowserAction.newPrivateTab.run(ws); XCTAssertTrue(ws.selected.isPrivate); BrowserAction.closeTab.run(ws); XCTAssertFalse(ws.tabs.contains(where: \.isPrivate))
        ws.select(first); BrowserAction.recentTab.run(ws); XCTAssertNotEqual(ws.selectedID, first.id); ws.select(first)
        BrowserAction.newGroup.run(ws); XCTAssertNotNil(first.groupID); ws.setGroup(first, to: nil)
        BrowserAction.closeOtherTabs.run(ws); await until(5, "andere dicht") { ws.tabs.count == 1 }; XCTAssertFalse(can(.closeOtherTabs, ws))
        XCTAssertTrue(can(.reopenClosedTab, ws)); BrowserAction.reopenClosedTab.run(ws); XCTAssertEqual(ws.tabs.count, 2)
        ws.select(first); BrowserAction.clearLooseTabs.run(ws); await until(5, "losse dicht") { ws.tabs.count == 1 }
        BrowserAction.newTab.run(ws); XCTAssertTrue(ws.tabs.count == 2 || ws.showCommandBar, "een nieuwe tab, of de zoekbalk ervoor"); ws.showCommandBar = false
        BrowserAction.taskManager.run(ws); XCTAssertEqual(ws.panel, .tasks); ws.panel = nil
    }
    func testPinnedPageFunction() async throws {
        let ws = try await loaded(), tab = ws.selected
        XCTAssertFalse(BrowserAction.backToPinnedPage.isOffered(ActionContext(ws)))
        BrowserAction.pinTab.run(ws); let home = tab.session.currentURL!
        tab.session.load(home.deletingLastPathComponent().appendingPathComponent("twee")); await until(15, "andere pagina") { tab.session.currentURL?.path == "/twee" && !tab.session.isLoading }
        XCTAssertTrue(can(.backToPinnedPage, ws)); BrowserAction.backToPinnedPage.run(ws); await until(15, "terug") { tab.session.currentURL?.path == "/een" }
        XCTAssertFalse(can(.backToPinnedPage, ws))
    }
    func testPageFunctions() async throws {
        let text = String(repeating: "<p>" + String(repeating: "Een gewone zin in een lang verhaal, met een komma. ", count: 8) + "</p>", count: 8)
        let ws = try await loaded("<article><h1>Een verhaal</h1>\(text)</article>"), s = ws.selected.session
        // Zoom
        BrowserAction.zoomIn.run(ws); XCTAssertEqual(title(.actualSize, ws), "Actual Size (110%)"); BrowserAction.zoomOut.run(ws); BrowserAction.zoomOut.run(ws); XCTAssertEqual(title(.actualSize, ws), "Actual Size (90%)")
        BrowserAction.actualSize.run(ws); XCTAssertEqual(title(.actualSize, ws), "Actual Size (100%)")
        // Lezen
        BrowserAction.readerView.run(ws); await until(15, "leesweergave") { s.isReaderActive }; XCTAssertEqual(title(.readerView, ws), "Close Reader View")
        BrowserAction.readerView.run(ws); await until(15, "leesweergave dicht") { !s.isReaderActive }
        // Panelen
        BrowserAction.note.run(ws); XCTAssertEqual(ws.panel, .note); BrowserAction.siteSettings.run(ws); XCTAssertEqual(ws.panel, .site); ws.panel = nil
        BrowserAction.boostSite.run(ws); XCTAssertEqual(ws.showBoostEditor, s.boostSite != nil); ws.showBoostEditor = false
        BrowserAction.assistant.run(ws); XCTAssertTrue(ws.showAssistant); XCTAssertEqual(title(.assistant, ws), "Close Page Assistant"); BrowserAction.assistant.run(ws); XCTAssertFalse(ws.showAssistant)
        BrowserAction.zap.run(ws); await until(5, "zap") { s.isZapping }; XCTAssertEqual(title(.zap, ws), "Stop Zapping"); BrowserAction.zap.run(ws); XCTAssertFalse(s.isZapping)
        let asked = ws.findRequests; BrowserAction.findOnPage.run(ws); XCTAssertEqual(ws.findRequests, asked + 1)
        BrowserAction.openAddress.run(ws); XCTAssertTrue(ws.showCommandBar); ws.showCommandBar = false
        BrowserAction.siteLayout.run(ws); let first = s.effectivePresentation; await until(15, "geladen") { !s.isLoading }; BrowserAction.siteLayout.run(ws); XCTAssertNotEqual(s.effectivePresentation, first)
    }
    func testCopyFunctionsReallyCopy() async throws {
        let ws = try await loaded(), s = ws.selected.session, address = try XCTUnwrap(s.currentURL)
        NSPasteboard.general.clearContents(); BrowserAction.copyLink.run(ws)
        XCTAssertTrue((NSPasteboard.general.string(forType: .string) ?? "").contains(address.path)); XCTAssertEqual(s.notice?.title, "Link copied")
        NSPasteboard.general.clearContents(); BrowserAction.copyMarkdown.run(ws)
        let text = NSPasteboard.general.string(forType: .string) ?? ""; XCTAssertTrue(text.hasPrefix("[") && text.contains("](") && text.hasSuffix(")"), text)
        NSPasteboard.general.clearContents(); BrowserAction.copyScreenshot.run(ws)
        await until(15, "schermafdruk") { NSPasteboard.general.canReadObject(forClasses: [NSImage.self]) }
    }
    func testHistoryFunctions() async throws {
        let ws = try await loaded(), s = ws.selected.session, home = s.currentURL!
        XCTAssertFalse(can(.back, ws))
        s.load(home.deletingLastPathComponent().appendingPathComponent("twee")); await until(15, "twee") { s.currentURL?.path == "/twee" && s.canGoBack }
        BrowserAction.back.run(ws); await until(15, "terug") { s.currentURL?.path == "/een" && s.canGoForward }
        BrowserAction.forward.run(ws); await until(15, "vooruit") { s.currentURL?.path == "/twee" && !s.isLoading }
        for a: BrowserAction in [.reload, .forceRefresh] {
            _ = await js(s, "window.oud=1"); a.run(ws); await until(20, a.rawValue) { await self.js(s, "document.readyState==='complete'&&window.oud===undefined") as? Bool == true }
        }
    }
    func testMediaFunctions() async throws {
        let ws = try await loaded("<video id=v></video>"), s = ws.selected.session
        BrowserAction.audioOnly.run(ws); XCTAssertEqual(title(.audioOnly, ws), "Show Video"); BrowserAction.audioOnly.run(ws); XCTAssertEqual(title(.audioOnly, ws), "Audio Only")
        BrowserAction.loopVideo.run(ws); XCTAssertEqual(title(.loopVideo, ws), "Stop Looping"); BrowserAction.loopVideo.run(ws); XCTAssertEqual(title(.loopVideo, ws), "Loop Video")
        for n in ["150", "200", "250", "300", "100"] { BrowserAction.volumeBoost.run(ws); XCTAssertEqual(title(.volumeBoost, ws), "Volume Boost (\(n)%)") }
        let running = SpotifyCoordinator.shared.sleepEnds
        try XCTSkipIf(running != nil, "er loopt al een slaaptimer")
        BrowserAction.sleepTimer.run(ws); XCTAssertEqual(title(.sleepTimer, ws), "Cancel Sleep Timer")
        XCTAssertEqual(SpotifyCoordinator.shared.sleepEnds!.timeIntervalSinceNow, 1_800, accuracy: 5)
        BrowserAction.sleepTimer.run(ws); XCTAssertNil(SpotifyCoordinator.shared.sleepEnds); XCTAssertEqual(s.notice?.title, "Sleep timer cancelled")
    }
    /// Op een gewone site verschijnt het kopje Media zodra er iets met geluid speelt, en is het weg op de volgende pagina.
    func testMediaHeadingAppearsOnAnySite() async throws {
        let ws = try await loaded(), s = ws.selected.session
        XCTAssertFalse(ActionContext(ws).hasMedia)
        _ = await js(s, "{const a=document.createElement('audio');document.body.append(a);a.muted=true;Object.defineProperty(a,'paused',{value:false});a.dispatchEvent(new Event('playing'));1}")
        try await Task.sleep(for: .milliseconds(400)); XCTAssertFalse(s.siteMedia, "een pagina kan dit niet namaken vanuit zijn eigen wereld")
        let film = Bundle(for: Self.self).url(forResource: "StilleFilmV3431", withExtension: "mp4").flatMap { try? Data(contentsOf: $0) } ?? Data()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 4, height: 4), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.ignoresMouseEvents = true; window.level = .statusBar; window.isExcludedFromWindowsMenu = true
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 4, height: 4)); window.contentView?.addSubview(s.webView); window.orderFrontRegardless(); defer { window.contentView = nil; window.close() }
        _ = await js(s, "document.body.innerHTML='<video id=v loop></video>';v.src=URL.createObjectURL(new Blob([Uint8Array.from(atob('\(film.base64EncodedString())'),c=>c.charCodeAt(0))],{type:'video/mp4'}));v.play().catch(()=>{});1")
        await until(45, "de film speelt en het menu weet het") { ActionContext(ws).hasMedia }
        s.load(s.currentURL!.deletingLastPathComponent().appendingPathComponent("twee")); await until(20, "andere pagina") { s.currentURL?.path == "/twee" && !s.isLoading }
        XCTAssertFalse(ActionContext(ws).hasMedia)
    }
    func testLayoutFunctions() async throws {
        let ws = try await loaded()
        BrowserAction.splitView.run(ws); XCTAssertNotNil(ws.split); XCTAssertEqual(title(.splitView, ws), "Close Split View")
        let sides = ws.split!; XCTAssertTrue(can(.swapPanes, ws)); BrowserAction.swapPanes.run(ws); XCTAssertNotEqual(ws.split, sides)
        BrowserAction.splitView.run(ws); XCTAssertNil(ws.split); XCTAssertFalse(can(.swapPanes, ws))
        let old = ws.activeSpaceID; XCTAssertFalse(can(.nextSpace, ws)); BrowserAction.newSpace.run(ws); let new = ws.activeSpaceID; XCTAssertNotEqual(new, old)
        BrowserAction.previousSpace.run(ws); XCTAssertEqual(ws.activeSpaceID, old); BrowserAction.nextSpace.run(ws); XCTAssertEqual(ws.activeSpaceID, new)
        BrowserAction.showAllTabs.run(ws); XCTAssertNotNil(ws.switcher); BrowserAction.showAllTabs.run(ws); XCTAssertNil(ws.switcher)
        BrowserAction.downloads.run(ws); XCTAssertTrue(ws.showDownloads); ws.showDownloads = false
    }
    /// Instellingen, bibliotheek, zijbalk en een nieuw venster gaan via een bericht; dat moet bij het juiste venster aankomen.
    func testWindowFunctionsReachTheRightWindow() async throws {
        let ws = workspace(); var heard: [(Notification.Name, AnyObject?)] = []; var tokens: [NSObjectProtocol] = []
        for name in [Notification.Name.joeToepOpenSettings, .joeToepShowLibrary, .joeToepToggleSidebar] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { heard.append(($0.name, $0.object as AnyObject?)) })
        }
        defer { tokens.forEach(NotificationCenter.default.removeObserver) }
        BrowserAction.settings.run(ws); XCTAssertTrue(heard.last?.0 == .joeToepOpenSettings && heard.last?.1 === ws.selected.session)
        BrowserAction.library.run(ws); XCTAssertTrue(heard.last?.0 == .joeToepShowLibrary && heard.last?.1 === ws); XCTAssertFalse(ws.libraryOpensLater)
        BrowserAction.later.run(ws); XCTAssertTrue(heard.last?.1 === ws); XCTAssertTrue(ws.libraryOpensLater)
        BrowserAction.settings.run(ws); XCTAssertEqual(heard.count, 4)
        XCTAssertTrue(BrowserWorkspace.owner(of: ws.selected.session) === ws)
    }
    func testWhatIsOffDoesNothing() async throws {
        let ws = try await loaded()
        setting([V26Prefs.Key.splitEnabled: false, V26Prefs.Key.spacesEnabled: false, V26Prefs.Key.assistantEnabled: false, V26Prefs.Key.boostsEnabled: false])
        let spaces = ws.spaces.count
        for a: BrowserAction in [.splitView, .newSpace, .assistant, .boostSite, .zap] { a.run(ws) }
        XCTAssertNil(ws.split); XCTAssertEqual(ws.spaces.count, spaces); XCTAssertFalse(ws.showAssistant || ws.showBoostEditor || ws.selected.session.isZapping)
    }

    // MARK: Instellingen

    /// Zoeken in de instellingen vindt op elk apparaat alleen wat daar ook staat.
    func testSettingsSearchFindsOnlyWhatThisDeviceHas() {
        func found(_ d: ActionContext.Device) -> Set<String> { Set("abcdefghijklmnopqrstuvwxyz0123456789".flatMap { SettingHelp.search(String($0), advanced: true, device: d).map(\.title) }) }
        let mac = found(.mac), pad = found(.pad), phone = found(.phone)
        XCTAssertEqual(mac.intersection(SettingDevices.onlyTouch.union(SettingDevices.onlyPhone)), []); XCTAssertEqual(pad.intersection(SettingDevices.onlyMac.union(SettingDevices.onlyPhone)), [])
        XCTAssertEqual(phone.intersection(SettingDevices.onlyMac.union(SettingDevices.notPhone)), [])
        // Al het andere is overal te vinden.
        let special = SettingDevices.onlyMac.union(SettingDevices.onlyTouch).union(SettingDevices.onlyPhone).union(SettingDevices.notPhone)
        XCTAssertEqual(mac.subtracting(special), pad.subtracting(special)); XCTAssertEqual(mac.subtracting(special), phone.subtracting(special))
        XCTAssertEqual(special.subtracting(mac.union(pad).union(phone)), [], "bestaat niet in de instellingen")
        XCTAssertGreaterThan(phone.count, 120)
        XCTAssertEqual(Set(SettingDevices.phoneTexts.keys).subtracting(phone), [], "uitleg voor een instelling die er niet is")
    }

    // MARK: Zoekbalk, ⋯-menu en snelle acties

    func testThePaletteOffersExactlyWhatWorksNow() async throws {
        let empty = workspace(), names = Set(PaletteCommand.all(in: empty).map(\.title))
        for a: BrowserAction in [.reopenClosedTab, .closeOtherTabs, .back, .print, .findOnPage, .backToPinnedPage, .swapPanes] { XCTAssertFalse(names.contains(a.title(ActionContext(empty))), "\(a.rawValue) kan hier niets") }
        let ws = try await loaded(), all = PaletteCommand.all(in: ws), context = ActionContext(ws)
        for a in BrowserAction.commands { XCTAssertEqual(all.contains { $0.title == a.title(context) }, a.isAvailable(context), a.rawValue) }
        XCTAssertEqual(Set(all.map(\.title)).count, all.count)
        for c in all { XCTAssertNotNil(NSImage(systemSymbolName: c.symbol, accessibilityDescription: nil), "\(c.title): \(c.symbol)"); XCTAssertFalse(c.keywords.isEmpty, c.title) }
    }
    func testEveryQuickActionHasItsFunction() {
        XCTAssertEqual(Set(OverlayAction.allCases.map(\.action)).count, OverlayAction.allCases.count, "twee tegels doen hetzelfde")
        XCTAssertFalse(OverlayAction.allCases.map(\.action).contains(.share))
        // De opgeslagen indeling blijft geldig: deze namen staan in jouw instellingen.
        for raw in ["pip", "audioOnly", "loop", "boost", "frame", "privateTab", "reopen", "sidebar", "pauseAll", "sleep", "copyLink", "reload", "settings", "mute", "reader", "split", "assistant", "downloads"] {
            XCTAssertNotNil(OverlayAction(rawValue: raw), raw)
        }
    }
    func testEveryShortcutInTheListIsARealKey() {
        for a in BrowserAction.allCases { if let k = a.keys {
            let s = k.shortcut; XCTAssertEqual(s.modifiers.contains(.command), k.modifiers.contains(.command)); XCTAssertEqual(s.modifiers.contains(.option), k.modifiers.contains(.option))
            XCTAssertEqual(s.modifiers.contains(.shift), k.modifiers.contains(.shift)); XCTAssertEqual(s.modifiers.contains(.control), k.modifiers.contains(.control))
        } }
    }
    /// Een klik in een ander venster maakt dat het actieve venster: de menubalk werkt dan daar.
    func testTheWindowYouClickIsTheActiveOne() async throws {
        let a = workspace(), b = workspace(); BrowserWorkspace.active = a
        let probe = NSHostingView(rootView: Color.clear.background(WindowCloseObserver(onKey: { BrowserWorkspace.active = b }) {}))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.contentView = probe; window.orderBack(nil); defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(200)); XCTAssertTrue(BrowserWorkspace.active === a)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window); await until(3, "actief venster") { BrowserWorkspace.active === b }
    }
}
#endif
