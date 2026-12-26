import Foundation
import XCTest
@testable import JoeToep

/// V34.4 — De gedeelde functielijst: elke functie heeft één naam, één symbool en één sneltoets, en elk toestel biedt hetzelfde aan.
/// Alleen Foundation; draait ook op Linux.
final class V344LogicTests: XCTestCase {
    private typealias A = BrowserAction
    /// Alles aan: elke functie heeft dan zijn "aan"-naam.
    private var everything: ActionContext {
        var c = ActionContext()
        c.hasMedia = true; c.canGoBack = true; c.canGoForward = true; c.tabs = 5; c.closedTabs = 2; c.spaces = 3
        c.pinned = true; c.leftPinnedPage = true; c.muted = true; c.readerOpen = true; c.desktopSite = true; c.assistantOpen = true; c.zapping = true
        c.bookmarked = true; c.savedForLater = true; c.inPictureInPicture = true; c.audioOnly = true; c.looping = true; c.sleepTimerRunning = true; c.splitOpen = true
        return c
    }
    private func names(_ a: A) -> [String] { [a.title(ActionContext()), a.title(everything), a.menuTitle] }
    private func words(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "%" }.map(String.init) }

    // MARK: Namen

    func testNoTwoFunctionsShareAName() {
        var owner: [String: A] = [:]
        for a in A.allCases { for n in Set(names(a).map { $0.lowercased().replacingOccurrences(of: "…", with: "") }) {
            XCTAssertNil(owner[n], "\(n) is van \(owner[n]?.rawValue ?? "") en van \(a.rawValue)"); owner[n] = a
        } }
    }
    func testNamesAreWrittenTheSameWay() {
        let small: Set<String> = ["for", "with", "from", "to", "by", "in", "on", "as", "of", "min"]
        for a in A.allCases { for n in Set(names(a)) {
            XCTAssertEqual(n, n.trimmingCharacters(in: .whitespaces)); XCTAssertFalse(n.isEmpty)
            XCTAssertFalse(n.contains("..."), "\(n): één teken …, geen drie punten")
            if n.contains("…") { XCTAssertTrue(n.hasSuffix("…"), n) }
            for (i, w) in n.split(whereSeparator: { " /()&…".contains($0) }).enumerated() where w.first!.isLetter && (i == 0 || !small.contains(String(w))) {
                XCTAssertTrue(w.first!.isUppercase, "\(n): elk woord met een hoofdletter")
            }
        } }
    }
    /// "…" betekent: er komt eerst nog een vraag of paneel. Dat is per functie zo, dus ook in elke stand.
    func testEllipsisDoesNotDependOnTheState() {
        for a in A.allCases { XCTAssertEqual(Set(names(a).map { $0.hasSuffix("…") }).count, 1, a.rawValue) }
    }
    func testShortNamesComeFromTheFullName() {
        for a in A.allCases { for c in [ActionContext(), everything] {
            let short = a.shortTitle(c)
            XCTAssertFalse(short.contains("…"), short); XCTAssertLessThanOrEqual(short.count, 22, "\(short) past niet op een tegel")
            let known = Set((names(a) + a.keywords).flatMap(words))
            for w in words(short) { XCTAssertTrue(known.contains { $0.hasPrefix(w.prefix(4)) || w.hasPrefix($0.prefix(4)) }, "“\(short)” hoort bij “\(a.title(c))”, maar “\(w)” komt daar niet in voor") }
        } }
    }
    func testNumbersInNamesFollowTheState() {
        var c = ActionContext(); c.boost = 1.5; c.zoom = 1.1
        XCTAssertEqual(A.volumeBoost.title(c), "Volume Boost (150%)"); XCTAssertEqual(A.volumeBoost.shortTitle(c), "Boost 150%")
        XCTAssertEqual(A.actualSize.title(c), "Actual Size (110%)"); XCTAssertEqual(A.actualSize.shortTitle(c), "110%")
        XCTAssertEqual(A.actualSize.menuTitle, "Actual Size")
    }
    func testANameChangesWithItsState() {
        let toggles: [(A, String, String)] = [(.pinTab, "Pin Tab", "Unpin Tab"), (.muteTab, "Mute Tab", "Unmute Tab"), (.readerView, "Reader View", "Close Reader View"),
            (.siteLayout, "Desktop Website", "Mobile Website"), (.assistant, "Page Assistant", "Close Page Assistant"), (.zap, "Zap Elements", "Stop Zapping"), (.bookmark, "Add Bookmark", "Remove Bookmark"),
            (.saveForLater, "Save for Later", "Remove from Later"), (.pictureInPicture, "Picture in Picture", "Close Picture in Picture"), (.audioOnly, "Audio Only", "Show Video"),
            (.loopVideo, "Loop Video", "Stop Looping"), (.sleepTimer, "Sleep Timer (30 min)", "Cancel Sleep Timer"), (.splitView, "Split View", "Close Split View")]
        for (a, off, on) in toggles { XCTAssertEqual(a.title(ActionContext()), off); XCTAssertEqual(a.title(everything), on); XCTAssertTrue(a.isOn(everything)); XCTAssertFalse(a.isOn(ActionContext())) }
        XCTAssertEqual(Set(A.allCases.filter { $0.isOn(everything) }), Set(toggles.map(\.0)), "een nieuwe schakelaar hoort ook hier")
    }

    // MARK: Symbolen en toetsen

    func testNoTwoFunctionsShareASymbol() {
        var owner: [String: A] = [:]
        for a in A.allCases { for s in Set([a.symbol(ActionContext()), a.symbol(everything)]) {
            XCTAssertNil(owner[s], "\(s) staat bij \(owner[s]?.rawValue ?? "") en bij \(a.rawValue)"); owner[s] = a
        } }
    }
    func testNoTwoFunctionsShareAShortcut() {
        let keys = A.allCases.compactMap(\.keys)
        XCTAssertEqual(Set(keys).count, keys.count, "dubbel: \(Dictionary(grouping: keys, by: { $0 }).filter { $0.value.count > 1 }.keys.map(\.label))")
        // Van macOS zelf: afsluiten, verbergen, minimaliseren, Spotlight, wisselen van app en de schermafdruk.
        let system: [KeyCombo] = [.init("q"), .init("h"), .init("m"), .init(" "), .init(.tab), .init("3", .shift), .init("4", .shift), .init("5", .shift), .init("h", .option), .init("c"), .init("v"), .init("x"), .init("a"), .init("z")]
        for k in system { XCTAssertFalse(keys.contains(k), "\(k.label) is van macOS") }
    }
    func testShortcutsAreWrittenLikeMacOS() {
        XCTAssertEqual(KeyCombo("t").label, "⌘T"); XCTAssertEqual(KeyCombo("c", [.option, .shift]).label, "⌥⇧⌘C"); XCTAssertEqual(KeyCombo("m", .control, command: false).label, "⌃M")
        XCTAssertEqual(KeyCombo(.escape, .shift, command: false).label, "⇧⎋"); XCTAssertEqual(KeyCombo(.tab, .option, command: false).label, "⌥⇥")
        XCTAssertEqual(KeyCombo("x", [.control, .option, .shift]).label, "⌃⌥⇧⌘X")
    }

    // MARK: Elk toestel hetzelfde

    /// Het menu van de iPhone en dat van de Mac: dezelfde functies, op de uitzonderingen na die op een iPhone niet kunnen.
    func testPhoneAndMacOfferTheSame() {
        var mac = everything, pad = everything, phone = everything
        mac.device = .mac; pad.device = .pad; phone.device = .phone; phone.splitEnabled = false; phone.hasSidebar = false
        func offered(_ c: ActionContext) -> Set<A> { Set(A.allCases.filter { $0.isOffered(c) }) }
        XCTAssertEqual(offered(mac), Set(A.allCases)); XCTAssertEqual(offered(pad), offered(mac))
        XCTAssertEqual(offered(mac).subtracting(offered(phone)), [.newWindow, .splitView, .swapPanes, .sidebar])
    }
    func testEveryFunctionIsReachable() {
        let listed = A.groups.flatMap(\.actions)
        XCTAssertEqual(Set(listed).count, listed.count, "twee keer in het menu")
        // Niet in het menu, met reden: knoppen in de balk, alleen in de zoekbalk, of met een eigen regel (zoom).
        let elsewhere: Set<A> = [.newWindow, .newGroup, .clearLooseTabs, .recentTab, .home, .back, .forward, .openAddress, .zoomIn, .zoomOut, .actualSize, .spotify, .nextSpace, .previousSpace, .sidebar]
        XCTAssertEqual(Set(A.allCases).subtracting(listed).subtracting(A.quick), elsewhere)
        XCTAssertEqual(Set(A.allCases).subtracting(A.commands), [.openAddress, .share], "al het andere hoort in de zoekbalk te staan")
    }
    func testEveryFunctionCanBeFound() {
        for a in A.commands {
            XCTAssertFalse(a.keywords.isEmpty, a.rawValue); XCTAssertEqual(Set(a.keywords).count, a.keywords.count, a.rawValue)
            for k in a.keywords { XCTAssertEqual(k, k.lowercased(), "\(a.rawValue): zoeken gebeurt in kleine letters") }
        }
        // Wat mensen echt typen.
        let typed: [String: A] = ["incognito": .newPrivateTab, "pip": .pictureInPicture, "pdf": .savePDF, "print": .print, "find": .findOnPage, "history": .library, "summary": .assistant, "mute": .muteTab,
                                  "refresh": .reload, "listen": .readAloud, "url": .copyLink, "undo": .reopenClosedTab, "memory": .taskManager, "opruimen": .tidyTabs, "samenvatten": .assistant, "voorlezen": .readAloud]
        for (word, a) in typed { XCTAssertTrue(a.keywords.contains { $0.hasPrefix(word) }, "\(word) hoort \(a.rawValue) te vinden") }
    }

    // MARK: Wanneer kan iets

    func testNothingPretendsToWorkOnAnEmptyTab() {
        var c = ActionContext(); c.hasPage = false; c.hasAddress = false; c.canBoost = false
        for a in A.page.actions + [.bookmark, .findOnPage, .share, .zoomIn, .zoomOut, .actualSize, .pictureInPicture, .loopVideo] where a != .siteSettings {
            XCTAssertFalse(a.isAvailable(c), "\(a.rawValue) kan niets op een lege tab")
        }
        for a: A in [.newTab, .newPrivateTab, .settings, .library, .later, .downloads, .taskManager, .pauseEverything] { XCTAssertTrue(a.isAvailable(c), a.rawValue) }
    }
    func testOnePageAloneHasNothingToTidy() {
        let c = ActionContext()
        for a: A in [.closeOtherTabs, .closeDuplicateTabs, .tidyTabs, .clearLooseTabs, .recentTab, .reopenClosedTab, .back, .forward] { XCTAssertFalse(a.isAvailable(c), a.rawValue); XCTAssertTrue(a.isAvailable(everything), a.rawValue) }
    }
    func testAPageThatDidNotLoadCanStillBeSaved() {
        var c = ActionContext(); c.hasPage = false
        for a: A in [.bookmark, .saveForLater, .copyLink, .share, .reload] { XCTAssertTrue(a.isAvailable(c), a.rawValue) }
        for a: A in [.readerView, .print, .findOnPage, .savePDF] { XCTAssertFalse(a.isAvailable(c), a.rawValue) }
    }
    func testWhatIsTurnedOffInSettingsIsGone() {
        var c = everything; c.splitEnabled = false; c.spacesEnabled = false; c.assistantEnabled = false; c.boostsEnabled = false; c.hasSidebar = false
        for a: A in [.splitView, .swapPanes, .newSpace, .nextSpace, .previousSpace, .assistant, .boostSite, .zap, .sidebar] { XCTAssertFalse(a.isOffered(c), a.rawValue); XCTAssertFalse(a.isAvailable(c), a.rawValue) }
    }
    /// Duizenden willekeurige standen: nooit een lege naam, nooit iets aanbieden dat het toestel niet heeft.
    func testAnyStateGivesASoundMenu() {
        var seed: UInt64 = 344
        func next(_ n: UInt64) -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (seed >> 33) % n }
        func b() -> Bool { next(2) == 0 }
        for _ in 0..<4_000 {
            var c = ActionContext(); c.device = [.mac, .pad, .phone][Int(next(3))]
            c.hasPage = b(); c.hasAddress = b(); c.hasMedia = b(); c.canBoost = b(); c.canGoBack = b(); c.canGoForward = b(); c.tabs = Int(next(4)); c.closedTabs = Int(next(3)); c.spaces = Int(next(4))
            c.pinned = b(); c.leftPinnedPage = b(); c.muted = b(); c.readerOpen = b(); c.desktopSite = b(); c.assistantOpen = b(); c.zapping = b(); c.bookmarked = b(); c.savedForLater = b()
            c.inPictureInPicture = b(); c.audioOnly = b(); c.looping = b(); c.sleepTimerRunning = b(); c.splitOpen = b(); c.hasSidebar = b(); c.boost = 1 + Double(next(5)) / 2; c.zoom = Double(next(30) + 3) / 10
            c.splitEnabled = b(); c.spacesEnabled = b(); c.assistantEnabled = b(); c.boostsEnabled = b()
            let shown = A.allCases.filter { $0.isAvailable(c) }.map { $0.title(c) }
            XCTAssertEqual(Set(shown).count, shown.count, "dubbel in één menu"); XCTAssertFalse(shown.contains(""))
            for a in A.allCases where a.isAvailable(c) { XCTAssertTrue(a.isOffered(c), a.rawValue) }
            if c.device == .phone { XCTAssertFalse(A.newWindow.isOffered(c)) }
        }
    }

    // MARK: Instellingen per apparaat

    func testEverySettingHasOneHome() {
        let lists = [SettingDevices.onlyMac, SettingDevices.onlyTouch, SettingDevices.onlyPhone, SettingDevices.notPhone]
        for (i, a) in lists.enumerated() { for b in lists[(i + 1)...] { XCTAssertEqual(a.intersection(b), [], "in twee lijsten") } }
        let devices: [ActionContext.Device] = [.mac, .pad, .phone]
        for t in lists.reduce(Set(["Spaces"]), { $0.union($1) }) {
            let on = devices.filter { SettingDevices.isOffered(t, on: $0) }
            XCTAssertFalse(on.isEmpty, t); XCTAssertEqual(on.count == 3, t == "Spaces", t)
        }
    }
    func testPhoneTextsNameNothingAPhoneLacks() {
        for (title, text) in SettingDevices.phoneTexts {
            XCTAssertTrue(SettingDevices.isOffered(title, on: .phone), title)
            for word in ["⌘", "⌃", "⌥", "⇧", "Ctrl", "sidebar", "Split View", "Mac", "click", "Esc"] { XCTAssertFalse(text.contains(word), "\(title): \(word)") }
        }
    }
    /// Wat in de instellingen ontbreekt, ontbreekt ook in de menu's, en andersom.
    func testSettingsAndMenusAgreeOnThePhone() {
        var c = everything; c.device = .phone; c.splitEnabled = false; c.hasSidebar = false
        XCTAssertEqual(A.splitView.isOffered(c), SettingDevices.isOffered("Split View", on: .phone))
        XCTAssertEqual(A.sidebar.isOffered(c), SettingDevices.isOffered("Vertical sidebar (like Arc)", on: .phone))
        XCTAssertEqual(A.newSpace.isOffered(c), SettingDevices.isOffered("Spaces", on: .phone))
        XCTAssertTrue(SettingDevices.isOffered("Split View", on: .pad)); XCTAssertTrue(SettingDevices.isOffered("Split View", on: .mac))
    }
}
