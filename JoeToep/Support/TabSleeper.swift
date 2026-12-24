// V33 — zet ongebruikte tabs in slaap, op tijd of als het geheugen krap wordt.
import Foundation
import WebKit
#if os(iOS)
import UIKit
#endif

@MainActor
final class TabSleeper: ObservableObject {
    static let shared = TabSleeper()
    /// Hoeveel geheugen er deze sessie is teruggegeven (voor het taakbeheer).
    @Published private(set) var freed: UInt64 = 0
    @Published private(set) var sleptCount = 0
    private var loop: Task<Void, Never>?
    private var source: DispatchSourceMemoryPressure?
    private var sweeping = false

    func start() {
        guard loop == nil else { return }
        loop = Task { @MainActor [weak self] in
            #if os(iOS)
            try? await Task.sleep(for: .seconds(3)); self?.dropUnusedProcesses(); self?.keepOneWarm()   // V34: eerst rustig opstarten
            #endif
            while !Task.isCancelled {
                // Ruime speling: macOS mag dit samen met ander werk doen (zuiniger).
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(20))
                #if os(iOS)
                self?.dropUnusedProcesses()
                #endif
                await self?.sweep()
            }
        }
        let s = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        s.setEventHandler { [weak s] in
            let critical = s?.data.contains(.critical) ?? false
            Task { @MainActor in TabSleeper.shared.lastWarning = Date(); await TabSleeper.shared.sweep(critical ? .critical : .warning) }
        }
        s.resume(); source = s
        #if os(iOS)
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in TabSleeper.shared.lastWarning = Date(); await TabSleeper.shared.sweep(.critical) }
        }
        #endif
    }

    /// V34: webprocessen van tabs die nog nooit een pagina toonden.
    func dropUnusedProcesses() { for (ws, tab) in allTabs where !ws.isOnScreen(tab) { tab.session.dropUnusedProcess() } }

    /// V34.1: een nieuwe tab begon altijd koud: eerst een webproces starten, dan pas laden. Safari heeft er steeds één
    /// klaarstaan, wij nu ook. Pas als de pagina die je bekijkt klaar is, zodat die er geen last van heeft.
    private var warming: Task<Void, Never>?
    func keepOneWarm(after delay: Double = 0.7) {
        warming?.cancel()
        warming = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            #if os(iOS)
            let background = UIApplication.shared.applicationState == .background
            #else
            let background = false
            #endif
            guard WarmProcessRule.allowed(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, background: background, sinceWarning: self.lastWarning.map { Date().timeIntervalSince($0) }) else { return }
            JTWarmWebProcess()
        }
    }
    private var lastWarning: Date?

    private var allTabs: [(ws: BrowserWorkspace, tab: BrowserTab)] { BrowserWorkspace.registry.allObjects.flatMap { ws in ws.tabs.map { (ws, $0) } } }
    func candidate(_ tab: BrowserTab, in ws: BrowserWorkspace) -> SleepCandidate {
        let s = tab.session
        return SleepCandidate(id: tab.id, lastActive: tab.lastActive, site: SiteName.site(tab.currentURL), loaded: s.hasLoadedContent && !s.showsNewTabPage,
                              asleep: s.isAsleep, visible: ws.isOnScreen(tab) || s.isVisibleTab, busy: s.isBusyForSleep, pinned: tab.pinned, isPrivate: tab.isPrivate)
    }
    func sweep(_ pressure: MemoryPressure = .normal, now: Date = Date()) async {
        guard !sweeping else { return }
        sweeping = true; defer { sweeping = false }
        let all = allTabs
        let due = SleepRules.due(all.map { candidate($0.tab, in: $0.ws) }, delay: .stored(), pressure: pressure, exceptions: SleepRules.exceptions(), now: now)
        for id in due { if let hit = all.first(where: { $0.tab.id == id }) { await sleep(hit.tab, in: hit.ws) } }
    }
    /// Eén tab laten slapen. Delen meer tabs hetzelfde webproces, dan alleen als die ook allemaal mogen.
    @discardableResult
    func sleep(_ tab: BrowserTab, in ws: BrowserWorkspace, force: Bool = false) async -> Bool {
        guard SleepRules.allowed(candidate(tab, in: ws), exceptions: force ? [] : SleepRules.exceptions()) else { return false }
        let process = JTWebProcesses().first { ($0["views"] as? [WKWebView])?.contains(tab.session.webView) == true }
        if let views = process?["views"] as? [WKWebView], views.count > 1 { return false }
        let memory = (process?["memory"] as? NSNumber)?.uint64Value ?? 0
        guard await tab.session.sleep(force: force) else { return false }
        freed += memory; sleptCount += 1
        return true
    }
    /// "Sleep All Idle Tabs": alles wat nu mag, zonder te wachten.
    func sleepAllIdle() async -> Int {
        var n = 0
        for (ws, tab) in allTabs where !tab.pinned { if await sleep(tab, in: ws) { n += 1 } }
        return n
    }
}

extension BrowserWorkspace {
    /// Menu en zoekbalk: alles wat niets doet nu laten slapen, met een korte melding hoeveel dat scheelde.
    func sleepIdleTabs() {
        let before = TabSleeper.shared.freed
        Task { @MainActor in
            let n = await TabSleeper.shared.sleepAllIdle()
            let gained = TabSleeper.shared.freed - before
            selected.session.showNotice(.information, n == 0 ? "No idle tabs" : "\(n) tab\(n == 1 ? "" : "s") asleep",
                                        n == 0 ? "Everything open is in use, pinned or not loaded." : (gained > 0 ? ByteText.megabytes(gained) + " given back." : "They wake up when you open them."))
        }
    }
}
