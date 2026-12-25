// Dit is het echte "startbestand" van de app: hier begint alles. Het vertelt
// het besturingssysteem welk venster geopend moet worden en (op de Mac) welke
// menu-opties er in de menubalk bovenin komen te staan.
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// @main markeert deze struct als het startpunt van de hele app: het
// besturingssysteem roept dit als eerste aan wanneer de app start.
@main
// "App" is een SwiftUI-protocol: elke SwiftUI-app moet hier een struct van
// maken die beschrijft welke schermen (Scenes) er zijn.
struct JoeToepApp: App {
    #if DEBUG && os(macOS)
    /// V33: tests draaien op de Mac met dezelfde instellingen als de echte app; de testbewaker bewaart vooraf een kopie.
    /// Brak een testrun af, dan zette de vólgende testrun die kopie terug — ook als je intussen gewoon met de app had
    /// gewerkt, en dan verdwenen je nieuwste tabs. Nu herstelt de echte app de kopie zelf, direct bij de start, en ruimt hem op.
    static func finishAbortedTestRun(testing: Bool = ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("XCTest") } || NSClassFromString("XCTestCase") != nil,
                                     file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("test-defaults-backup.plist"),
                                     domain: String = Bundle.main.bundleIdentifier ?? "nl.tijn.JoeToep") {
        guard !testing, let made = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { return }
        if Date().timeIntervalSince(made) < 6 * 3600, let saved = NSDictionary(contentsOf: file) as? [String: Any], !saved.isEmpty {
            UserDefaults.standard.setPersistentDomain(saved, forName: domain)
        }
        try? FileManager.default.removeItem(at: file)
    }
    #endif
    // Alleen op iOS: koppel een "AppDelegate" (ouderwetse iOS-hook voor
    // systeemgebeurtenissen, zoals opstarten/achtergrondtaken) aan de app.
    #if os(iOS)
    @UIApplicationDelegateAdaptor(JoeToepAppDelegate.self) private var appDelegate
    #endif
    // "body" van een App beschrijft de Scene(s): de vensters die de app kan
    // openen.
    /// V17: bij het starten eerst eventueel de websitegegevens wissen ("wissen bij afsluiten"),
    /// en een melding aanvragen voor het moment dat de app afsluit.
    init() {
        #if targetEnvironment(simulator)
        SimulatorWorkaround.install
        #endif
        #if DEBUG && os(macOS)
        Self.finishAbortedTestRun()
        #endif
        // V22.2: de opstartfase begint NU (de static let is lui en startte pas bij de eerste tab).
        _ = LaunchPrefs.started
        PrivacyCleaner.clearPendingAtLaunch()
        // V27: batterij-/prestatieprofiel meteen toepassen.
        MainActor.assumeIsolated { PowerManager.shared.start() }
        // V34.1: het webproces voor de eerste pagina start al terwijl het venster nog wordt opgebouwd.
        if !ProcessInfo.processInfo.isLowPowerModeEnabled { JTWarmWebProcess() }
        // V22.3: eenmalig de sync-"grafstenen" wissen. Een andere build (QA-kopie) kon via de sync
        // tabs sluiten; die grafstenen zouden anders verhinderen dat een apparaat dat ze nog heeft
        // (bijv. de iPhone) ze bij het volgende samenvoegen terugbrengt.
        #if os(macOS)
        // V22.3: bij afsluiten sluiten alle vensters — dat is geen "venster dicht, tabs vergeten".
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { BrowserWorkspace.appTerminating = true }
        }
        // V22.3: nooit twee JoeToeps tegelijk (bijv. een al open app + een start vanuit Xcode/Finder):
        // die schreven door elkaar in dezelfde tabopslag en zagen elkaar als "ander apparaat".
        // De nieuwste wint; de oude sluit netjes af (en bewaart zijn tabs).
        if let id = Bundle.main.bundleIdentifier {
            for other in NSRunningApplication.runningApplications(withBundleIdentifier: id) where other != NSRunningApplication.current {
                other.terminate()
            }
        }
        #endif
        if !UserDefaults.standard.bool(forKey: "tombstoneReset22_3") {
            UserDefaults.standard.removeObject(forKey: "closedSyncIDsV22")
            UserDefaults.standard.set(true, forKey: "tombstoneReset22_3")
        }
        #if DEBUG
        // V17.1 stresstest: met "--cpu-load" houden 3 achtergrond-threads 4 minuten lang de
        // processor bezig, zodat UI-tests PiP en schermvullend "onder zware belasting" testen.
        if ProcessInfo.processInfo.arguments.contains("--cpu-load") {
            for _ in 0..<3 {
                Thread.detachNewThread {
                    let end = Date().addingTimeInterval(240)
                    var x = 1.0
                    while Date() < end { for i in 1...200_000 { x = (x * 1.000_001 + Double(i)).truncatingRemainder(dividingBy: 97) } }
                    if x < 0 { print(x) }   // voorkomt dat de compiler de lus wegoptimaliseert
                }
            }
        }
        #endif
        #if os(macOS)
        let quit = NSApplication.willTerminateNotification
        #else
        let quit = UIApplication.willTerminateNotification
        #endif
        NotificationCenter.default.addObserver(forName: quit, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { BrowserWorkspace.flushAllPendingPersists(); PrivacyCleaner.markForClearingOnQuit() }
        }
        #if os(macOS)
        // V28: macOS' eigen venstertabs uit: JoeToep heeft eigen tabs, en ⇧⌘\\ botste met Split View.
        NSWindow.allowsAutomaticWindowTabbing = false
        // V28: een open venster-blad (Instellingen, bibliotheek …) hield ⌘Q en het uitzetten van de Mac tegen.
        NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { for window in NSApp.windows { window.attachedSheet?.preventsApplicationTerminationWhenModal = false } }
            }
        }
        #endif
        // V22.2: afspeelpositie (samengevoegd opgeslagen) meteen wegschrijven bij achtergrond / app inactief.
        #if os(macOS)
        let away = NSApplication.willResignActiveNotification
        #else
        let away = UIApplication.didEnterBackgroundNotification
        #endif
        NotificationCenter.default.addObserver(forName: away, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                BrowserWorkspace.flushAllPendingPersists()
                #if os(iOS)
                BrowserWorkspace.pauseHiddenTabsForBackground()   // V27
                #endif
            }
        }
    }
    var body: some Scene {
        // WindowGroup maakt een venster aan met de titel "JoeToep" en het
        // interne id "main". De inhoud ertussen is wat er in dat venster
        // getoond wordt: hier RootView.
        WindowGroup("JoeToep", id: "main") {
            #if os(macOS)
            // Op de Mac geven we het venster een minimale breedte/hoogte
            // zodat het niet te klein gemaakt kan worden.
            // V29.3.1: geen (rode) focusrand meer om knoppen zoals Terug — de interface blijft schoon.
            RootView().frame(minWidth: 520, minHeight: 360).focusEffectDisabled()
                // V33: een open venster wil links van andere apps zelf hebben. Zonder dit maakte macOS bij élke link een nieuw venster.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            #else
            RootView()
            #endif
        }
        #if os(macOS)
        // Startgrootte van het venster, een titelbalk zonder zichtbare tekst,
        // en het toevoegen van eigen menu-commando's (zie BrowserCommands
        // hieronder) aan de macOS-menubalk.
        // V17.1: links van buitenaf gaan naar het bestaande venster (niet elke keer een nieuw venster).
        .handlesExternalEvents(matching: ["*"])
        .defaultSize(width: 1240, height: 800)
        .windowStyle(.hiddenTitleBar)
        #endif
        // V19.3: dezelfde menu's en sneltoetsen ook op iPad (met toetsenbord).
        .commands { BrowserCommands() }
    }
}
// Dit hele blok bestaat alleen op macOS: het definieert de extra menu's
// (Bestand, Bewerken, Geschiedenis, Tabbladen, Afspelen) in de menubalk.
// Commands is een SwiftUI-protocol voor het beschrijven van menustructuren.
struct BrowserCommands: Commands {
    // @FocusedValue leest een waarde die het momenteel actieve/gefocuste
    // venster heeft doorgegeven (hier: de acties die de browser-tab kan
    // uitvoeren, zoals nieuwe tab, terug, etc.). Is er geen actief venster
    // met acties, dan is dit nil.
    @FocusedValue(\.workspaceActions) private var actions
    // @Environment leest een waarde uit de "omgeving" van SwiftUI; hier een
    // functie waarmee je een nieuw venster kan openen.
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        // CommandGroup(replacing:) vervangt een bestaand systeemmenu-onderdeel
        // (hier: het standaard "Nieuw"-item) door onze eigen knoppen.
        CommandGroup(replacing: .newItem) {
            // Elke Button heeft een titel, een actie (wat er gebeurt bij een
            // klik) en een sneltoets. .disabled(actions == nil) zorgt dat de
            // knop grijs/niet-klikbaar is als er geen actief venster is.
            Button("New Tab") { actions?.newTab() }.keyboardShortcut("t", modifiers: .command).disabled(actions == nil)
            Button("New Private Tab") { actions?.newPrivateTab() }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(actions == nil)
            Button("New Window") { openWindow(id: "main") }.keyboardShortcut("n", modifiers: .command)
            Button("Reopen Closed Tab") { actions?.reopenClosedTab() }.keyboardShortcut("t", modifiers: [.command, .shift]).disabled(actions == nil)
            // Divider tekent een scheidingslijntje tussen groepen menu-items.
            Divider()
            Button("Open Location…") { actions?.editAddress() }.keyboardShortcut("l", modifiers: .command).disabled(actions == nil)
            Divider()
            Button("Close Tab") { actions?.closeTab() }.keyboardShortcut("w", modifiers: .command).disabled(actions == nil)
            Button("Close Window") { actions?.closeWindow() }.keyboardShortcut("w", modifiers: [.command, .shift]).disabled(actions == nil)
        }
        // Vervangt het standaard "Instellingen"-menu-item.
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { actions?.openSettings() }.keyboardShortcut(",", modifiers: .command).disabled(actions == nil)
        }
        // Voegt eigen items toe ná het bestaande "Nieuw"-menugroepje.
        CommandGroup(after: .newItem) {
            Button("Reload Page") { actions?.reload() }.keyboardShortcut("r", modifiers: .command).disabled(actions == nil)
            Button("Force Refresh (restart player)") { actions?.forceRefresh() }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(actions == nil)
            // V28: basisfuncties van een browser.
            Divider()
            Button("Reader View") { BrowserWorkspace.active?.selected.session.toggleReader() }.keyboardShortcut("r", modifiers: [.command, .option]).disabled(actions == nil)
            #if os(macOS)
            Button("Print…") { BrowserWorkspace.active?.selected.session.printPage() }.keyboardShortcut("p", modifiers: .command).disabled(actions == nil)
            Button("Export as PDF…") { BrowserWorkspace.active?.selected.session.savePDFWithPanel() }.keyboardShortcut("p", modifiers: [.command, .shift]).disabled(actions == nil)
            #endif
        }
        // Vervangt het standaard tekstbewerkingsmenu met onze eigen "Zoeken"
        // en "Open locatie" opties.
        CommandGroup(replacing: .textEditing) {
            Button("Find on Page…") { actions?.find() }.keyboardShortcut("f", modifiers: .command).disabled(actions == nil)
            Button("Open Location…") { actions?.editAddress() }.keyboardShortcut("k", modifiers: .command).disabled(actions == nil)
        }
        // CommandMenu maakt een heel nieuw menu (met eigen naam) in de
        // menubalk, hier "History" (Geschiedenis).
        CommandMenu("History") {
            Button("Back") { actions?.goBack() }.keyboardShortcut("[", modifiers: .command).disabled(actions == nil)
            Button("Forward") { actions?.goForward() }.keyboardShortcut("]", modifiers: .command).disabled(actions == nil)
            Divider()
            Button("Show Bookmarks & History") { actions?.showLibrary() }.keyboardShortcut("y", modifiers: .command).disabled(actions == nil)
            Button("Add / Remove Bookmark") { actions?.toggleBookmark() }.keyboardShortcut("d", modifiers: .command).disabled(actions == nil)
            Divider()
            Button("Save for Later") { BrowserWorkspace.active?.saveForLater() }.keyboardShortcut("l", modifiers: [.command, .shift]).disabled(actions == nil)   // V34.3
            Button("Show Later") { actions?.showLater() }.disabled(actions == nil)
            Divider()
            Button("Show Downloads") { BrowserWorkspace.active?.showDownloads = true }.keyboardShortcut("l", modifiers: [.command, .option]).disabled(actions == nil)   // V28
        }
        // Een apart menu voor alles wat met tabbladen te maken heeft.
        CommandMenu("Tabs") {
            Button("Show Next Tab") { actions?.nextTab() }.keyboardShortcut("]", modifiers: [.command, .shift]).disabled(actions == nil)
            Button("Show Previous Tab") { actions?.previousTab() }.keyboardShortcut("[", modifiers: [.command, .shift]).disabled(actions == nil)
            Button("Show All Tabs") { BrowserWorkspace.active?.toggleTabOverview() }.keyboardShortcut("t", modifiers: [.command, .option]).disabled(actions == nil)   // V28
            Button("Switch to Recent Tab") { actions?.recentTab() }.keyboardShortcut(.tab, modifiers: .option).disabled(actions == nil)
            Button("Duplicate Tab") { actions?.duplicateTab() }.keyboardShortcut("d", modifiers: [.command, .shift]).disabled(actions == nil)
            Button("Copy Link") { actions?.copyLink() }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(actions == nil)
            Button("Pin / Unpin Tab") { actions?.togglePin() }.disabled(actions == nil)
            Button("Mute / Unmute Tab") { BrowserWorkspace.active?.selected.session.toggleTabMuted() }.keyboardShortcut("m", modifiers: .control).disabled(actions == nil)   // V28
            Button("Close Other Tabs") { if let ws = BrowserWorkspace.active { ws.closeOthers(ws.selected) } }.keyboardShortcut("w", modifiers: [.command, .option]).disabled(actions == nil)   // V28
            // V29
            Group {
                Divider()
                Button("Rename Tab…") { if let ws = BrowserWorkspace.active { ws.panel = .rename(ws.selectedID) } }.keyboardShortcut("e", modifiers: [.command, .option]).disabled(actions == nil)
                Button("Tidy Tabs by Site") { BrowserWorkspace.active?.tidyTabs() }.disabled(actions == nil)
                Button("Close Duplicate Tabs") { BrowserWorkspace.active?.closeDuplicateTabs() }.disabled(actions == nil)
                Divider()
                Button("Copy Link as Markdown") { BrowserWorkspace.active?.copyMarkdown() }.keyboardShortcut("c", modifiers: [.command, .option, .shift]).disabled(actions == nil)
                Button("Copy Screenshot") { BrowserWorkspace.active?.selected.session.copyScreenshot() }.keyboardShortcut("2", modifiers: [.command, .shift]).disabled(actions == nil)
                Button("Note for This Page…") { BrowserWorkspace.active?.panel = .note }.keyboardShortcut("n", modifiers: [.command, .option]).disabled(actions == nil)
                Button("Site Settings…") { BrowserWorkspace.active?.panel = .site }.disabled(actions == nil)
            }
            // V33: taakbeheer en slapen (⇧⎋ zoals in Chrome).
            Group {
                Divider()
                Button("Task Manager") { BrowserWorkspace.active?.panel = .tasks }.keyboardShortcut(.escape, modifiers: .shift).disabled(actions == nil)
                Button("Sleep Idle Tabs") { BrowserWorkspace.active?.sleepIdleTabs() }.disabled(actions == nil)
            }
            Divider()
            // ForEach herhaalt hetzelfde stuk UI voor elk getal in het bereik
            // 1..<10 (dus 1 t/m 9): zo maken we automatisch 9 sneltoetsen
            // (Cmd+1 t/m Cmd+9) om snel naar een specifiek tabblad te springen.
            ForEach(1..<10) { number in
                // De laatste (9e) knop heet "Last Tab" in plaats van "Tab 9".
                // selectTab(number - 1) omdat tabbladen intern vanaf 0 tellen.
                Button(number == 9 ? "Last Tab" : "Tab \(number)") { actions?.selectTab(number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command).disabled(actions == nil)
            }
        }
        // V26: Spaces, Split View, Boosts en de pagina-assistent (Arc/Dia).
        CommandMenu("Spaces") {
            Button("New Space") { actions?.newSpace() }.keyboardShortcut("n", modifiers: [.command, .control]).disabled(actions == nil)
            Button("Next Space") { actions?.nextSpace() }.keyboardShortcut("]", modifiers: [.command, .control]).disabled(actions == nil)
            Button("Previous Space") { actions?.previousSpace() }.keyboardShortcut("[", modifiers: [.command, .control]).disabled(actions == nil)
            Divider()
            ForEach(1..<10) { number in
                Button("Space \(number)") { actions?.selectSpace(number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .control).disabled(actions == nil)
            }
            Divider()
            Button("Split View") { actions?.toggleSplit() }.keyboardShortcut("\\", modifiers: [.command, .shift]).disabled(actions == nil)
            Button("Page Assistant") { actions?.toggleAssistant() }.keyboardShortcut("e", modifiers: .command).disabled(actions == nil)
            Button("Boost This Site…") { actions?.editBoost() }.keyboardShortcut("b", modifiers: [.command, .option]).disabled(actions == nil)
            Button("Zap Elements") { actions?.zap() }.keyboardShortcut("z", modifiers: [.command, .option]).disabled(actions == nil)
        }
        // V26: in één Group (CommandsBuilder accepteert hooguit 10 onderdelen; met het Spaces-menu waren het er 11).
        Group {
            // V34.2: macOS' eigen "Close All" nam ⌥⌘W over: dat sloot al je vensters, in plaats van de andere tabs (Tabs › Close Other Tabs).
            // "Close Tab" en "Close Window" hierboven vervangen dit groepje.
            CommandGroup(replacing: .saveItem) {}
            // Eigen zoom-knoppen, toegevoegd ná de bestaande werkbalk-groep.
            CommandGroup(before: .toolbar) {
                Button("Show / Hide Sidebar") { NotificationCenter.default.post(name: .joeToepToggleSidebar, object: nil) }
                    .keyboardShortcut("s", modifiers: .command)
            }
            CommandGroup(after: .toolbar) {
                Button("Zoom In") { actions?.zoomIn() }.keyboardShortcut("+", modifiers: .command).disabled(actions == nil)
                Button("Zoom Out") { actions?.zoomOut() }.keyboardShortcut("-", modifiers: .command).disabled(actions == nil)
                Button("Actual Size") { actions?.resetZoom() }.keyboardShortcut("0", modifiers: .command).disabled(actions == nil)
            }
        }
        // Een klein menu voor het aan/uitzetten van Picture in Picture.
        CommandMenu("Playback") {
            Button("Toggle Picture in Picture") { actions?.pictureInPicture() }.keyboardShortcut("z", modifiers: .option).disabled(actions == nil)
            Divider()
            Button("Pause Everything") { MediaHub.shared.scan(); MediaHub.shared.pauseAll() }.keyboardShortcut(".", modifiers: [.command, .option])
            Button("Loop Video") { if let s = BrowserWorkspace.active?.mediaTab.session { MediaExtras.shared.toggleLoop(on: s) } }.keyboardShortcut("l", modifiers: .option).disabled(actions == nil)   // V28
        }
        // V20: Spotify bedienen vanuit JoeToep (Mac: de desktopapp; iPhone/iPad: Spotify op je Mac).
        CommandMenu("Spotify") {
            Button("Play / Pause") { SpotifyController.shared.perform(.playPause) }.keyboardShortcut("p", modifiers: [.command, .option])
            Button("Next Track") { SpotifyController.shared.perform(.next) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Previous Track") { SpotifyController.shared.perform(.previous) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Volume Up") { let v = SpotifyController.shared.current?.volume ?? 50; SpotifyController.shared.perform(.setVolume, value: min(100, v + 10)) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Volume Down") { let v = SpotifyController.shared.current?.volume ?? 50; SpotifyController.shared.perform(.setVolume, value: max(0, v - 10)) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Divider()
            Button("Shuffle On/Off") { SpotifyController.shared.perform(.toggleShuffle) }
            Button("Repeat On/Off") { SpotifyController.shared.perform(.toggleRepeat) }
            Divider()
            Menu("Sleep Timer") {
                ForEach([15, 30, 45, 60, 90], id: \.self) { m in Button("\(m) minutes") { SpotifyCoordinator.shared.startSleepTimer(minutes: m) } }
                Button("Off") { SpotifyCoordinator.shared.cancelSleepTimer() }
            }
            Button("Open Spotify") { SpotifyController.shared.perform(.launch) }
        }
    }
}
