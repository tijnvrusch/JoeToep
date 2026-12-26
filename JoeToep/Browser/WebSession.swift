import Foundation
import Combine
import WebKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor
final class WebSession: NSObject, ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isPlaying = false
    /// V34.4: deze pagina speelde iets met geluid. Ook buiten YouTube (linkBridge.js), dan staan de mediafuncties in het menu.
    @Published private(set) var siteMedia = false
    #if DEBUG
    func simulatePlayingForTests(_ on: Bool) { isPlaying = on }
    #endif
    @Published private(set) var isBuffering = false
    @Published private(set) var isFullscreen = false
    @Published private(set) var isVideoStage = false
    @Published private(set) var mediaResolution: String?
    @Published private(set) var currentURL: URL?
    @Published private(set) var pip = PiPStateMachine()
    @Published private(set) var qualityLevels: [PlaybackQualityPreference] = []
    @Published private(set) var qualityAPIAvailable = false
    @Published private(set) var measuredQuality = ""
    @Published private(set) var diagnostic = "Ready"
    @Published private(set) var filterStatus = "Preparing local rules"
    @Published private(set) var mediaCompatibilityStatus = "Preparing"
    @Published private(set) var experimentalFilterStatus = "No downloaded experimental rules"
    @Published private(set) var isUpdatingFilters = false
    @Published var notice: SessionNotice?

    @Published var authenticationWebView: WKWebView?
    /// V15: document title (tab titles / AI summaries) and browser state.
    @Published private(set) var pageTitle: String?
    /// V28: tab gedempt (⌃M) en leesweergave aan.
    @Published var isTabMuted = false
    /// V33: de video zelf staat op stil (los van het dempen van de tab).
    var isElementMuted = false
    /// Twee redenen om de pagina te dempen: jij dempte de tab, of het geluid wacht tot je AirPods klaar zijn (iPhone).
    /// Ze staan los van elkaar, zodat het einde van de ene de andere niet opheft.
    var holdsPageAudio = false
    @discardableResult func applyPageMute() -> Bool { JTSetPageAudioMuted(webView, isTabMuted || holdsPageAudio) }
    func noteAudibility() { playbackSession.notePlayback(isPlaying, audible: !(isElementMuted || isTabMuted)) }
    @Published var isReaderActive = false
    @Published private(set) var sponsorStatus = "Idle"
    @Published private(set) var sitePresentationOverride: SitePresentation?
    @Published private(set) var zoomOverride: Double?
    let isPrivate: Bool
    let extrasID = UUID()   // V34.2: sleutel voor MediaExtras
    /// URL, switch-to-it. Set by the workspace (context menus, target=_blank links).
    var onOpenInNewTab: ((URL, Bool) -> Void)?
    /// V26: link openen in Peek (zwevend voorbeeld). Gezet door de werkruimte.
    var onPeek: ((URL) -> Void)?
    /// V34.3: de video is uitgespeeld (en begint niet opnieuw) → volgende uit "Later".
    var onVideoFinished: (() -> Void)?
    /// V30.1: knijpen om samen te vatten.
    var onPinchSummarize: (() -> Void)?
    #if os(iOS)
    private var pinchFired = false
    #endif
    /// V26: Zap-modus (Boosts) staat aan op deze pagina.
    @Published private(set) var isZapping = false
    /// V26: aantal Zaps in deze Zap-sessie (voor de "Undo"-knop).
    @Published private(set) var zapsThisSession = 0
    private var boostObservation: AnyCancellable?
    private var contextLink: (url: URL, date: Date)?
    private var titleObservation: NSKeyValueObservation?
    private var sponsorTask: Task<Void, Never>?
    private var sponsorVideoID: String?
    private var sponsorSegments: [SponsorBlockService.Segment] = []
    private var historyTask: Task<Void, Never>?
    private var lastRecordedURL: URL?
    private var installedScriptKey = ""
    private var fullscreenVerifyTask: Task<Void, Never>?
    private var onExpensiveNetwork = false
    private var forceRefreshing = false
    /// V16: quality to request right now (data saver only when enabled and on cellular/hotspot).
    var effectiveQuality: PlaybackQualityPreference {
        let wanted = settings.dataSaverOnCellular && onExpensiveNetwork ? settings.cellularQuality : settings.quality
        return PowerLogic.cap(wanted, to: PowerManager.shared.tuning.qualityCap)   // V27: plafond van het batterijprofiel
    }
    let webView: WKWebView
    #if os(macOS)
    /// V18: volgt app-wissels op andere schermen (alleen actief terwijl JoeToep op de achtergrond speelt).
    private let screenFocus = ScreenFocusMonitor()
    /// V23: houdt fullscreen altijd op 100 % (zie MacFullscreenFitGuard).
    private var fullscreenFit: MacFullscreenFitGuard?
    #endif
    let networkMonitor = NetworkMonitor.shared   // V22.2: één NWPathMonitor voor alle tabs
    private let playbackSession: PlaybackSessionController
    private let contentController: WKUserContentController
    private let filters = ContentFilterController()
    static let bridgeWorld = WKContentWorld.world(name: "JoeToepBridgeWorld")
    private var settings = SettingsSnapshot.standard
    var restoredURL: URL?
    /// V11: position to continue after relaunch (per tab), and the live resumable position.
    var restoredTime: Double?
    var restoredPlaying = false
    var focusSearchWhenReady = false
    struct ResumePoint: Equatable { var url: URL; var time: Double; var playing: Bool; var duration: Double? = nil }
    /// V22.2: niet meer @Published — geen view leest dit, dus de positie-tik (tot 2×/s) laat de
    /// spelerweergaven niet meer opnieuw tekenen. Wie het wil volgen gebruikt `resumePointPublisher`.
    private(set) var resumePoint: ResumePoint? {
        didSet { resumePointSubject.send(resumePoint) }
    }
    /// V34.2: de bewaarde plek geldt alleen voor de video waar hij bij hoort. Na een video en dan een andere pagina
    /// bracht vernieuwen je anders terug naar die oude video.
    private func resumePoint(for url: URL?) -> ResumePoint? {
        guard let point = resumePoint, let url, SyncDiff.sameDestination(point.url, url) else { return nil }
        return point
    }
    private let resumePointSubject = CurrentValueSubject<ResumePoint?, Never>(nil)
    #if DEBUG
    func setResumePointForTests(_ point: ResumePoint?) { resumePoint = point }   // V34.2
    #endif
    var resumePointPublisher: AnyPublisher<ResumePoint?, Never> { resumePointSubject.eraseToAnyPublisher() }
    private var pendingResume: (time: Double, play: Bool)?
    private var positionTask: Task<Void, Never>?
    private var reconcileTask: Task<Void, Never>?
    private var sawLandscapeWhileFullscreen = false
    private var rotationFullscreenAt: Date?   // V34.4: wanneer kantelen fullscreen opende
    private var portraitExitTask: Task<Void, Never>?
    #if os(iOS)
    /// V26: "landscape = fullscreen" mag pas weer nadat de telefoon na een fullscreen-sessie één keer
    /// rechtop is geweest. Veeg je liggend omlaag uit fullscreen, dan bleef de telefoon "landscape" en
    /// zette de eerstvolgende oriëntatiemelding de video meteen weer fullscreen.
    private var landscapeFullscreenArmed = true
    private var lastDeviceOrientation: UIDeviceOrientation = .unknown
    #endif
    private var returnFromPiPTask: Task<Void, Never>?
    private var usesElementFullscreen: Bool {
        #if os(iOS)
        settings.phoneElementFullscreen && UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
    private var hasStarted = false
    private var documentID: String?
    private var videoID = 0
    private var leavingEpisode = false
    private var attemptedAutomaticInEpisode = false
    private var applicationActive = true
    private var suppressExitPiP = false
    private var pendingPresentationReload = false
    private var floatingAfterFullscreen = false
    private var terminations: [Date] = []
    private var pipWatchdog: Task<Void, Never>?
    private var exitTask: Task<Void, Never>?
    private var qualityTask: Task<Void, Never>?
    private var orientationTask: Task<Void, Never>?
    private var fallbackToken: Int?
    private var automaticHandoffTask: Task<Void, Never>?
    private var systemFullscreenHandoff = false
    private var visibilityProtectionApplied = false
    private(set) var navigatingAway = false
    private var navigationSerial = 0
    private var navigationTask: Task<Void, Never>?
    private var macReturnTask: Task<Void, Never>?
    private var handoffReleaseTask: Task<Void, Never>?
    private var lifecycleEvents: [String] = []
    /// UI-test probe only (published in test mode, so normal use pays nothing).
    @Published private(set) var lifecycleTail = ""
    private var foregroundReturn = ForegroundReturnGate()
    private var fullscreenReturnDeadline: Date?
    private var fullscreenReturnTask: Task<Void, Never>?
    private var pipReturnSafetyTask: Task<Void, Never>?
    /// V16.2.1 hand-over flag. While this date lies in the future, this tab's PiP window is
    /// being closed ON PURPOSE because another tab started a video. During that time the tab
    /// must stay quietly in the background: no fullscreen restore and (Mac) no bringing its
    /// window forward, which used to switch macOS to another Space ("the video disappears").
    private var pipHandoverUntil: Date?
    /// Writes a line to this tab's lifecycle log (Diagnostics, and the UI-test probe).
    func noteHandOver(_ text: String) { recordLifecycle(text) }
    /// Shared by ALL tabs (`static`): until this moment some tab is still closing its PiP window
    /// for a hand-over. The new tab's automatic fullscreen waits for it, so fullscreen always
    /// starts after the PiP window is gone (otherwise macOS could show the wrong Space).
    static var handOverClosingUntil = Date.distantPast
    /// True while a hand-over is running (see `pipHandoverUntil`).
    var isHandingOver: Bool { (pipHandoverUntil ?? .distantPast) > Date() }
    #if os(iOS)
    private var handoffTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif
    private var navObservation: NSKeyValueObservation?
    private var historyObservation: NSKeyValueObservation?
    private var loadingObservation: NSKeyValueObservation?   // V34.1
    private var networkObservation: AnyCancellable?
    private var lastRequestedURL: URL?
    private var failedNavigationURL: URL?
    private var networkRetryCount = 0
    private static let networkRetryDelays: [Double] = [0.8, 2.5, 6]
    private var networkRetryTask: Task<Void, Never>?
    #if os(macOS)
    private let floating = MacFloatingPlayerController()
    #endif
    #if os(iOS)
    /// V10: prepared native AVKit presenter for inline video (Apple HLS engine only).
    private let nativePiP = NativePiPController()
    private var nativeSyncTask: Task<Void, Never>?
    private var nativeSuspendTask: Task<Void, Never>?
    private var nativeResetTask: Task<Void, Never>?
    private var nativePiPWasFullscreen = false
    #endif
    /// Apple HLS engine: MediaSource disabled so YouTube plays URL media (video AirPlay + native PiP).
    let appleStreamingEngine: Bool
    @Published private(set) var nativePiPActive = false

    var isInPictureInPicture: Bool { pip.isActive || nativePiPActive }
    var isFloating: Bool { pip.state == .floating }
    var isPiPRequesting: Bool { pip.isRequesting }
    /// V22.2: native PiP is aan het starten (nog niet actief) — telt mee als PiP bij pauzeren/overdracht.
    var isNativePiPStarting: Bool {
        #if os(iOS)
        nativePiP.isStarting
        #else
        false
        #endif
    }
    /// V22.2: speelt de native PiP-speler (niet gepauzeerd in het PiP-venster)?
    var nativePiPIsPlaying: Bool {
        #if os(iOS)
        nativePiPActive && nativePiP.isPlayingInPiP
        #else
        false
        #endif
    }
    var isTestMode: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--uitesting") && !ProcessInfo.processInfo.arguments.contains("--live-pages")   // V29: echte pagina, wel losse testopslag
        #else
        false
        #endif
    }

    init(privateMode: Bool = false, profile: UUID? = nil) {
        isPrivate = privateMode
        // Ordering matters: audio category precedes WebKit construction and initial playback.
        playbackSession = PlaybackSessionController()
        let controller = WKUserContentController()
        contentController = controller
        let configuration = WKWebViewConfiguration()
        JTUseSharedProcesses(configuration)   // V34.1
        configuration.userContentController = controller
        // V30.2: Space met eigen profiel → eigen, blijvende opslag (cookies, logins) per Space.
        configuration.websiteDataStore = privateMode ? .nonPersistent() : (profile.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .default())
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.ignoresViewportScaleLimits = true
        #endif
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.isElementFullscreenEnabled = true
        let nativeMediaEnabled = JTConfigureMedia(configuration)
        appleStreamingEngine = AppSettings.storedAppleStreamingEngine()
        #if os(iOS)
        if appleStreamingEngine { JTSetMediaSourceEnabled(configuration, false) }
        #endif
        webView = JoeToepWebView(frame: .zero, configuration: configuration)
        super.init()
        Self.preferDarkYouTube(in: configuration.websiteDataStore.httpCookieStore)
        mediaCompatibilityStatus = (nativeMediaEnabled ? "Native PiP configured" : "Native PiP preference unavailable") +
            " · " + JTMediaConfigurationSummary()
        #if os(iOS)
        configureNativePiP()
        #endif
        controller.add(WeakScriptMessageHandler(delegate: self), contentWorld: Self.bridgeWorld, name: AppConstants.scriptMessageName)
        controller.add(WeakScriptMessageHandler(delegate: self), contentWorld: Self.bridgeWorld, name: AppConstants.linkMessageName)
        installUserScripts()
        playbackSession.onInterruption = { [weak self] interrupted, canResume in
            if !interrupted, canResume { self?.interruptionEndedAt = Date() }   // V33
            self?.webView.evaluateJavaScript("window.JoeToepMedia?.setInterrupted(\(interrupted), \(canResume))", completionHandler: nil)
        }
        #if os(iOS)
        playbackSession.setHold = { [weak self] hold in self?.holdsPageAudio = hold; self?.applyPageMute() }   // V31.1
        #endif
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // V19.2: horizontaal vegen is nu voor scrubben in de video. Terug-vegen (pagina terug /
        // tab sluiten) staat daarom standaard UIT; de Terug-knop blijft altijd in de menubalk.
        let backSwipe = UserDefaults.standard.object(forKey: "backSwipeV192") as? Bool ?? false
        webView.allowsBackForwardNavigationGestures = backSwipe
        #if os(iOS)
        if backSwipe {
            // V17: vegen vanaf de linkerrand terwijl de tab GEEN vorige pagina heeft → tab sluiten.
            let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeSwipe(_:)))
            edge.edges = .left
            edge.delegate = self
            webView.addGestureRecognizer(edge)
        }
        #endif
        #if os(iOS)
        // V30.1: knijpen om samen te vatten (Arc Search) — twee vingers dichtknijpen op een pagina die niet
        // ingezoomd is opent de pagina-assistent met de samenvatting.
        if UIDevice.current.userInterfaceIdiom == .phone {
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinchToSummarize(_:)))
            pinch.delegate = self
            pinch.cancelsTouchesInView = false
            webView.addGestureRecognizer(pinch)
        }
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.alwaysBounceHorizontal = false
        // V22: de pagina stond op de iPhone soms een stukje naar links geschoven (horizontale
        // offset bleef hangen na een veeg/scrub of een te brede pagina). Zolang de pagina niet
        // bewust ingezoomd is, blijft hij altijd precies van rand tot rand staan.
        webView.scrollView.contentInset = .zero
        webView.scrollView.showsHorizontalScrollIndicator = false
        // V22.1: ook als de pagina (per ongeluk) breder is dan het scherm of licht ingezoomd staat:
        // zolang knijpen niet voor de pagina is ingesteld, staat hij altijd op 100 % en links op 0.
        horizontalLock = webView.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scroll, _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.pinchMode != .page, !scroll.isZooming else { return }
                if abs(scroll.contentOffset.x) > 0.5 { scroll.contentOffset.x = 0 }
            }
        }
        zoomLock = webView.scrollView.observe(\.zoomScale, options: [.new]) { [weak self] scroll, _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.pinchMode != .page, !scroll.isZooming else { return }
                // Altijd "passend op de breedte" (ook de desktopweergave, 980 px breed).
                let fit = scroll.minimumZoomScale
                if abs(scroll.zoomScale - fit) > 0.001 { scroll.setZoomScale(fit, animated: false) }
                if abs(scroll.contentOffset.x) > 0.5 { scroll.contentOffset.x = 0 }
            }
        }
        webView.scrollView.bouncesZoom = false
        // V19.1: trekken om te verversen (iPhone/iPad), instelbaar.
        // V19.2: "trekken" = fullscreen (standaard), verversen, of uit.
        if Self.pullAction != "off" {
            let refresh = UIRefreshControl()
            refresh.addAction(UIAction { [weak self, weak refresh] _ in
                self?.performPullAction()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { refresh?.endRefreshing() }
            }, for: .valueChanged)
            webView.scrollView.refreshControl = refresh
        }
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.overrideUserInterfaceStyle = .dark
        #else
        webView.appearance = NSAppearance(named: .darkAqua)
        floating.onClose = { [weak self] in self?.pip.exitFloating() }
        let fit = MacFullscreenFitGuard(webView: webView)
        fit.isFullscreen = { [weak self] in self?.isFullscreen ?? false }
        fit.log = { [weak self] line in self?.recordLifecycle(line) }
        fit.reenterFullscreen = { [weak self] in self?.reenterFullscreenForFit() }
        fullscreenFit = fit
        #endif
        webView.isInspectable = true
        webView.allowsLinkPreview = true
        #if os(iOS)
        webView.isFindInteractionEnabled = true
        #endif
        #if os(macOS)
        if let custom = webView as? JoeToepWebView {
            custom.contextLink = { [weak self] in
                guard let link = self?.contextLink, Date().timeIntervalSince(link.date) < 3 else { return nil }
                return link.url
            }
            custom.openInNewTab = { [weak self] url, activate in self?.onOpenInNewTab?(url, activate) }
            custom.saveForLater = { [weak self] url in self?.saveLinkForLater(url) }   // V34.3
            custom.openInPeek = { [weak self] url in self?.onPeek?(url) }      // V26
            custom.openInNewWindow = { [isPrivate] url in WindowOpener.open(url, isPrivate: isPrivate) }      // V17.1, V34.2: privé blijft privé
        }
        #endif
        titleObservation = webView.observe(\.title, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.titleChanged() }
        }
        navObservation = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refreshNavigationState(); self?.stayedOnPage() }
        }
        // V34.1: WebKit weet het altijd; zo blijven ✕ en laadbalk nooit hangen (stop, tegengehouden adres, download, anker).
        loadingObservation = webView.observe(\.isLoading, options: [.new]) { [weak self] web, _ in
            Task { @MainActor in
                guard let self, !web.isLoading else { return }
                if self.isLoading, !self.loadRequested { self.isLoading = false }
                self.stayedOnPage()
            }
        }
        historyObservation = webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refreshNavigationState() }
        }
        networkObservation = networkMonitor.$state.removeDuplicates().sink { [weak self] state in
            guard let self else { return }
            self.objectWillChange.send()
            // V16: optional data saver on cellular / personal hotspot (e.g. "eiFoon"); off by default.
            let expensive: Bool = { if case let .online(e, c) = state { return e || c }; return false }()
            if expensive != self.onExpensiveNetwork {
                self.onExpensiveNetwork = expensive
                if self.settings.dataSaverOnCellular && self.videoID != 0 {
                    DispatchQueue.main.async { self.requestQuality(self.effectiveQuality, userInitiated: false) }
                }
            }
            // A real offline -> online transition earns a fresh retry budget.
            if state.isOnline && self.failedNavigationURL != nil {
                self.networkRetryCount = 0
                self.retryFailedNavigationIfEligible()
            }
        }
        // V26: een Boost gewijzigd (in dit of een ander venster) → meteen toepassen en voor volgende pagina's klaarzetten.
        boostObservation = NotificationCenter.default.publisher(for: BoostStore.didChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.boostsChanged() }
    }

    func start(with initial: SettingsSnapshot) {
        guard !hasStarted else { return }
        hasStarted = true; settings = initial
        installUserScripts()
        applyTheaterCookie()
        applyNativeSettings()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let failures = await self.filters.prepare()
            self.filters.apply(self.tabSettings, to: self.contentController)
            self.experimentalFilterStatus = self.filters.experimentalStatus
            self.filterStatus = failures.isEmpty ? "Local rules ready" : "Unavailable: " + failures.joined(separator: ", ")
            if !failures.isEmpty {
                self.showNotice(.warning, "Some filters are unavailable", "Playback remains available. See Diagnostics for filter status.")
            }
            if self.isTestMode { self.loadTestFixture() } else if let url = self.restoredURL {
                if self.syncedStartPaused, NavigationPolicy.isPlaybackPage(url) {
                    // V18: tab van een ander apparaat → op de juiste plek klaarzetten, NIET afspelen
                    // (het andere apparaat speelt; één apparaat tegelijk).
                    self.syncedStartPaused = false
                    let time = max(self.restoredTime ?? 1, 1)
                    self.pendingResume = (time, false)
                    self.holdQuiet(8)   // V22.2: YouTube-autoplay blokkeren
                    self.holdQuietUntilGesture(for: url)
                    self.load(Self.resumeURL(url, at: self.restoredTime))
                } else if NavigationPolicy.isPlaybackPage(url) {
                    // V21: direct na het opstarten niet vanzelf verder spelen (instelbaar), wél bij
                    // overnemen van een ander apparaat of als je later zelf deze tab opent.
                    // V22.2: ook bij een positie onder 3 s (of onbekend) — anders speelde YouTube's
                    // eigen autoplay de video bij het opstarten toch af (en ging hij fullscreen).
                    let time = self.restoredTime ?? 0
                    // V22.2: na de opstartfase alleen spelen als JIJ deze tab net koos (tik/klik/⌃Tab) —
                    // niet als de sync, het sluiten van een buurtab of een trage eerste start hem toonde.
                    let chosen = self.userActivatedAt.map { Date().timeIntervalSince($0) < 20 } ?? false
                    let play = self.forcePlayOnStart || (LaunchPrefs.isLaunchPhase ? (LaunchPrefs.resumeOnLaunch || chosen) : chosen)
                    self.forcePlayOnStart = false
                    self.pendingResume = (max(time, 0), play)
                    TabSyncService.shared.note("launch: restore \(Int(time)) s, play=\(play)")
                    // Niet spelen → YouTube-autoplay een paar seconden blokkeren (een echte klik mag wel).
                    if !play { self.holdQuiet(8); self.holdQuietUntilGesture(for: url) }
                    self.load(Self.resumeURL(url, at: self.restoredTime))
                } else { self.load(url) }
            } else { self.load(self.settings.startPage.url) }
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--show-test-notice") {
            // V17.1: 1.5 s na het starten tonen, zodat de UI-test de melding zeker ziet verschijnen
            // (bij een tragere eerste start was hij al weg voordat de test keek).
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.showNotice(.information, "Test notice", "This banner expires after five seconds.")
            }
        }
        #endif
    }

    func apply(_ updated: SettingsSnapshot) {
        let old = settings
        settings = updated
        applyNativeSettings()
        configureCompatibility()
        if old.adBlockLevel != updated.adBlockLevel || old.hideAdCards != updated.hideAdCards ||
            old.experimentalFilters != updated.experimentalFilters ||
            old.blockAds != updated.blockAds || old.blockShortsNavigation != updated.blockShortsNavigation ||
            old.blockPostsNavigation != updated.blockPostsNavigation || old.blockPremiumDestinations != updated.blockPremiumDestinations {
            filters.apply(tabSettings, to: contentController)
            showNotice(.information, "Filters updated", "Rules apply to new page loads. Reload when ready; playback is not restarted automatically.")
        }
        if updated.experimentalFilters && !old.experimentalFilters { updateExperimentalFilters() }
        if old.adBlockLevel != updated.adBlockLevel || old.blockAds != updated.blockAds || old.hideAdCards != updated.hideAdCards {
            installUserScripts()
        }
        if old.sponsorBlock != updated.sponsorBlock {
            if old.sponsorBlock.activeCategories != updated.sponsorBlock.activeCategories ||
                old.sponsorBlock.serverURL != updated.sponsorBlock.serverURL || old.sponsorBlock.enabled != updated.sponsorBlock.enabled {
                sponsorVideoID = nil; updateSponsorBlock()
            } else { pushSponsorBlock() }
        }
        if old.pipReturnTarget != updated.pipReturnTarget || old.pipReturnKeepsPlaying != updated.pipReturnKeepsPlaying ||
            old.swipeSeekSeconds != updated.swipeSeekSeconds || old.volumeStepPercent != updated.volumeStepPercent ||
            old.showControlsWhileScrubbing != updated.showControlsWhileScrubbing || old.scrubThumbnail != updated.scrubThumbnail ||
            old.arrowKeysShowControls != updated.arrowKeysShowControls || old.exitFullscreenOnPause != updated.exitFullscreenOnPause ||
            old.fullscreenOnPlay != updated.fullscreenOnPlay || old.automaticFullscreen != updated.automaticFullscreen {
            configureCompatibility()
        }
        if old.videoFit != updated.videoFit || old.pinchMode != updated.pinchMode { configureBridge() }
        if old.automaticPiP != updated.automaticPiP || old.backgroundProtection != updated.backgroundProtection ||
            old.nativeFullscreen != updated.nativeFullscreen || old.pipFallbackEnabled != updated.pipFallbackEnabled {
            configureCompatibility()
            updateBackgroundProtection()
        }
        // V17: ruimtelijke audio aan/uit → de audiosessie van iOS meteen opnieuw instellen.
        #if os(iOS)
        if old.spatialAudio != updated.spatialAudio { playbackSession.refreshSpatialAudio() }
        #endif
        if old.quality != updated.quality || old.dataSaverOnCellular != updated.dataSaverOnCellular || old.cellularQuality != updated.cellularQuality {
            requestQuality(effectiveQuality, userInitiated: old.quality != updated.quality)
        }
        if old.theaterMode != updated.theaterMode { applyTheaterCookie() }
        if old.sitePresentation != updated.sitePresentation && hasStarted {
            if pip.isActive || pip.isRequesting || isPlaying {
                pendingPresentationReload = true
                showNotice(.information, "Applies on next page", "Site presentation is deferred to avoid interrupting playback. Reload manually when ready.")
            } else { webView.reload() }
        }
    }

    private func applyNativeSettings() {
        let zoom = zoomOverride ?? settings.pageZoom
        webView.pageZoom = zoom.isFinite ? min(max(zoom, 0.5), 3) : 1
        #if os(iOS)
        webView.scrollView.pinchGestureRecognizer?.isEnabled = settings.pinchMode == .page
        #else
        webView.allowsMagnification = settings.pinchMode == .page
        if settings.pinchMode != .page { webView.magnification = 1 }
        #endif
    }

    func load(_ input: URL) {
        var url = input
        if (sitePresentationOverride ?? settings.sitePresentation) == .desktop, input.host == "m.youtube.com",
           var parts = URLComponents(url: input, resolvingAgainstBaseURL: false) {
            parts.host = "www.youtube.com"; url = parts.url ?? input
        }
        // V17: volg-parameters (utm_, fbclid, si …) uit het adres halen vóór het laden.
        if settings.stripTrackingParameters { url = TrackingParameters.clean(url) }
        lastRequestedURL = url; failedNavigationURL = nil; networkRetryCount = 0
        networkRetryTask?.cancel()
        // V34.2: een slapende tab wordt hiermee wakker; anders laadde `wake()` er daarna de oude pagina overheen.
        if isAsleep { isAsleep = false; sleepState = nil }
        if webView.url == nil { coverBlankPage() }   // V33: eerste pagina van deze tab
        loadingSoon()
        navigate { [weak self] in self?.webView.load(URLRequest(url: url, timeoutInterval: 30)) }
    }
    func goHome() { load(StartPage.home.url) }
    /// V34.2.1: de laatste tab sluiten is "naar de startpagina". De oude pagina blijft staan tot die er is; met traag internet speelde
    /// de film dus nog seconden door, en zonder internet stopte hij nooit.
    func goHomeInsteadOfClosing() {
        pauseForTabSwitch()                               // YouTube: als opdracht van jou, anders speelt de bescherming hem weer af
        webView.pauseAllMediaPlayback(completionHandler: nil)   // elke andere site, ook in een ingesloten speler
        #if DEBUG
        // V34.2.1, alleen voor tests: een startpagina die nooit antwoordt (geen of traag internet).
        if let test = UserDefaults.standard.string(forKey: "testHomeV3421").flatMap(URL.init(string:)) { load(test); return }
        #endif
        goHome()
    }
    /// V17: wordt door BrowserWorkspace ingevuld. Wordt aangeroepen als je "terug" doet terwijl er
    /// geen vorige pagina is: dan sluit de werkruimte deze tab (en toont de tab waar je vandaan kwam).
    var onCannotGoBack: (() -> Void)?
    func goBack() {
        guard canGoBack else {
            // V17: geen vorige pagina → tab sluiten (instelling "Terug sluit de tab").
            if let close = onCannotGoBack { close(); return }
            showNotice(.information, "No previous page", "This is the first page in this window."); return
        }
        navigate { [weak self] in self?.webView.goBack() }
    }
    func goForward() {
        guard canGoForward else { showNotice(.information, "No next page", "There is no forward page in this window."); return }
        navigate { [weak self] in self?.webView.goForward() }
    }
    /// V34.1: ✕ en laadbalk verschijnen zodra jij iets opent, niet pas als het webproces antwoordt.
    private var loadRequested = false
    private func loadingSoon() { loadRequested = true; if !isLoading { isLoading = true } }
    /// De ✕-knop. Ook in het korte moment vóór de lading echt begint.
    func stopLoading() {
        navigationSerial += 1; navigationTask?.cancel(); networkRetryTask?.cancel()
        loadRequested = false; leavePending = false; navigatingAway = false; webView.stopLoading()
        if isLoading { isLoading = false }
        uncover(after: 0)
    }
    /// V34.2: we zouden de pagina verlaten, maar hij bleef: terug/vooruit binnen YouTube, of een tegengehouden adres.
    /// Er komt dan geen nieuwe pagina die `navigatingAway` uitzet, en alles wat de video daarna meldde werd weggegooid
    /// (geen fullscreen, geen PiP bij tabwissel, geen bewaarde positie) tot je de pagina vernieuwde.
    private func stayedOnPage() {
        guard navigatingAway, !leavePending, !webView.isLoading else { return }
        navigatingAway = false
        refreshBridgeState()
    }
    /// De pagina krijgt nog even de tijd om volledig scherm netjes te sluiten; daarna begint de navigatie pas echt.
    private var leavePending = false
    /// Vraagt de pagina hoe het met de video staat (de brug meldt uit zichzelf alleen veranderingen).
    private func refreshBridgeState() {
        bridge("window.JoeToepBridge?.state()") { [weak self] result in
            guard case let .success(value) = result, var dictionary = value as? [String: Any] else { return }
            dictionary["event"] = "state"
            if let event = WebBridgeEvent(body: dictionary) { self?.handle(event) }
        }
    }
    private func navigate(_ action: @escaping @MainActor () -> Void) {
        prepareNavigation(); leavePending = true
        navigationSerial += 1
        let ticket = navigationSerial
        navigationTask?.cancel()
        let finish: @MainActor () -> Void = { [weak self] in
            guard let self, self.navigationSerial == ticket else { return }
            self.navigationSerial += 1
            self.navigationTask?.cancel()
            let asked = self.loadRequested
            self.loadRequested = false; self.leavePending = false
            action()
            if asked, !self.webView.isLoading { self.isLoading = false }   // V34.1: er viel niets te laden (bijv. zelfde pagina)
        }
        // V34.1: nog geen pagina, dus ook geen video om netjes te verlaten. Dit wachtte tot 0,4 s op een leeg webproces.
        guard hasPage else { finish(); return }
        // Allow native fullscreen/stage cleanup before replacing its document.
        // If the web process is unresponsive, navigation still proceeds once.
        navigationTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            finish()
        }
        webView.evaluateJavaScript("window.JoeToepMedia?.leaveForNavigation()") { _, _ in finish() }
    }
    private func prepareNavigation() {
        networkRetryTask?.cancel(); failedNavigationURL = nil
        navigatingAway = true
        macReturnTask?.cancel()
        fullscreenReturnTask?.cancel(); fullscreenReturnDeadline = nil
        automaticHandoffTask?.cancel(); pipWatchdog?.cancel(); exitTask?.cancel(); orientationTask?.cancel()
        systemFullscreenHandoff = false; endHandoff()
        #if os(macOS)
        floating.restore()
        #endif
        pip.reset(); isPlaying = false; isFullscreen = false; isVideoStage = false
        updateBackgroundProtection()
    }
    func reload() {
        pendingPresentationReload = false
        networkRetryTask?.cancel(); networkRetryCount = 0
        if let failed = failedNavigationURL { load(failed) }
        else if currentURL == nil { load(lastRequestedURL ?? settings.startPage.url) }
        else if let url = currentURL, NavigationPolicy.isPlaybackPage(url) {
            loadingSoon()
            navigationSerial += 1
            let ticket = navigationSerial
            // V11: a refresh continues the same video at the same moment.
            let go: @MainActor ([String: Any]) -> Void = { [weak self] info in
                // V34.1: al beantwoord, op ✕ getikt of intussen iets anders geopend = niet (nog eens) herladen.
                guard let self, self.navigationSerial == ticket else { return }
                let time = (info["time"] as? Double) ?? self.resumePoint(for: self.currentURL)?.time ?? 0
                let playing = (info["playing"] as? Bool) ?? self.isPlaying
                if time >= 1 {
                    self.pendingResume = (time, playing)
                    self.load(Self.url(url, at: time))
                } else { self.navigate { [weak self] in self?.webView.reloadFromOrigin() } }
            }
            webView.evaluateJavaScript("window.JoeToepMedia?.sourceInfo()") { value, _ in go(value as? [String: Any] ?? [:]) }
            // V34.1: een vastgelopen pagina antwoordt nooit; dan deed vernieuwen niets.
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(700)); go([:]) }
        }
        else { loadingSoon(); navigate { [weak self] in self?.webView.reloadFromOrigin() } }
    }

    /// V11: new tabs accept typing immediately; also used by the '/' shortcut path.
    func focusSearch() {
        // V22.2: staat er (alweer) een paneel open, zoals de zoekbalk/overlay? Dan de focus daar
        // laten — anders verdween wat je snel typte in de pagina die op de achtergrond klaar was.
        #if os(macOS)
        if EscapeStack.hasPanel(in: webView.window?.windowNumber) { return }
        #else
        if !EscapeStack.handlers.isEmpty { return }
        #endif
        #if os(iOS)
        JTAllowProgrammaticFocus(webView, 4)
        #else
        webView.window?.makeFirstResponder(webView)
        #endif
        webView.evaluateJavaScript("window.JoeToepPreferences?.focusSearch()", completionHandler: nil)
    }

    /// V11: lock/unlock can pause PiP without user intent; let the page recover that once.
    func platformTransition(_ name: String) {
        recordLifecycle("platform: " + name)
        guard pip.isActive || isFullscreen || isPlaying else { return }
        webView.evaluateJavaScript("window.JoeToepMedia?.platformTransition()", completionHandler: nil)
    }

    #if os(iOS)
    /// V11: rotating the iPhone to landscape while a video plays opens Apple fullscreen.
    func deviceOrientationChanged() {
        let orientation = UIDevice.current.orientation
        guard UIDevice.current.userInterfaceIdiom == .phone, applicationActive else { return }
        let previous = lastDeviceOrientation
        if orientation.isPortrait || orientation.isLandscape { lastDeviceOrientation = orientation }
        if orientation.isPortrait { landscapeFullscreenArmed = true }
        // V23.1: zelf naar landscape gekanteld → de automatische landscape-klem is niet meer nodig.
        if orientation.isLandscape && isVisibleTab { OrientationCoordinator.releaseFullscreenLandscapeClamp() }
        if isFullscreen && orientation.isLandscape { sawLandscapeWhileFullscreen = true }
        // V12: back to portrait after watching fullscreen in landscape: continue inline.
        if orientation == .portrait && isFullscreen && sawLandscapeWhileFullscreen && settings.exitFullscreenOnPortrait &&
            !pip.isActive && !pip.isRequesting {
            sawLandscapeWhileFullscreen = false
            recordLifecycle("portrait: leave fullscreen, keep playing")
            suppressExitPiP = true
            webView.evaluateJavaScript("window.JoeToepMedia?.exitFullscreenKeepPlaying()", completionHandler: nil)
            confirmPortraitExit(opening: false)
            return
        }
        // V34.4: rechtop gezet terwijl fullscreen nog aan het openen was: sluiten zodra hij open is.
        if orientation == .portrait, !isFullscreen, sawLandscapeWhileFullscreen, settings.exitFullscreenOnPortrait,
           let asked = rotationFullscreenAt, Date().timeIntervalSince(asked) < 3 {
            confirmPortraitExit(opening: true)
            return
        }
        if orientation.isLandscape { portraitExitTask?.cancel() }
        // V26: alleen een échte draai van rechtop naar liggend opent fullscreen — niet een herhaalde
        // landscape-melding nadat je zelf uit fullscreen ging.
        guard landscapeFullscreenArmed, !previous.isLandscape || previous == .unknown else { return }
        guard settings.fullscreenOnLandscape,
              orientation.isLandscape, isPlaying, !isFullscreen,
              !pip.isActive, !pip.isRequesting, !nativePiPActive,
              isTestMode || NavigationPolicy.isPlaybackPage(currentURL) else { return }
        recordLifecycle("landscape: enter fullscreen")
        sawLandscapeWhileFullscreen = true
        rotationFullscreenAt = Date()
        webView.evaluateJavaScript("window.JoeToepMedia?.fullscreen()", completionHandler: nil)
    }
    /// V34.4: midden in een overgang negeert iOS het verzoek om fullscreen te sluiten; je bleef dan rechtop in fullscreen hangen.
    /// Daarom kijken we of hij echt dicht is en vragen het anders opnieuw. Stopt zodra hij dicht is of je weer kantelt.
    private func confirmPortraitExit(opening: Bool) {
        portraitExitTask?.cancel()
        let document = documentID
        portraitExitTask = Task { @MainActor [weak self] in
            var wasOpen = !opening
            for step in 1...12 {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self, self.documentID == document, self.applicationActive,
                      !UIDevice.current.orientation.isLandscape, !self.pip.isActive, !self.pip.isRequesting else { return }
                if !self.isFullscreen { if wasOpen { return }; continue }
                // Was hij al open, geef het eerste verzoek dan ruim een halve tel.
                if wasOpen && step % 3 != 0 { continue }
                wasOpen = true
                self.sawLandscapeWhileFullscreen = false
                self.recordLifecycle("portrait: still fullscreen, leave again")
                self.suppressExitPiP = true
                self.webView.evaluateJavaScript("window.JoeToepMedia?.exitFullscreenKeepPlaying()", completionHandler: nil)
            }
        }
    }
    #endif

    /// Watch URL that starts at `time` (YouTube's own t= parameter), without duplicates.
    static func url(_ url: URL, at time: Double) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = (parts.queryItems ?? []).filter { $0.name != "t" && $0.name != "start" }
        if time >= 1 { items.append(URLQueryItem(name: "t", value: "\(Int(PageNumber.seconds(time).rounded(.down)))s")) }
        parts.queryItems = items.isEmpty ? nil : items
        return parts.url ?? url
    }
    /// V31.2: adres om een bewaarde video te openen. Is de positie bekend maar (bijna) nul, dan ook een oude `t=` weghalen;
    /// anders begon een afgelopen video toch weer halverwege. Onbekende positie → het adres blijft zoals het is.
    static func resumeURL(_ url: URL, at time: Double?) -> URL {
        guard let time else { return url }
        return Self.url(url, at: time >= 3 ? time : 0)
    }

    /// V11: remember where the video is so a refresh or relaunch continues there.
    private func capturePosition() {
        guard let url = currentURL, NavigationPolicy.isPlaybackPage(url) else { return }
        webView.evaluateJavaScript("window.JoeToepMedia?.sourceInfo()") { [weak self] value, _ in
            guard let self, let info = value as? [String: Any], let time = info["time"] as? Double,
                  time.isFinite, time >= 0, (info["media"] as? Bool) == true else { return }
            let duration = (info["duration"] as? Double).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
            let start = ResumeRule.start(time: PageNumber.seconds(time), duration: duration, ended: (info["ended"] as? Bool) ?? false)   // V31.2
            let point = ResumePoint(url: url, time: start, playing: (info["playing"] as? Bool) ?? false, duration: duration)
            if self.resumePoint != point { self.resumePoint = point }
        }
    }
    private func updatePositionTracking() {
        if isPlaying {
            guard positionTask == nil else { return }
            positionTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    // V18: met verbonden apparaten elke 2 s (live positie), anders elke 5 s (zuinig).
                    // V22.2: 1 s volstaat (de sync stuurt pas bij > 5 s afwijking; ontvangers rekenen
                    // zelf door) — halveert de JS-aanroepen tijdens afspelen.
                    let interval = TabSyncService.shared.peers.isEmpty ? 3.0 : 1.0
                    try? await Task.sleep(for: .seconds(interval))
                    guard !Task.isCancelled, let self else { break }
                    self.capturePosition()
                }
            }
        } else {
            positionTask?.cancel(); positionTask = nil
            capturePosition()
        }
    }

    /// V11: a PiP button that says "active" while no system window exists is repaired from the
    /// real WebKit state; if WebKit itself is stuck, the page reloads at the same moment.
    func reconcilePictureInPicture(repairStuck: Bool) {
        #if os(iOS)
        reconcileTask?.cancel()
        reconcileTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for attempt in 0..<3 {
                let mode = (try? await self.webView.evaluateJavaScript("window.JoeToepMedia?.actualPresentation()")) as? String
                let native = JTNativePiPIsActive(self.webView) || self.nativePiPActive
                let jsPiP = mode == "picture-in-picture"
                if native { if self.pip.state != .native && !self.nativePiPActive { self.pip.confirmNative() }; return }
                if !jsPiP {
                    if self.pip.state == .native { self.pip.exitNative(); self.recordLifecycle("reconcile: stale PiP button cleared") }
                    // V16.2: a repaired stale PiP lands inline; the user asked to come back fullscreen.
                    if attempt > 0 && self.applicationActive && self.isVisibleTab && self.isPlaying && !self.isFullscreen &&   // V22.2: alleen zichtbare tab
                        self.settings.pipReturnTarget != .inline {
                        self.recordLifecycle("reconcile: repaired, continue fullscreen")
                        _ = try? await self.webView.evaluateJavaScript("window.JoeToepMedia?.restoreFullscreen(true)")
                    }
                    return
                }
                // Page says PiP, WebKit shows no window: ask for inline, then re-check.
                self.recordLifecycle("reconcile: stale page PiP (attempt \(attempt))")
                _ = try? await self.webView.evaluateJavaScript("window.JoeToepMedia?.resetPiP()")
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
            }
            self.pip.reset()
            guard repairStuck, self.applicationActive else { return }
            self.recordLifecycle("reconcile: WebKit presentation stuck, reload at position")
            self.reload()
        }
        #endif
    }


    /// Is de huidige pagina YouTube? (Dan regelt mediaCompatibility.js de PiP, anders webPiP.js.)
    var isOnYouTube: Bool { NavigationPolicy.isYouTubeHost((currentURL?.host ?? "").lowercased()) }
    /// V34.2: een andere site dan YouTube, met "Picture in Picture on all websites" aan.
    var offersWebPiP: Bool { hasPage && !isOnYouTube && settings.pipOnAllSites && !isTestMode }
    func togglePictureInPicture() {
        // V17: andere websites → het algemene PiP-script kiest de beste video en start/stopt PiP.
        // evaluateJavaScript telt in WebKit als gebruikersactie, dus de site mag PiP starten.
        if !isOnYouTube && settings.pipOnAllSites && !isTestMode {
            recordLifecycle("web PiP toggle (non-YouTube site)")
            webView.evaluateJavaScript("window.JoeToepWebPiP && window.JoeToepWebPiP.toggle(); 0", completionHandler: nil)
            return
        }
        #if os(iOS)
        if nativePiPActive || nativePiP.isStarting { nativePiP.stop(); return }
        if nativePiP.isArmed && !isFullscreen && !pip.isActive && !pip.isRequesting {
            webView.evaluateJavaScript("window.JoeToepMedia?.sourceInfo()") { [weak self] value, _ in
                guard let self else { return }
                let info = value as? [String: Any] ?? [:]
                self.nativePiP.start(time: (info["time"] as? Double) ?? self.nativePiP.currentTime)
                self.diagnostic = "Native PiP requested (button)"
            }
            return
        }
        #endif
        if pip.state == .floating {
            #if os(macOS)
            floating.restore()
            #endif
            return
        }
        webView.evaluateJavaScript("window.JoeToepMedia?.actualPresentation()") { [weak self] value, _ in
            guard let self else { return }
            let active = (value as? String) == "picture-in-picture" || JTNativePiPIsActive(self.webView)
            if active {
                self.suppressExitPiP = true
                self.webView.evaluateJavaScript("window.JoeToepMedia?.returnToApp('origin')", completionHandler: nil)
            } else {
                self.pipWatchdog?.cancel()
                self.pip.reset()
                self.webView.evaluateJavaScript("window.JoeToepMedia?.cancelHandoff()", completionHandler: nil)
                self.requestPictureInPicture(reason: .manual)
            }
        }
    }

    private var resetPiPTask: Task<Void, Never>?
    private var resettingPiP = false
    func resetPictureInPicture() {
        #if os(iOS)
        if nativePiPActive || nativePiP.isStarting || (nativePiP.isArmed && !isFullscreen && !pip.isActive) {
            nativeResetTask?.cancel()
            let wasActive = nativePiPActive || nativePiP.isStarting
            if wasActive { nativePiP.stop() }
            nativeResetTask = Task { @MainActor [weak self] in
                // Let AVKit finish returning, then rebuild the presenter from the live web video.
                try? await Task.sleep(for: .milliseconds(wasActive ? 900 : 100))
                guard !Task.isCancelled, let self else { return }
                self.nativePiP.disarm()
                self.refreshNativeShadow { [weak self] armed in
                    guard let self, armed else { return }
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(350))
                        guard let self, !Task.isCancelled else { return }
                        self.nativePiP.start(time: self.nativePiP.currentTime)
                    }
                }
            }
            showNotice(.information, "Picture in Picture reset", "The video keeps its position.")
            return
        }
        #endif
        resetPiPTask?.cancel(); resettingPiP = true
        pipWatchdog?.cancel(); automaticHandoffTask?.cancel()
        exitTask?.cancel(); fullscreenReturnTask?.cancel(); fullscreenReturnDeadline = nil
        systemFullscreenHandoff = false; suppressExitPiP = true
        pip.reset(); endHandoff()
        resetPiPTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.resettingPiP = false }
            _ = try? await self.webView.evaluateJavaScript("window.JoeToepMedia?.resetPiP()")
            // Allow the existing AVKit presentation to finish returning before re-entry.
            for _ in 0..<8 {
                guard !Task.isCancelled else { return }
                let state = try? await self.webView.evaluateJavaScript("window.JoeToepMedia?.actualPresentation()")
                if (state as? String) != "picture-in-picture" && !JTNativePiPIsActive(self.webView) {
                    _ = try? await self.webView.evaluateJavaScript("window.JoeToepMedia?.remoteAction('play')")
                    self.pip.reset()
                    self.requestPictureInPicture(reason: .manual)
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
            // WebKit kept a PiP presentation without a window: repair from the real state.
            self.reconcilePictureInPicture(repairStuck: true)
        }
    }
    func showVideoAirPlay() {
        webView.evaluateJavaScript("window.JoeToepMedia?.showVideoAirPlay()") { [weak self] result, _ in
            guard let self else { return }
            if (result as? String) != "requested" {
                self.showNotice(.information, "Video AirPlay", "Start a video first, then choose a video-capable AirPlay receiver.")
            }
        }
    }

    private var fullscreenRetryVideo = 0   // V31
    private func recordLifecycle(_ event: String) {
        #if DEBUG
        NSLog("V10PiP %@", event)
        #endif
        lifecycleEvents.append("\(Int(Date().timeIntervalSince1970 * 1000)) \(event)")
        if lifecycleEvents.count > 16 { lifecycleEvents.removeFirst(lifecycleEvents.count - 16) }
        if isTestMode { lifecycleTail = lifecycleEvents.suffix(12).joined(separator: " | ") }
    }

    func applicationWillDeactivate() {
        recordLifecycle("inactive")
        capturePosition()
        applicationActive = false
        fullscreenReturnTask?.cancel()
        guard !leavingEpisode else { return }
        leavingEpisode = true
        attemptedAutomaticInEpisode = false
        exitTask?.cancel()
        orientationTask?.cancel()
        updateBackgroundProtection()
        // Lock, Control Center and transient deactivation must not restart an established
        // native session or re-arm automatic pause recovery.
        if pip.state == .native { return }
        #if os(iOS)
        if nativeOwnsAutomaticPiP() {
            // AVKit starts the prepared native presenter itself when the app reaches the
            // background. Do not ask WebKit for an inline PiP that it cannot start now.
            attemptedAutomaticInEpisode = true
            recordLifecycle("inactive: native presenter armed (possible=\(nativePiP.isPossible))")
            syncNativeShadow()
            return
        }
        #endif
        // V23: ook als je de kijkpagina verliet terwijl de video doorspeelt (miniplayer/startpagina).
        guard settings.automaticPiP,
              isFullscreen || isTestMode || NavigationPolicy.isPlaybackPage(currentURL) || leftPlayerWhilePlaying, !pip.isActive else { return }
        #if os(macOS)
        // V18: met meerdere schermen eerst kijken WAAR de nieuwe app staat. Een tel wachten zodat
        // macOS de nieuwe app en haar venster al vooraan heeft gezet.
        if settings.smartMultiMonitorPiP && NSScreen.screens.count > 1 && !isTestMode {
            attemptedAutomaticInEpisode = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                self?.decideMultiMonitorPiP(target: ScreenFocusMonitor.screenID(of: NSWorkspace.shared.frontmostApplication))
            }
            return
        }
        #endif
        attemptedAutomaticInEpisode = true
        requestPictureInPicture(reason: .appSwitch)
    }

    #if os(macOS)
    /// V18: het scherm van JoeToep's eigen venster (nil als het venster er (nog) niet is).
    /// WebKit's element-fullscreen gebruikt een eigen venster; daarom het voorste zichtbare venster
    /// van JoeToep (dat is het fullscreen-venster als de video fullscreen speelt).
    private var ownScreenID: String? {
        let front = NSApp.orderedWindows.first { $0.isVisible && $0.screen != nil && $0.frame.width > 200 }
        return ScreenFocusMonitor.id(of: front?.screen ?? webView.window?.screen)
    }

    /// V18: start PiP alleen als de nieuwe app op JoeToep's scherm staat. Anders blijft de video
    /// fullscreen doorspelen en letten we op: komt er LATER een app op ons scherm, dán PiP.
    private func decideMultiMonitorPiP(target: String?) {
        guard !applicationActive, !pip.isActive, !pip.isRequesting else { screenFocus.stop(); return }
        let start = MultiMonitorPiPPolicy.shouldStartPiP(screenCount: NSScreen.screens.count,
                                                         joeToepScreen: ownScreenID, targetScreen: target,
                                                         enabled: settings.smartMultiMonitorPiP)
        if start {
            screenFocus.stop()
            recordLifecycle("multi-monitor: same screen -> PiP")
            requestPictureInPicture(reason: .appSwitch)
        } else {
            recordLifecycle("multi-monitor: other screen -> keep playing")
            screenFocus.start { [weak self] screen in self?.decideMultiMonitorPiP(target: screen) }
        }
    }
    #endif

    func applicationWillEnterForeground() {
        recordLifecycle("will-enter-foreground")
        foregroundReturn.willEnterForeground()
    }

    func applicationDidEnterBackground() {
        recordLifecycle("background")
        applicationActive = false
        updateBackgroundProtection()
        // Rescue a lifecycle notification arriving before the first playing snapshot.
        // Never duplicate an active/in-flight request and never start a paused video.
        #if os(iOS)
        scheduleNativeShadowSuspension()
        if nativeOwnsAutomaticPiP() || nativePiPActive { return }
        #endif
        guard settings.automaticPiP, !attemptedAutomaticInEpisode, !pip.isActive, !pip.isRequesting,
              isTestMode || NavigationPolicy.isPlaybackPage(currentURL) || leftPlayerWhilePlaying else { return }   // V23
        attemptedAutomaticInEpisode = true
        requestPictureInPicture(reason: .appSwitch)
    }

    func applicationDidActivate() {
        recordLifecycle("active")
        #if os(macOS)
        screenFocus.stop()
        #endif
        applicationActive = true; leavingEpisode = false
        if isVisibleTab { recoverWebProcessIfNeeded() }
        #if os(iOS)
        // V29.3.2: een op de achtergrond stil losgelaten landscape-klem nu laten gelden.
        if isVisibleTab { OrientationCoordinator.refreshSupportedOrientations() }
        if isVisibleTab && !isFullscreen {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.applicationActive, !self.isFullscreen else { return }
                OrientationCoordinator.ensurePortraitIfNeeded()   // V30
            }
        }
        playbackSession.reviewHold()   // V31.1
        #endif
        if settings.automaticFullscreen && !pip.isActive && !pip.isRequesting {
            fulfillAutomaticFullscreen()
        }
        #if os(iOS)
        // Native presenters and Control Center also emit active notifications.
        // Only a real background -> foreground transition may dismiss PiP.
        let shouldReturn = foregroundReturn.consumeActivation()
        if !shouldReturn {
            recordLifecycle("transient activation: preserve PiP")
            updateBackgroundProtection()
            restoreFullscreenAfterPiPIfNeeded()
            return
        }
        #endif
        automaticHandoffTask?.cancel(); systemFullscreenHandoff = false
        endHandoff(); updateBackgroundProtection()
        attemptedAutomaticInEpisode = false
        #if os(iOS)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2200))
            self?.reconcilePictureInPicture(repairStuck: false)
        }
        nativeSuspendTask?.cancel()
        if nativePiPActive || nativePiP.isStarting {
            if !settings.keepPiPOnReturn { recordLifecycle("return: stop native PiP"); nativePiP.stop() }
            return
        }
        refreshNativeShadow()
        #endif
        suppressExitPiP = true
        if pip.isRequesting {
            bridge("window.JoeToepBridge?.cancelRequest(\(pip.serial))")
            pipWatchdog?.cancel(); pip.reset()
        }
        // Restore the existing video without rebuilding or reloading the web view.
        if !settings.keepPiPOnReturn {
            #if os(macOS)
            if isFloating { floating.restore() }
            // V22.2: verborgen tab → eerst tonen, dan gewoon terug (anders speelde hij onzichtbaar verder).
            if isVisibleTab { webView.evaluateJavaScript("window.JoeToepMedia?.returnToApp('origin')", completionHandler: nil) }
            else {
                onWantsSelection?()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self else { return }
                    let script = self.isVisibleTab ? "window.JoeToepMedia?.returnToApp('origin')" : "window.JoeToepMedia?.returnToApp(false)"
                    self.webView.evaluateJavaScript(script, completionHandler: nil)
                }
            }
            #else
            // V12: when the PiP window's own return button was used, AVKit is already animating
            // back into fullscreen; a second request made the video jump. Only if PiP is still
            // showing after that animation (return via the app icon) do we bring it back.
            // V16.2: the system's restore animation (PiP window button) takes ~1 s and the page
            // reports PiP until it ends; stepping in during it left WebKit in a stale PiP state
            // (then inline). Watch the page: if PiP ends by itself, the system is restoring and we
            // stay out. Only if PiP is still showing after 1.2 s (return via the app icon) do we
            // bring the video back ourselves.
            // V22.2: verborgen tab in PiP → eerst zichtbaar maken.
            if !isVisibleTab { onWantsSelection?() }
            returnFromPiPTask?.cancel()
            returnFromPiPTask = Task { @MainActor [weak self] in
                var waited = 0
                while waited < 1200 {
                    try? await Task.sleep(for: .milliseconds(150)); waited += 150
                    guard !Task.isCancelled, let self, self.applicationActive else { return }
                    let mode = (try? await self.webView.evaluateJavaScript("window.JoeToepMedia?.actualPresentation()")) as? String
                    guard mode == "picture-in-picture" || JTNativePiPIsActive(self.webView) else { return }
                }
                guard !Task.isCancelled, let self, self.applicationActive else { return }
                self.recordLifecycle("return via app icon: bring video back from PiP")
                // V22.2: verborgen tab → inline terug, nooit fullscreen.
                let script = self.isVisibleTab ? "window.JoeToepMedia?.returnToApp('origin')" : "window.JoeToepMedia?.returnToApp(false)"
                _ = try? await self.webView.evaluateJavaScript(script)
            }
            #endif
        }
        restoreFullscreenAfterPiPIfNeeded()
        if settings.pipFallbackEnabled && pip.lastFailure != nil && videoID != 0 { showPiPFallback() }
        refreshBridgeState()
        // V34.2: mislukte een pagina terwijl JoeToep niet in beeld was, dan nu alsnog proberen (de tab bleef zwart).
        if failedNavigationURL != nil, !webView.isLoading { retryFailedNavigationIfEligible() }
    }

    var recentLifecycle: String { lifecycleEvents.suffix(10).map { String($0.dropFirst(8)) }.joined(separator: "\n") }
    var nativePiPDiagnostic: String {
        #if os(iOS)
        "armed=\(nativePiP.isArmed) possible=\(nativePiP.isPossible) active=\(nativePiPActive) last=\(nativePiP.lastEvent)"
        #else
        "n/a"
        #endif
    }

    #if os(iOS)
    private func configureNativePiP() {
        nativePiP.attach(to: webView)
        nativePiP.onWillStart = { [weak self] in
            guard let self else { return }
            self.nativePiPWasFullscreen = self.isFullscreen
            self.nativePiPActive = true
            self.recordLifecycle("native PiP will start")
            self.diagnostic = "Native PiP starting"
            // Exactly one audible player: silence the web video (no user-pause intent).
            self.webView.evaluateJavaScript("window.JoeToepMedia?.nativeHandoff()", completionHandler: nil)
        }
        nativePiP.onDidStart = { [weak self] in
            self?.recordLifecycle("native PiP active")
            self?.diagnostic = "System PiP active (native presenter)"
        }
        nativePiP.onStop = { [weak self] time, playing, reason in
            guard let self else { return }
            self.nativePiPActive = false
            self.recordLifecycle("native PiP stopped \(reason == .restore ? "restore" : "closed") t=\(Int(time)) playing=\(playing)")
            self.diagnostic = reason == .restore ? "Returned from native PiP" : "Native PiP closed"
            let play = playing
            let safeTime = time.isFinite ? time : -1
            self.webView.evaluateJavaScript("window.JoeToepMedia?.nativeReturn(\(safeTime), \(play), \(reason == .restore))", completionHandler: nil)
            self.refreshNativeShadow()
        }
        nativePiP.onRestoreRequested = { [weak self] time, playing in
            // V22.2: verborgen tab → geen fullscreen bij terugkeer uit PiP.
            guard let self else { return 0 }
            // V22.2: verborgen tab → eerst tonen; dan inline terug (geen fullscreen-sprong).
            if !self.isVisibleTab { self.onWantsSelection?(); return 0 }
            guard self.nativePiPWasFullscreen || self.settings.automaticFullscreen else { return 0 }
            let t = time.isFinite ? time : -1
            self.recordLifecycle("native PiP restore → straight to fullscreen")
            self.webView.evaluateJavaScript("(()=>{const v=document.querySelector('video.html5-main-video')||document.querySelector('video');if(!v)return 0;try{if(\(t)>=0&&Math.abs(v.currentTime-\(t))>0.3)v.currentTime=\(t)}catch(_){}\(playing ? "v.play()?.catch(()=>{});" : "")try{if(v.webkitSetPresentationMode)v.webkitSetPresentationMode('fullscreen');else v.webkitEnterFullscreen()}catch(_){}return 1})()", completionHandler: nil)
            return 0.35
        }
        nativePiP.onFailure = { [weak self] message in
            guard let self else { return }
            self.nativePiPActive = false
            self.recordLifecycle("native PiP failure: " + message)
            self.diagnostic = String(("Native PiP: " + message).prefix(220))
            self.webView.evaluateJavaScript("window.JoeToepMedia?.setNativeOwner(false)", completionHandler: nil)
        }
    }

    /// True when the inline video is covered by the prepared native presenter.
    private func nativeOwnsAutomaticPiP() -> Bool {
        appleStreamingEngine && settings.automaticPiP && nativePiP.isArmed && nativePiP.isPossible &&
            !isFullscreen && !pip.isActive && !pip.isRequesting && isPlaying
    }

    /// Arm/disarm the native presenter from the live web video (event-driven, no polling).
    private func refreshNativeShadow(_ completion: ((Bool) -> Void)? = nil) {
        guard appleStreamingEngine, !nativePiPActive else { completion?(false); return }
        webView.evaluateJavaScript("window.JoeToepMedia?.sourceInfo()") { [weak self] value, _ in
            guard let self, !self.nativePiPActive else { completion?(false); return }
            let info = value as? [String: Any] ?? [:]
            let url = (info["url"] as? String).flatMap(URL.init(string:))
            let media = (info["media"] as? Bool) ?? false
            let wireless = (info["wireless"] as? Bool) ?? false
            let fullscreen = (info["fullscreen"] as? Bool) ?? false
            let playing = (info["playing"] as? Bool) ?? false
            let time = (info["time"] as? Double) ?? 0
            guard let url, media, !wireless else {
                if self.nativePiP.isArmed {
                    self.nativePiP.disarm(); self.nativeSyncTask?.cancel()
                    self.webView.evaluateJavaScript("window.JoeToepMedia?.setNativeOwner(false)", completionHandler: nil)
                }
                if (info["blob"] as? Bool) == true { self.diagnostic = "Native PiP unavailable: MediaSource stream" }
                self.recordLifecycle("native: not armed url=\(url != nil) media=\(media) wireless=\(wireless) blob=\((info["blob"] as? Bool) ?? false)")
                completion?(false); return
            }
            if !self.nativePiP.isArmed { self.recordLifecycle("native: arm \(url.host ?? "?") \(url.pathExtension)") }
            self.nativePiP.arm(url: url, time: time, playing: playing && self.applicationActive, userAgent: info["ua"] as? String)
            self.nativePiP.setAutomaticAllowed(self.settings.automaticPiP && !fullscreen)
            self.webView.evaluateJavaScript("window.JoeToepMedia?.setNativeOwner(\(!fullscreen))", completionHandler: nil)
            self.startNativeSync()
            completion?(true)
        }
    }

    private func syncNativeShadow() {
        webView.evaluateJavaScript("window.JoeToepMedia?.sourceInfo()") { [weak self] value, _ in
            guard let self, let info = value as? [String: Any], !self.nativePiPActive else { return }
            self.nativePiP.follow(time: (info["time"] as? Double) ?? 0, playing: (info["playing"] as? Bool) ?? false)
        }
    }

    /// Low-frequency drift correction while visible; stops when disarmed or backgrounded.
    private func startNativeSync() {
        guard nativeSyncTask == nil || nativeSyncTask?.isCancelled == true else { return }
        nativeSyncTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self, self.nativePiP.isArmed else { break }
                if self.applicationActive && !self.nativePiPActive { self.syncNativeShadow() }
            }
            self?.nativeSyncTask = nil
        }
    }

    /// Locked screen / audio-only background: the silent shadow need not keep decoding.
    private func scheduleNativeShadowSuspension() {
        nativeSuspendTask?.cancel()
        guard nativePiP.isArmed else { return }
        nativeSuspendTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, !self.applicationActive,
                  !self.nativePiPActive, !self.nativePiP.isStarting else { return }
            self.nativePiP.suspendShadow()
            self.recordLifecycle("background without PiP: shadow paused")
        }
    }
    #endif

    private func requestPictureInPicture(reason: PiPStateMachine.Reason) {
        guard let token = pip.begin(reason) else { return }
        exitTask?.cancel()
        orientationTask?.cancel()
        fallbackToken = nil
        beginHandoff()
        playbackSession.prepareForPictureInPicture()
        diagnostic = "PiP request · \(reason.rawValue)"
        // Start before JS evaluation: a suspended web process may never call back.
        startPiPWatchdog(token)
        if reason != .appSwitch {
            webView.evaluateJavaScript("window.JoeToepMedia?.prepareHandoff(false)", completionHandler: nil)
        }
        updateBackgroundProtection()
        let script = reason == .appSwitch ? "window.JoeToepMedia?.beginAutomaticHandoff()" : "window.JoeToepMedia?.enterPiP()"
        webView.evaluateJavaScript(script) { [weak self] value, _ in
            guard let self, self.pip.state == .requesting(token) else { return }
            let status = (value as? [String: Any])?["status"] as? String
            self.recordLifecycle("request result: \(String(describing: value)); native=\(JTNativePiPIsActive(self.webView))")
            if status == "active" { self.confirmNativePiP(); return }
            if status == "requested" { return }
            if status == "paused" || status == "skipped" || status == "inline-background" || status == "native-owner" {
                self.pip.reset(); self.pipWatchdog?.cancel(); self.endHandoff(); self.updateBackgroundProtection(); return
            }
            if status == "system-fullscreen" {
                // Apple fullscreen owns automatic PiP (AVKit starts it when the app leaves).
                // A second page request during that transition made WebKit wait ~5 s for
                // isPictureInPicturePossible and then tear the running PiP window down.
                self.systemFullscreenHandoff = true
                self.pipWatchdog?.cancel()
                self.pip.reset()
                self.automaticHandoffTask?.cancel()
                self.automaticHandoffTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, let self else { return }
                    self.systemFullscreenHandoff = false
                    self.endHandoff()
                }
                self.recordLifecycle("system fullscreen owns automatic PiP")
                return
            }
            #if os(macOS)
            let nativeResult = JTStartNativePiP(self.webView)
            if nativeResult == 1 { self.confirmNativePiP(); return }
            if nativeResult == 2 { self.diagnostic = "Native Mac PiP requested"; return }
            #endif
            self.requestBridgePiP(token)
        }
    }

    private func requestBridgePiP(_ token: Int) {
        bridge("window.JoeToepBridge?.requestPiP(\(token))") { [weak self] result in
            guard let self, self.pip.state == .requesting(token) else { return }
            switch result {
            case let .success(value):
                let data = (value as? [String: Any]) ?? [:]
                switch data["status"] as? String {
                case "active": self.confirmNativePiP()
                case "requested", "busy": break
                default:
                    self.handlePiPFailure(token, message: (data["message"] as? String) ?? (data["status"] as? String) ?? "Bridge not ready")
                }
            case let .failure(error): self.handlePiPFailure(token, message: error.localizedDescription)
            }
        }
    }

    private func startPiPWatchdog(_ token: Int) {
        pipWatchdog?.cancel()
        pipWatchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self, self.pip.state == .requesting(token) else { return }
            if JTNativePiPIsActive(self.webView) { self.confirmNativePiP(); return }
            // Evaluate no additional JS on timeout: that callback could also be suspended.
            self.handlePiPFailure(token, message: "No native PiP confirmation")
        }
    }

    private func tryPagePiPFallback(_ token: Int) -> Bool {
        guard settings.pipFallbackEnabled, fallbackToken != token, videoID != 0 else { return false }
        fallbackToken = token
        diagnostic = "Direct video PiP fallback requested"
        startPiPWatchdog(token)
        #if os(macOS)
        // A standardized request may reject asynchronously. Do not just repeat
        // that same route after its watchdog: try the native/prefixed path instead.
        let nativeResult = JTStartNativePiP(webView)
        if nativeResult == 1 { confirmNativePiP(); return true }
        if nativeResult == 2 { return true }
        requestBridgePiP(token)
        #else
        webView.evaluateJavaScript("window.JoeToepMedia?.enterPiP()") { [weak self] value, error in
            guard let self, self.pip.state == .requesting(token) else { return }
            let status = (value as? [String: Any])?["status"] as? String
            self.recordLifecycle("request result: \(String(describing: value)); native=\(JTNativePiPIsActive(self.webView))")
            if status == "active" { self.confirmNativePiP() }
            else if status != "requested" {
                self.handlePiPFailure(token, message: error?.localizedDescription ?? status ?? "Page fallback unavailable")
            }
        }
        #endif
        return true
    }

    private func beginHandoff() {
        #if os(iOS)
        guard handoffTaskID == .invalid else { return }
        handoffTaskID = UIApplication.shared.beginBackgroundTask(withName: "PiP handoff") { [weak self] in
            Task { @MainActor [weak self] in self?.endHandoff() }
        }
        #endif
    }

    private func releaseHandoffAfterSettling() {
        #if os(iOS)
        guard UIDevice.current.userInterfaceIdiom == .phone, !applicationActive,
              handoffTaskID != .invalid, handoffReleaseTask == nil else { return }
        handoffReleaseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.endHandoff()
        }
        #endif
    }

    private func endHandoff() {
        handoffReleaseTask?.cancel(); handoffReleaseTask = nil
        #if os(iOS)
        guard handoffTaskID != .invalid else { return }
        let identifier = handoffTaskID
        handoffTaskID = .invalid
        UIApplication.shared.endBackgroundTask(identifier)
        #endif
    }

    private func confirmNativePiP() {
        pipWatchdog?.cancel(); exitTask?.cancel()
        orientationTask?.cancel()
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone && !applicationActive {
            releaseHandoffAfterSettling()
        } else { endHandoff() }
        #else
        endHandoff()
        #endif
        #if os(macOS)
        if floating.isVisible { floating.restore() }
        #endif
        pip.confirmNative()
        systemFullscreenHandoff = false
        automaticHandoffTask?.cancel()
        updateBackgroundProtection()
        diagnostic = "System PiP active"
    }

    private func handlePiPFailure(_ token: Int, message: String) {
        guard pip.state == .requesting(token) else { return }
        if JTNativePiPIsActive(webView) { confirmNativePiP(); return }
        #if os(iOS)
        // After deactivation any further page request is refused by AVKit and only disrupts.
        let futile = pip.reason == .appSwitch && !applicationActive
        if !futile && tryPagePiPFallback(token) { return }
        #else
        if tryPagePiPFallback(token) { return }
        #endif
        let reason = pip.reason
        guard pip.fail(token, message: message) else { return }
        pipWatchdog?.cancel()
        endHandoff()
        updateBackgroundProtection()
        bridge("window.JoeToepBridge?.cancelRequest(\(token))")
        webView.evaluateJavaScript("window.JoeToepMedia?.cancelHandoff()", completionHandler: nil)
        recordLifecycle("failure: " + message)
        diagnostic = String(("PiP: " + message).prefix(220))
        #if os(macOS)
        if settings.macFloatingFallback && isFullscreen && (isPlaying || videoID != 0) {
            floatingAfterFullscreen = true
            bridge("window.JoeToepBridge?.exitFullscreen()")
            return
        }
        if settings.macFloatingFallback && !isFullscreen && (isPlaying || videoID != 0) &&
            (reason == .manual || !applicationActive || reason == .fullscreenExit) &&
            floating.show(webView) {
            pip.confirmFloating()
            diagnostic = "Floating mini-player (system PiP unavailable)"
            return
        }
        #endif
        // V29: PiP voor een tabwissel lukte niet (PiP uit in iOS, of geweigerd) → niet onzichtbaar doorspelen in een
        // verborgen tab, en geen noodknop tonen in een tab die je niet ziet.
        if Date().timeIntervalSince(tabSwitchPiPAt) < 8 {
            tabSwitchPiPAt = .distantPast
            if !isVisibleTab {
                uncoverNewTab()   // V34.1
                #if os(iOS)
                // V34: de minispeler laat zien wat er speelt, dus het geluid mag gewoon doorgaan.
                if PhoneNowPlaying.isAvailable { recordLifecycle("tab-switch PiP failed: keep playing in mini player"); return }
                #endif
                recordLifecycle("tab-switch PiP failed: pause hidden tab")
                if isPlaying { pauseForTabSwitch() }
                return
            }
        }
        if reason == .manual {
            if settings.pipFallbackEnabled { showPiPFallback() }
            showNotice(.warning, "Use the video's direct PiP button", "The direct fallback provides a real webpage tap. Fullscreen also opens Apple's video controls.")
        }
        // Automatic failures stay in Diagnostics instead of showing repetitive pop-ups.
    }

    private func restoreMacAfterPiP() {
        #if os(macOS)
        guard settings.activateMacOnPiPExit, !applicationActive, !navigatingAway, !isHandingOver else { return }
        macReturnTask?.cancel()
        let expectedDocument = documentID
        let expectedVideo = videoID
        macReturnTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self, self.settings.activateMacOnPiPExit, !self.applicationActive, !self.navigatingAway,
                  !self.pip.isActive, !self.pip.isRequesting, self.documentID == expectedDocument,
                  self.videoID == expectedVideo, expectedVideo != 0 else { return }
            guard !JTNativePiPIsActive(self.webView), let window = self.webView.window else { return }
            // Do not wait for another JS response from a background/suspended page.
            // The preceding native-exit snapshot already confirmed the transition.
            // WebKit gives no return-vs-close reason, so this opt-out preference
            // also brings the window forward after X/close, even while paused.
            window.deminiaturize(nil)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            self.recordLifecycle("Mac PiP return: activate existing window")
        }
        #endif
    }

    #if os(iOS)
    /// V16.2: the PiP window's return button must end in fullscreen. If the system lands the
    /// still-playing video inline (seen on iOS 27 under load), bring it to fullscreen once.
    /// Closing PiP with ✕ pauses the video, so that never qualifies; JS also checks the
    /// return target and a tab hand-over.
    private func schedulePiPReturnSafetyNet() {
        pipReturnSafetyTask?.cancel()
        let expectedVideo = videoID
        pipReturnSafetyTask = Task { @MainActor [weak self] in
            for delay in [700, 1500] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self else { return }
                guard self.isVisibleTab else { return }   // V22.2: verborgen tab → geen fullscreen
                guard UIApplication.shared.applicationState == .active, !self.navigatingAway,
                      self.videoID == expectedVideo, expectedVideo != 0, self.isPlaying,
                      !self.isFullscreen, !self.pip.isActive, !self.pip.isRequesting,
                      !self.nativePiPActive else { continue }
                self.recordLifecycle("PiP return landed inline: fullscreen safety net")
                self.webView.evaluateJavaScript("window.JoeToepMedia?.restoreFullscreen(true)", completionHandler: nil)
                return
            }
        }
    }
    #endif

    private func restoreFullscreenAfterPiPIfNeeded() {
        guard !isHandingOver else { return }  // V16.2.1: never for a tab that is handing over
        // V22.2: een verborgen tab gaat na PiP nooit fullscreen.
        guard applicationActive, isVisibleTab, let deadline = fullscreenReturnDeadline,
              deadline > Date(), !pip.isActive, !pip.isRequesting else { return }
        fullscreenReturnDeadline = nil
        fullscreenReturnTask?.cancel()
        let expectedDocument = documentID
        let expectedVideo = videoID
        // V17: animaties uit → meteen (0 ms); snelle overgangen → 120 ms; anders 650 ms.
        let delay = settings.animationsOff ? 0 : (settings.instantTransitions ? 60 : 320)
        fullscreenReturnTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled, let self, self.applicationActive, self.isVisibleTab,
                  !self.navigatingAway, self.documentID == expectedDocument,
                  self.videoID == expectedVideo, expectedVideo != 0,
                  !self.pip.isActive, !self.pip.isRequesting, !self.isFullscreen else { return }
            self.recordLifecycle("restore fullscreen after PiP")
            #if os(iOS)
            OrientationCoordinator.expectFullscreen()   // V24: liggend vanaf het eerste frame
            #endif
            self.webView.evaluateJavaScript("window.JoeToepMedia?.restoreFullscreen()", completionHandler: nil)
            self.verifyFullscreenRestore(document: expectedDocument, video: expectedVideo, attempt: 1)
        }
    }

    private func scheduleFullscreenExit() {
        guard !systemFullscreenHandoff && applicationActive else { return }
        exitTask?.cancel()
        // V23.1: sneller terug (was 60/140/260 ms) — alleen nog net genoeg om een korte
        // fullscreen-"flap" (YouTube die van video wisselt) niet als afsluiten te zien.
        let delay = settings.animationsOff ? 20 : (settings.instantTransitions ? 50 : 90)
        exitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled, let self, !self.isFullscreen,
                  !self.pip.isActive, !self.pip.isRequesting else { return }
            #if os(iOS)
            let autoRotate = OrientationCoordinator.autoRotateEnabled && UIDevice.current.userInterfaceIdiom == .phone
            #else
            let autoRotate = false
            #endif
            if self.settings.pipOnFullscreenExit && !self.suppressExitPiP && self.isPlaying {
                #if os(iOS)
                if autoRotate { OrientationCoordinator.endFullscreenLandscape(returnToPortrait: true) }
                #endif
                self.requestPictureInPicture(reason: .fullscreenExit)
            } else if self.applicationActive && (autoRotate || self.settings.returnToPortrait) {
                #if os(iOS)
                if autoRotate {
                    self.recordLifecycle("fullscreen closed: back to portrait")
                    OrientationCoordinator.endFullscreenLandscape(returnToPortrait: true)
                } else {
                    OrientationCoordinator.requestPortrait()
                }
                #endif
            }
            self.suppressExitPiP = false
        }
    }

    /// V11: a tab left while in element fullscreen stayed behind a "Click to Exit Full Screen"
    /// placeholder on Mac. Leave fullscreen before another tab becomes visible.
    func leaveFullscreenForTabSwitch() {
        guard isFullscreen || isVideoStage else { return }
        bridge("window.JoeToepBridge?.exitFullscreen()")
        webView.evaluateJavaScript("window.JoeToepStage?.exit()", completionHandler: nil)
        #if os(macOS)
        leaveInstantFullscreen()   // V28: niet op de pagina wachten
        #endif
    }
    /// V19.2: de nieuwe-tab-pagina ligt over deze tab heen (YouTube laadt erachter).
    @Published var showsNewTabPage = false { didSet { holdPreviews() } }

    // MARK: V18 — tab-sync
    /// true = bij de eerste keer laden de video klaarzetten maar niet starten (tab van ander apparaat).
    var syncedStartPaused = false
    #if os(iOS)
    private var horizontalLock: NSKeyValueObservation?
    private var zoomLock: NSKeyValueObservation?
    #endif
    var hasLoadedContent: Bool { hasStarted }
    /// V22: tot dit moment mag deze tab niet zelf gaan spelen (hij werd net door sync bijgewerkt).
    private(set) var syncQuietUntil = Date.distantPast
    func holdQuiet(_ seconds: Double = 15) {
        syncQuietUntil = Date().addingTimeInterval(seconds)
        webView.evaluateJavaScript("window.JoeToepMedia?.quiet(\(Int(seconds * 1000)))", completionHandler: nil)
    }
    /// V22.2: stil houden tot je zelf iets aanraakt (of JoeToep zelf laat spelen) — voor herstelde
    /// tabs die niet mogen spelen. Blijft gelden bij herladen van dezelfde video, vervalt bij een andere pagina.
    private var quietUntilGestureURL: URL?
    func holdQuietUntilGesture(for url: URL) {
        quietUntilGestureURL = url
        installUserScripts()   // V22.3: vóór het laden, zodat de pagina stil begint
        webView.evaluateJavaScript("window.JoeToepMedia?.quiet(-1)", completionHandler: nil)
    }
    func releaseQuiet() {
        if quietUntilGestureURL != nil {
            quietUntilGestureURL = nil
            installUserScripts()
            webView.evaluateJavaScript("window.JoeToepMedia?.quiet(0)", completionHandler: nil)
        }
        guard syncQuietUntil > Date() else { return }
        syncQuietUntil = .distantPast
        webView.evaluateJavaScript("window.JoeToepMedia?.quiet(0)", completionHandler: nil)
    }

    /// Een ander apparaat opende hier een andere pagina: ga er ook heen, zonder af te spelen.
    func syncNavigate(to url: URL, time: Double?) {
        if !isPlaying { holdQuiet() }
        guard hasStarted else {
            restoredURL = url; restoredTime = time; restoredPlaying = false; syncedStartPaused = true
            return
        }
        guard !isPlaying else { return }   // wat hier speelt, blijft ongestoord
        if NavigationPolicy.isPlaybackPage(url) {
            let at = max(time ?? 1, 1)
            pendingResume = (at, false)
            load(at >= 3 ? Self.url(url, at: at) : url)
        } else { load(url) }
    }

    /// Het andere apparaat speelt deze video op `time`: zet de (gepauzeerde) video hier op dezelfde plek.
    func syncPosition(_ time: Double) {
        guard time.isFinite, time >= 0 else { return }
        guard hasStarted else { restoredTime = time; return }
        guard !isPlaying else { return }
        holdQuiet(8)
        let t = String(format: "%.2f", time)
        webView.evaluateJavaScript("""
        (()=>{const v=document.querySelector('video.html5-main-video')||document.querySelector('video');
        if(!v||!v.paused||Math.abs((v.currentTime||0)-\(t))<=3)return 0;
        const p=document.getElementById('movie_player');
        window.__jtSkipFSUntil=Date.now()+2500;
        try{if(p&&p.seekTo){p.seekTo(\(t),true);if(!v.paused)p.pauseVideo&&p.pauseVideo();}else v.currentTime=\(t);}catch(_){}
        /* V22.2: seekTo op een afgelopen/gepauzeerde speler start YouTube soms opnieuw (ná deze regel).
           Ruim 1 s gepauzeerd houden — behalve als je daarna zelf iets aanraakt. */
        let touched=false;const mark=e=>{if(e.isTrusted)touched=true;};
        for(const ty of ['pointerdown','keydown','touchstart'])window.addEventListener(ty,mark,{capture:true,once:true});
        for(const d of [120,350,700,1200])setTimeout(()=>{if(touched||v.paused||window.JoeToepMedia?.userPlayIntent?.())return;try{if(p&&p.pauseVideo)p.pauseVideo();else v.pause();}catch(_){}},d);
        return 1;})()
        """, completionHandler: nil)
    }

    /// Een ander apparaat begon af te spelen: hier stoppen (PiP sluiten als die open is).
    /// V22.2: een overname die net werd ingezet weer intrekken — ook als de pagina nog laadt.
    func cancelPendingAutoplay() {
        forcePlayOnStart = false; restoredPlaying = false
        if let p = pendingResume { pendingResume = (p.time, false) }
        holdQuiet(3)   // V22.2: via holdQuiet, zodat het stil-houden een paginalaad overleeft
        pauseForRemotePlayback()
    }
    func pauseForRemotePlayback() {
        // V22.2: ook een lopend PiP-verzoek of startende native PiP telt als PiP.
        if isInPictureInPicture || isPiPRequesting || isNativePiPStarting { stopPiPAndPause(); return }
        // V34.3.1: van een andere site weet de app niet of er iets speelt; dan gewoon pauzeren (speelt er niets, dan gebeurt er niets).
        if isPlaying || (!isOnYouTube && currentURL != nil && !isAsleep) { recordLifecycle("sync: paused for other device"); pauseForTabSwitch() }
        if !isOnYouTube && currentURL != nil && !isAsleep { webView.evaluateJavaScript("window.JoeToepCreator?.toggle(false);0", completionHandler: nil) }   // ook muziek zonder beeld
    }

    /// V18 — afspeelsnelheid met één klik (knoppen in de menubalk, en de Watch).
    @Published private(set) var playbackRate: Double = 1
    func stepPlaybackRate(_ direction: Int) { askRate("rate(\(direction))", elsewhere: "speedStep(\(direction))", toast: true) }
    /// V34.3.1: YouTube heeft zijn eigen bediening (playbackControls.js); op elke andere site doet creatorTools.js hetzelfde.
    /// Eerst deden de snelheidsknoppen, de Watch en de widgets daar niets.
    private func control(_ youtube: String, elsewhere: String, completion: ((Any?) -> Void)? = nil) {
        webView.evaluateJavaScript("(()=>{const y=window.JoeToepControls,o=window.JoeToepCreator;return y?y.\(youtube):o?o.\(elsewhere):null})()") { result, _ in completion?(result) }
    }
    private var rateRequest = 0, rateAskedAt = Date.distantPast, confirmedRate = 1.0
    /// Tijdens snel tikken komen antwoorden van eerdere tikken binnen; alleen het laatste telt, anders ging er een stap verloren.
    private func askRate(_ youtube: String, elsewhere: String, shown: Double? = nil, toast: Bool = false) {
        rateRequest += 1; rateAskedAt = Date()
        let ticket = rateRequest
        if let shown { playbackRate = shown }      // meteen tonen; de pagina bevestigt hieronder
        control(youtube, elsewhere: elsewhere) { [weak self] result in
            Task { @MainActor in
                guard let self, self.rateRequest == ticket else { return }
                self.rateAskedAt = .distantPast
                guard let value = result as? Double else { self.playbackRate = self.confirmedRate; return }   // geen video op deze pagina
                self.playbackRate = value; self.confirmedRate = value
                if toast { self.showRateToast(value) }
            }
        }
    }
    /// De pagina meldt een andere snelheid, bijvoorbeeld uit YouTube's eigen menu.
    private func pageChangedRate(to value: Double) {
        guard Date().timeIntervalSince(rateAskedAt) > 2 else { return }
        confirmedRate = value
        if value != playbackRate { playbackRate = value }
    }
    /// V19.2 — wat "trekken" (pull) doet: "fullscreen" (standaard), "refresh" of "off".
    static var pullAction: String { UserDefaults.standard.string(forKey: "pullActionV192") ?? "fullscreen" }
    /// Trekken bovenaan: op een videopagina de inline speler naar fullscreen, anders verversen.
    func performPullAction() {
        switch Self.pullAction {
        case "refresh": reload()
        case "fullscreen":
            if NavigationPolicy.isPlaybackPage(currentURL) {
                recordLifecycle("pull: fullscreen")
                releaseQuiet()   // V22.2: jouw gebaar → de native fullscreen-knoppen mogen spelen
                #if os(macOS)
                enterFullscreenForHandOverIgnoringPlayState()
                #else
                openFullscreenFallback()
                #endif
            } else { reload() }
        default: break
        }
    }

    /// V19.1 overdracht: exacte huidige tijd (en pauzeer). Antwoord via completion.
    func pauseAndReportTime(_ completion: @escaping (Double?) -> Void) {
        let script = "(()=>{const p=document.getElementById('movie_player');const v=document.querySelector('video.html5-main-video')||document.querySelector('video');if(!v)return -1;const t=(p&&p.getCurrentTime)?Number(p.getCurrentTime()):v.currentTime;try{if(p&&p.pauseVideo)p.pauseVideo();else v.pause();}catch(_){v.pause();}return t;})()"
        webView.evaluateJavaScript(script) { value, _ in
            Task { @MainActor in
                let time = value as? Double
                completion(time.flatMap { $0 >= 0 ? $0 : nil })
            }
        }
    }
    /// V21 — Neem het afspelen over van een ander apparaat: meteen naar `time` en spelen.
    /// Staat dezelfde video al klaar, dan zonder herladen (dus binnen ±50 ms speelt hij).
    func takeOverPlayback(url: URL, time: Double) {
        releaseQuiet()
        let t = max(0, time)
        if hasStarted, !isAsleep, let current = currentURL, SyncDiff.sameDestination(current, url) {   // V34.2: slapend = opnieuw laden
            let s = String(format: "%.3f", t)
            webView.evaluateJavaScript("""
            (()=>{const p=document.getElementById('movie_player');const v=document.querySelector('video.html5-main-video')||document.querySelector('video');
            try{if(p&&p.seekTo){p.seekTo(\(s),true);p.playVideo&&p.playVideo();}else if(v){v.currentTime=\(s);v.play&&v.play().catch(()=>{});}}catch(_){}
            return 0;})()
            """, completionHandler: nil)
            recordLifecycle("takeover: seek+play \(s)")
        } else if hasStarted {
            pendingResume = (max(t, 1), true)
            load(t >= 3 ? Self.url(url, at: t) : url)
            recordLifecycle("takeover: load+play \(Int(t))")
        } else {
            restoredURL = url; restoredTime = t; restoredPlaying = true; syncedStartPaused = false; forcePlayOnStart = true
        }
    }
    /// V22.2: vraag de workspace om deze tab te tonen (terugkeer uit PiP van een achtergrondtab).
    var onWantsSelection: (() -> Void)?
    /// V21: deze tab moet bij het (eerste) laden meteen spelen (overname van een ander apparaat).
    var forcePlayOnStart = false
    /// V22.2: moment waarop je deze tab zelf koos (bepaalt of een herstelde video meteen speelt).
    var userActivatedAt: Date?
    /// V22.2: het webproces van deze tab is (op de achtergrond) afgesloten; herstellen zodra hij zichtbaar is.
    private(set) var needsProcessRecovery = false
    /// V22.2: deze tab is de zichtbare tab (gezet door de tabweergave).
    var isVisibleTab = false { didSet { inTabView = true; holdPreviews() } }
    /// V34.3: YouTube's gedempte voorproefjes (startpagina, zoeken) alleen in een tab die je ziet. Ze telden niet als "spelen", dus een
    /// tabwissel zette ze niet stil: een verborgen startpagina bleef beelden ophalen. Peek en losse vensters hebben geen tabweergave.
    private var inTabView = false, sentHold = false
    var holdsPreviews: Bool { showsNewTabPage || (inTabView && !isVisibleTab) }
    private func holdPreviews(newPage: Bool = false) {
        if newPage { sentHold = false }   // een verse pagina begint zonder rem
        guard documentID != nil, holdsPreviews != sentHold else { return }
        sentHold.toggle()
        webView.evaluateJavaScript("window.JoeToepMedia?.holdPreviews(\(sentHold)); 0", completionHandler: nil)
    }
    /// V22.2: tab wordt zichtbaar → applicationActive/leavingEpisode gelijkzetten met de echte
    /// app-status (een verborgen tab kreeg de activeer-meldingen mogelijk niet).
    func becameVisible() {
        #if os(iOS)
        applicationActive = UIApplication.shared.applicationState == .active
        #else
        applicationActive = NSApp.isActive
        #endif
        if applicationActive { leavingEpisode = false }
        // V22.3: deze tab had moeten spelen maar was al uit beeld toen hij klaar was (⌃Tab) → nu alsnog.
        if deferredPlay {
            deferredPlay = false
            if NavigationPolicy.isPlaybackPage(currentURL) { remoteToggleIfPaused() }
        }
    }
    private var deferredPlay = false
    /// V22.2: lege tab na een afgesloten webproces → stil herladen, gepauzeerd en zonder fullscreen.
    func recoverWebProcessIfNeeded() {
        if isAsleep { wake(); return }   // V33
        guard needsProcessRecovery, hasStarted else { return }
        needsProcessRecovery = false
        // Geen crashlus: hooguit 3 keer per 2 minuten automatisch herstellen.
        let now = Date()
        terminations = terminations.filter { now.timeIntervalSince($0) < 120 }
        guard terminations.count <= 3 else {
            explainStopped()   // V34.3.1: uitleg met een knop, in plaats van een korte melding boven een leeg vlak
            return
        }
        suppressAutoFullscreenOnce = true
        recordLifecycle("recovering web process")
        reload()
    }
    /// V33: begon de video net vanzelf weer na een alarm of telefoontje? (Eén keer op te vragen.)
    private var interruptionEndedAt: Date?
    func consumeInterruptionResume() -> Bool {
        defer { interruptionEndedAt = nil }
        return interruptionEndedAt.map { Date().timeIntervalSince($0) < 5 } ?? false
    }

    // MARK: V33 — slapen en wakker worden

    /// Zijn webproces is gestopt om geheugen vrij te geven; de tab zelf blijft staan.
    @Published private(set) var isAsleep = false { didSet { (webView as? QuietWebView)?.asleep = isAsleep } }
    /// V33: een lege webview is wit; in een donker venster gaf dat een felle flits bij het starten en wakker worden.
    /// Tot de pagina echt iets tekent ligt er een vlak in de kleur van je thema overheen.
    @Published private(set) var coversBlankPage = false
    private var coverTask: Task<Void, Never>?
    private func coverBlankPage() {
        coversBlankPage = true
        uncover(after: 35)   // vangnet; vastleggen, mislukken, stoppen en tegenhouden halen hem eerder weg (V34.1: was 4 s, dan zag je zwart)
    }
    private func uncover(after seconds: Double) {
        guard coversBlankPage else { return }
        coverTask?.cancel()
        coverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.coversBlankPage = false }
        }
    }
    private var goingToSleep = false
    /// Geschiedenis (terug/vooruit) en scrollpositie van de slapende pagina.
    private var sleepState: Any?

    /// Doet deze tab iets waardoor hij wakker moet blijven?
    var isBusyForSleep: Bool {
        isPlaying || ReaderVoice.shared.reads(self) || isInPictureInPicture || pip.isRequesting || nativePiPActive || isNativePiPStarting || isLoading || isBuffering || isFullscreen || isZapping || goingToSleep ||
            webView.cameraCaptureState != .none || webView.microphoneCaptureState != .none || !hasStarted || currentURL == nil || failedNavigationURL != nil
    }
    /// Staat er iets half ingevuld, of speelt er toch nog iets? (Zoekvelden tellen niet.)
    private static let unsavedScript = """
    (()=>{try{for(const m of document.querySelectorAll('video,audio'))if(!m.paused&&!m.ended&&!m.muted&&m.volume>0)return 2;
    const skip=e=>e.disabled||e.readOnly||e.type==='hidden'||e.type==='search'||[e.name,e.id].some(n=>/search|query|zoek|^q$/i.test(n||''))||e.closest('[role=search]');
    for(const e of document.querySelectorAll('input,textarea')){if(skip(e)||['checkbox','radio','button','submit','range','color'].includes(e.type))continue;
    if(e.value&&e.value.trim().length>2&&e.value!==e.defaultValue&&e.getClientRects().length)return 1;}
    for(const e of document.querySelectorAll('[contenteditable=""],[contenteditable="true"]'))if((e.textContent||'').trim().length>2&&e.getClientRects().length)return 1;
    }catch(_){}return 0})()
    """
    /// Zet de tab in slaap. `force` = jij vroeg erom (dan telt half ingevulde tekst niet). Geeft false als het niet kon of mocht.
    @discardableResult
    func sleep(force: Bool = false) async -> Bool {
        guard !isAsleep, !isPrivate, !isBusyForSleep, !isVisibleTab else { return false }
        let state: Int? = await withCheckedContinuation { done in
            var answered = false
            webView.evaluateJavaScript(Self.unsavedScript) { value, _ in if !answered { answered = true; done.resume(returning: value as? Int) } }
            // Een vastgelopen pagina geeft nooit antwoord; juist die mag slapen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if !answered { answered = true; done.resume(returning: nil) } }
        }
        if state == 2 || (state == 1 && !force) { return false }
        guard !isAsleep, !isBusyForSleep, !isVisibleTab else { return false }   // intussen toch geopend?
        capturePosition()
        try? await Task.sleep(for: .milliseconds(60))
        guard !isAsleep, !isBusyForSleep, !isVisibleTab else { return false }
        sleepState = webView.interactionState
        goingToSleep = true
        guard JTRestartWebContent(webView) else { goingToSleep = false; sleepState = nil; return false }
        // Meldt WebKit het stoppen niet, dan ronden we het zelf af.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.fallAsleep() }
        return true
    }
    /// V34 (iPhone/iPad): iOS start voor elke webweergave meteen een webproces van ±23 MB, ook voor tabs die je nog niet
    /// opende (de Mac wacht daarmee tot de eerste pagina). Bij twintig bewaarde tabs scheelt dat honderden MB, en daarmee
    /// blijft muziek op de achtergrond langer leven. De eerste pagina start gewoon een nieuw proces.
    /// V34.1: slapende tabs starten er geen meer (JTUseSharedProcesses); dit ruimt op als er toch een ontstond.
    @discardableResult func dropUnusedProcess() -> Bool {
        guard !hasStarted, !isVisibleTab, (webView as? QuietWebView)?.hasNoPage == true, JTWebProcessIdentifier(webView) > 0 else { return false }
        return JTRestartWebContent(webView)
    }
    private var processIsYouTube = false   // V34.1: draait deze tab al in een proces met een YouTube-pagina?
    private func fallAsleep() {
        guard goingToSleep else { return }
        goingToSleep = false; processIsYouTube = false; hasPage = false
        automaticHandoffTask?.cancel(); exitTask?.cancel(); qualityTask?.cancel(); pipWatchdog?.cancel(); positionTask?.cancel(); positionTask = nil
        endHandoff(); pip.reset(); isPlaying = false; isBuffering = false; isFullscreen = false
        documentID = nil; videoID = 0; needsProcessRecovery = false
        #if os(iOS)
        nativePiP.disarm()
        #endif
        isAsleep = true
        recordLifecycle("asleep")
        if isVisibleTab { wake() }   // net op dat moment geopend
    }
    /// Komt terug waar je was: een video gepauzeerd op dezelfde seconde, een pagina met zijn geschiedenis en scrollpositie.
    func wake(play: Bool = false) {
        guard isAsleep else { return }
        isAsleep = false
        coverBlankPage()
        let state = sleepState; sleepState = nil
        recordLifecycle("awake")
        suppressAutoFullscreenOnce = true
        if let url = currentURL, NavigationPolicy.isPlaybackPage(url) {
            let time = resumePoint(for: url)?.time ?? 0
            pendingResume = (time, play)
            if !play { holdQuiet(8); holdQuietUntilGesture(for: url) }
            load(Self.resumeURL(url, at: time))
        } else if let state {
            webView.interactionState = state
        } else if let url = currentURL { load(url) }
    }

    /// V22.1: gestart via het tab-icoon → deze keer niet automatisch fullscreen.
    var suppressAutoFullscreenOnce = false
    /// V21: kleine correctie na de overdracht — alleen spoelen als het echt verschilt (geen hapering).
    func correctPosition(_ time: Double, tolerance: Double = 0.3) {
        guard time.isFinite, time >= 0 else { return }
        let t = String(format: "%.3f", time)
        webView.evaluateJavaScript("(()=>{const p=document.getElementById('movie_player');const v=document.querySelector('video.html5-main-video')||document.querySelector('video');if(!v)return 0;const c=(p&&p.getCurrentTime)?Number(p.getCurrentTime()):v.currentTime;if(Math.abs(c-\(t))<=\(tolerance))return 0;if(p&&p.seekTo)p.seekTo(\(t),true);else v.currentTime=\(t);return 1;})()", completionHandler: nil)
    }
    /// V19.1 overdracht: spring naar precies deze tijd (zonder te pauzeren/starten).
    func seekExact(_ time: Double) {
        guard time.isFinite, time >= 0 else { return }
        let t = String(format: "%.3f", time)
        webView.evaluateJavaScript("(()=>{const p=document.getElementById('movie_player');const v=document.querySelector('video.html5-main-video')||document.querySelector('video');if(p&&p.seekTo){p.seekTo(\(t),true);}else if(v){v.currentTime=\(t);}return 0;})()", completionHandler: nil)
        recordLifecycle("handoff: seek to \(t)")
    }

    /// V19.1: exacte snelheid (knoppen klein/medium/groot, schuif, sneltoetsen).
    func setPlaybackRate(_ value: Double) {
        let clamped = min(4, max(0.1, (value * 100).rounded() / 100))
        askRate("setRate(\(clamped))", elsewhere: "speed(\(clamped))", shown: clamped)
    }
    /// V19.1: snelheid met een bepaalde stap aanpassen (+ sneller, − langzamer).
    /// V34.3.1: gerekend vanaf de echte snelheid in de pagina, niet vanaf wat de app het laatst instelde.
    func adjustPlaybackRate(by delta: Double) {
        askRate("rateBy(\(delta))", elsewhere: "speedBy(\(delta))", shown: min(4, max(0.1, ((playbackRate + delta) * 100).rounded() / 100)))
    }

    private func showRateToast(_ value: Double) {
        let text = value == floor(value) ? String(format: "%.0f×", value) : String(format: "%g×", value)
        recordLifecycle("rate \(text)")
    }
    /// Voor de Watch-afstandsbediening: spoelen en afspelen/pauzeren via dezelfde weg als de toetsen.
    func remoteSeek(by seconds: Double) {
        control("seek(\(seconds))", elsewhere: "skip(\(seconds))")
    }
    func remoteToggleIfPaused() {
        releaseQuiet()   // V22.2: een opdracht van JoeToep zelf mag altijd spelen
        if isAsleep { wake(play: true); return }   // V34.2
        webView.evaluateJavaScript("(()=>{if(!window.JoeToepControls){window.JoeToepCreator?.toggle(true);return 0}const v=document.querySelector('video');if(v&&v.paused)window.JoeToepControls.toggle();return 0})()", completionHandler: nil)
    }
    func remoteToggle() {
        releaseQuiet()
        if isAsleep { wake(play: true); return }   // V34.2
        control("toggle()", elsewhere: "toggle()")
    }

    // MARK: V18 — downloads
    /// Zoekt openlijk aangeboden media-bestanden op de pagina (video/audio met een http(s)-bron,
    /// ook <source>-varianten en <a download>-links naar mediabestanden). Geen blob:/MSE-streams.
    func findDownloadableMedia(_ completion: @escaping ([MediaSource]) -> Void) {
        let script = #"""
        (()=>{const out=[],seen=new Set();
        const add=(u,k,l)=>{try{const a=new URL(u,location.href);if(!/^https?:$/.test(a.protocol)||seen.has(a.href))return;seen.add(a.href);out.push({u:a.href,k,l});}catch(_){}};
        document.querySelectorAll('video,audio').forEach(m=>{const k=m.tagName==='AUDIO'?'audio':'video';
          const h=m.videoHeight?m.videoHeight+'p · ':'';
          if(m.currentSrc&&!m.currentSrc.startsWith('blob:'))add(m.currentSrc,k,h+(k==='audio'?'Audio':'Video'));
          m.querySelectorAll('source[src]').forEach(s=>add(s.src,k,(s.getAttribute('size')||s.getAttribute('label')||s.getAttribute('res')||'')+' '+(s.type||'').replace(/^.*\//,'').toUpperCase()));});
        document.querySelectorAll('a[href]').forEach(a=>{if(/\.(mp4|m4v|mov|webm|mp3|m4a|aac|wav|flac|ogg)(\?|$)/i.test(a.href))
          add(a.href,/\.(mp3|m4a|aac|wav|flac|ogg)(\?|$)/i.test(a.href)?'audio':'video',(a.textContent||'').trim().slice(0,40)||'File');});
        return JSON.stringify(out.slice(0,20));})()
        """#
        webView.evaluateJavaScript(script) { value, _ in
            Task { @MainActor in
                guard let text = value as? String, let data = text.data(using: .utf8),
                      let list = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] else { completion([]); return }
                completion(list.compactMap { entry in
                    guard let raw = entry["u"], let url = URL(string: raw), DownloadManager.isDownloadable(url) else { return nil }
                    let label = (entry["l"] ?? "").trimmingCharacters(in: .whitespaces)
                    return MediaSource(url: url, kind: entry["k"] == "audio" ? .audio : .video, label: label.isEmpty ? url.lastPathComponent : label)
                })
            }
        }
    }

    func pauseForTabSwitch() {
        // V17: andere sites: alle video's op die pagina pauzeren en hun PiP sluiten.
        // V34.3.1: ook als "Picture in Picture on all websites" uit staat; dan bestaat webPiP.js niet en speelde de video door.
        if !isOnYouTube && !isTestMode {
            webView.evaluateJavaScript("window.JoeToepWebPiP ? void window.JoeToepWebPiP.pauseAll() : document.querySelectorAll('video').forEach(v => v.pause()); 0", completionHandler: nil)
            return
        }
        guard isPlaying else { return }
        webView.evaluateJavaScript("window.JoeToepMedia?.remoteAction('pause')", completionHandler: nil)
    }
    func closeTab() {
        pauseForTabSwitch()
        MediaExtras.shared.forget(self)   // V34.2
        if ReaderVoice.shared.reads(self) { ReaderVoice.shared.stop() }   // V34.3
        pipWatchdog?.cancel(); exitTask?.cancel(); automaticHandoffTask?.cancel()
        fullscreenReturnTask?.cancel(); orientationTask?.cancel(); qualityTask?.cancel()
        navigationTask?.cancel(); macReturnTask?.cancel(); resetPiPTask?.cancel(); networkRetryTask?.cancel(); endHandoff()
        #if os(iOS)
        nativeSyncTask?.cancel(); nativeSuspendTask?.cancel(); nativeResetTask?.cancel()
        nativePiP.stop(); nativePiP.disarm()
        #endif
        webView.evaluateJavaScript("window.JoeToepMedia?.leaveForNavigation()", completionHandler: nil)
        webView.stopLoading()
        #if os(macOS)
        leaveInstantFullscreen()
        floating.restore()
        #endif
        webView.navigationDelegate = nil; webView.uiDelegate = nil
        contentController.removeScriptMessageHandler(forName: AppConstants.scriptMessageName, contentWorld: Self.bridgeWorld)
        contentController.removeScriptMessageHandler(forName: AppConstants.linkMessageName, contentWorld: Self.bridgeWorld)
        sponsorTask?.cancel(); historyTask?.cancel(); fullscreenVerifyTask?.cancel()
        #if os(macOS)
        fullscreenFit?.stop()
        #endif
        titleObservation = nil
    }
    func resetVideoZoom() { bridge("window.JoeToepBridge?.resetZoom()") }

    #if os(macOS)
    // MARK: V28 — directe fullscreen
    private lazy var instantFullscreen: MacInstantFullscreen = {
        let controller = MacInstantFullscreen()
        controller.leavePage = { [weak self] in self?.requestInstantFullscreenExit() }
        return controller
    }()
    private var instantFullscreenEndedAt = Date.distantPast
    var isInstantFullscreenActive: Bool { instantFullscreen.isActive }
    private func enterInstantFullscreen() {
        // Alleen de tab die je ziet; een achtergrondtab of PiP krijgt het scherm nooit.
        guard isVisibleTab, !isFloating, !pip.isActive else { requestInstantFullscreenExit(); return }
        guard !instantFullscreen.isActive else { return }
        if !instantFullscreen.enter(webView) { requestInstantFullscreenExit(); return }
        recordLifecycle("instant fullscreen on")
    }
    private func leaveInstantFullscreen() {
        guard instantFullscreen.isActive else { return }
        instantFullscreenEndedAt = Date()
        instantFullscreen.leave()
        recordLifecycle("instant fullscreen off")
    }
    private func requestInstantFullscreenExit() {
        webView.evaluateJavaScript("document.dispatchEvent(new Event('joetoep-instantfs-exit'));0", completionHandler: nil)
    }
    #endif

    /// V28: YouTube's eigen donker-voorkeur aanzetten (zie Models/YouTubeTheme.swift).
    private static func preferDarkYouTube(in store: WKHTTPCookieStore) {
        store.getAllCookies { cookies in
            let current = cookies.first { $0.name == "PREF" && $0.domain.hasSuffix("youtube.com") }
            guard let value = YouTubeTheme.darkPreference(current?.value),
                  let cookie = HTTPCookie(properties: [.domain: current?.domain ?? ".youtube.com", .path: current?.path ?? "/", .name: "PREF", .value: value,
                                                       .secure: "TRUE", .expires: Date().addingTimeInterval(365 * 86_400)]) else { return }
            store.setCookie(cookie)
        }
    }

    private func fulfillAutomaticFullscreen(extraChecks: Int = 0) {
        // V22.2: een achtergrondtab (bijv. bijgewerkt door sync) gaat NOOIT vanzelf fullscreen.
        guard isVisibleTab else { recordLifecycle("auto-fullscreen skipped: background tab"); return }
        #if os(macOS)
        let keyboard = settings.macFullscreenMode == .youtube
        let serial = navigationSerial
        // V23.1: zo snel mogelijk fullscreen; de pagina controleert zelf of de video al speelt.
        let firstWait = settings.animationsOff ? 0.0 : (settings.instantTransitions ? 0.04 : 0.1)
        DispatchQueue.main.asyncAfter(deadline: .now() + (extraChecks == 0 ? firstWait : 0.15)) { [weak self] in
            guard let self, self.navigationSerial == serial,
                  self.settings.automaticFullscreen || self.settings.fullscreenOnPlay else { return }
            // V24: kan het nú niet (app even niet actief, PiP bezig), dan het verzoek in de pagina
            // opnieuw "wapenen" — vroeger was automatische fullscreen voor die video dan verloren.
            guard self.applicationActive, !self.pip.isActive, !self.pip.isRequesting else {
                self.rearmAutomaticFullscreen("app not ready"); return
            }
            // V16.2.1: een andere tab sluit nog zijn PiP-venster voor een overdracht → max. 12× 0,15 s.
            if Self.handOverClosingUntil > Date() && extraChecks < 12 {
                self.fulfillAutomaticFullscreen(extraChecks: extraChecks + 1); return
            }
            self.webView.evaluateJavaScript("window.JoeToepPreferences?.fulfillFullscreenRequest(\(keyboard))") { [weak self] result, _ in
                guard let self, self.navigationSerial == serial else { return }
                let viaKeyboard = result as? String == "keyboard"
                let viaScript = (result as? Bool) == true
                guard viaKeyboard || viaScript else { return }   // pagina zegt: niet (meer) nodig
                guard self.applicationActive, !self.pip.isActive, !self.pip.isRequesting,
                      let window = self.webView.window else {
                    self.rearmAutomaticFullscreen("lost focus"); return
                }
                if Date().timeIntervalSince(self.lastInlineEscAt) < 2 {
                    self.recordLifecycle("auto-fullscreen skipped: Esc just pressed")
                    self.webView.evaluateJavaScript("window.JoeToepPreferences?.userTookOverFullscreen?.()", completionHandler: nil)
                    return
                }
                if viaKeyboard { self.sendYouTubeFullscreenKey(in: window) }
                self.recordLifecycle("auto-fullscreen requested")
                self.autoFullscreenRequestedAt = Date()
                self.autoFullscreenAttempt &+= 1
                self.verifyAutomaticFullscreen(serial: serial, attempt: 1, id: self.autoFullscreenAttempt)
            }
        }
        #else
        // V31: in dezelfde tel als het begin van de video opent iOS geen fullscreen-venster (de pagina denkt dan
        // van wel). Even laten spelen; de pagina controleert daarna zelf of fullscreen nog gewenst is.
        let serial = navigationSerial
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.navigationSerial == serial, self.applicationActive, self.isVisibleTab,
                  !self.pip.isActive, !self.pip.isRequesting, !self.isFullscreen else { return }
            OrientationCoordinator.expectFullscreen()   // V24
            self.webView.evaluateJavaScript("window.JoeToepPreferences?.fulfillFullscreenRequest()", completionHandler: nil)
        }
        #endif
    }

    #if os(macOS)
    /// V24: echte F-toets naar YouTube's speler (script-fullscreen zonder gebaar wordt geweigerd).
    private func sendYouTubeFullscreenKey(in window: NSWindow) {
        window.makeFirstResponder(webView)
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3) {
            webView.keyDown(with: event)
        }
    }

    /// Staat er (ergens in de app) een WebKit-fullscreen-venster open? Dan is fullscreen bezig of klaar.
    private var webKitFullscreenWindowVisible: Bool {
        NSApp.windows.contains { $0.isWebKitFullScreenWindow && $0.isVisible }
    }

    /// V24 — automatische fullscreen is nu zelfcontrolerend. Na het verzoek meet de app tot 3×
    /// (1,2 / 2,4 / 4 s) of de video écht fullscreen staat. Zo niet — en twee metingen 0,3 s na
    /// elkaar zijn het eens, en er is geen WebKit-fullscreen-venster in aanmaak (F is een aan/uit-
    /// knop: nooit sturen tijdens een overgang) — dan opnieuw. Stopt zodra de gebruiker pauzeert,
    /// een andere video kiest, PiP start of de app verlaat (dan opnieuw wapenen).
    /// V24.0.1: elke nieuwe poging krijgt een nummer. Zodra fullscreen ÉÉN keer bereikt is, of jij
    /// zelf F / Esc / dubbelklik gebruikt, of fullscreen verlaat, wordt het nummer opgehoogd en stopt
    /// de controle-ronde meteen. Daardoor kan JoeToep nooit meer zelf "terug" fullscreen gaan nadat je
    /// het verlaten hebt (in 24.0 zag de controle na jouw F/Esc "niet fullscreen" en drukte F opnieuw).
    private var autoFullscreenAttempt = 0
    /// V24.0.1: Esc tijdens de fullscreen-INGANG (animatie) negeert WebKit. Dan onthouden we hem
    /// 2 s en verlaten we fullscreen zodra het klaar is — Esc betekent altijd "eruit".
    private var pendingUserExitUntil = Date.distantPast
    private var autoFullscreenRequestedAt = Date.distantPast
    /// Esc terwijl de video nog inline stond: een automatisch verzoek dat binnen 2 s volgt, vervalt.
    private var lastInlineEscAt = Date.distantPast
    /// V25: laatste keer dat jij fullscreen zelf bediende (Esc, F, dubbelklik).
    private var lastUserFullscreenActionAt = Date.distantPast
    private var exitWatchSerial = 0
    /// V25 — fullscreen verlaten werkt ALTIJD. Was de video fullscreen toen je Esc, F of dubbelklik gaf
    /// (= eruit), dan kijkt JoeToep na 0,7 s of WebKit er ook echt uit is. Hangt het nog (WebKit midden in
    /// een overgang, YouTube's fullscreen-stand "vast", een verweesd fullscreen-venster), dan eerst via de
    /// pagina eruit (en YouTube's eigen stand gelijkzetten), en na nog 0,8 s met WebKit's eigen
    /// noodknop `closeAllMediaPresentations`. Een nieuwe toets/klik binnen die tijd breekt het af.
    private func ensureFullscreenExit(after why: String) {
        exitWatchSerial &+= 1
        let serial = exitWatchSerial
        // Esc betekent altijd "eruit" (ook tijdens de ingang); F/dubbelklik/knop alleen als hij al fullscreen stond.
        let state = webView.fullscreenState
        let wasFullscreen = why == "Esc"
            ? (isFullscreen || state != .notInFullscreen || webKitFullscreenWindowVisible)
            : (state == .inFullscreen || (isFullscreen && state != .enteringFullscreen))
        guard wasFullscreen else { return }
        let stuck: () -> Bool = { [weak self] in
            guard let self else { return false }
            return self.webView.fullscreenState == .inFullscreen || self.webKitFullscreenWindowVisible
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, serial == self.exitWatchSerial else { return }
            // Nog in een overgang? Dan even geduld (WebKit nooit halverwege onderbreken).
            if self.webView.fullscreenState == .exitingFullscreen || self.webView.fullscreenState == .enteringFullscreen {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    guard let self, serial == self.exitWatchSerial, stuck() else { return }
                    self.forceFullscreenExit(serial: serial, why: why, stuck: stuck)
                }
                return
            }
            guard stuck() else {
                // WebKit is eruit, maar staat YouTube nog in zijn fullscreen-stand? Gelijkzetten.
                self.webView.evaluateJavaScript(Self.staleYouTubeFullscreenFix, completionHandler: nil)
                return
            }
            self.forceFullscreenExit(serial: serial, why: why, stuck: stuck)
        }
    }
    private func forceFullscreenExit(serial: Int, why: String, stuck: @escaping () -> Bool) {
        recordLifecycle("fullscreen exit (\(why)) did not happen → leave via page")
        webView.evaluateJavaScript(Self.forcePageFullscreenExit, completionHandler: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, serial == self.exitWatchSerial, stuck() else { return }
            self.recordLifecycle("fullscreen still stuck → closeAllMediaPresentations")
            self.webView.closeAllMediaPresentations { }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.webView.evaluateJavaScript(Self.staleYouTubeFullscreenFix, completionHandler: nil)
            }
        }
    }
    private static let forcePageFullscreenExit = "(()=>{const d=document;try{if(d.fullscreenElement||d.webkitFullscreenElement){(d.exitFullscreen||d.webkitExitFullscreen).call(d)?.catch?.(()=>{});}}catch(_){}" +
        "try{const v=d.querySelector('video.html5-main-video')||d.querySelector('video');if(v&&v.webkitDisplayingFullscreen)v.webkitExitFullscreen();}catch(_){}" +
        "try{window.JoeToepStage&&window.JoeToepStage.exit&&window.JoeToepStage.exit();}catch(_){}return 0})()"
    /// YouTube denkt nog dat hij fullscreen is terwijl de pagina het niet meer is → laat hem opnieuw kijken.
    private static let staleYouTubeFullscreenFix = "(()=>{const d=document;if(d.fullscreenElement||d.webkitFullscreenElement)return 0;" +
        "const f=d.querySelector('ytd-watch-flexy[fullscreen]'),p=d.getElementById('movie_player');" +
        "if(!f&&!(p&&p.classList.contains('ytp-fullscreen')))return 0;" +
        "try{d.dispatchEvent(new Event('fullscreenchange'));d.dispatchEvent(new Event('webkitfullscreenchange'));}catch(_){}" +
        "return 1})()"
    func cancelAutomaticFullscreenFollowUp(_ why: String) {
        lastUserFullscreenActionAt = Date()
        fullscreenFit?.userIntervened()
        ensureFullscreenExit(after: why)
        // Alleen als JoeToep net zelf (automatisch) fullscreen aanvroeg; F of dubbelklik = jouw nieuwe keuze.
        if why == "Esc" && !isFullscreen { lastInlineEscAt = Date() }
        if why == "Esc" && !isFullscreen && Date().timeIntervalSince(autoFullscreenRequestedAt) < 2.5 {
            pendingUserExitUntil = Date().addingTimeInterval(2)
        } else if why != "Esc" { pendingUserExitUntil = .distantPast }
        autoFullscreenAttempt &+= 1
        webView.evaluateJavaScript("window.JoeToepPreferences?.userTookOverFullscreen?.()", completionHandler: nil)
        recordLifecycle("auto-fullscreen follow-up cancelled (\(why))")
    }
    private func verifyAutomaticFullscreen(serial: Int, attempt: Int, id: Int) {
        guard id == autoFullscreenAttempt else { return }
        let delays: [Double] = [1.2, 1.2, 1.6]
        guard attempt <= delays.count else {
            recordLifecycle("auto-fullscreen FAILED after \(delays.count) checks"); return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delays[attempt - 1]) { [weak self] in
            guard let self, id == self.autoFullscreenAttempt else { return }
            self.probeAutomaticFullscreen(serial: serial) { [weak self] state in
                guard let self, let state, id == self.autoFullscreenAttempt else { return }
                if state.fs || state.achieved {
                    if attempt > 1 { self.recordLifecycle("auto-fullscreen ok after retry \(attempt - 1)") }
                    return
                }
                guard state.watch, state.playing else { return }          // gebruiker pauzeerde / ging weg
                guard self.applicationActive, self.isVisibleTab, !self.pip.isActive, !self.pip.isRequesting,
                      let window = self.webView.window else { self.rearmAutomaticFullscreen("interrupted"); return }
                if self.webKitFullscreenWindowVisible || self.isFullscreen {
                    self.verifyAutomaticFullscreen(serial: serial, attempt: attempt + 1, id: id); return
                }
                // V19.3: het VENSTER is macOS-fullscreen maar de video niet → eerst het venster terug.
                if window.styleMask.contains(.fullScreen) && !window.isWebKitFullScreenWindow {
                    self.recordLifecycle("auto-fullscreen: window was fullscreen without video → reset")
                    window.toggleFullScreen(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                        guard let self, self.navigationSerial == serial, self.isPlaying,
                              let w = self.webView.window, !w.styleMask.contains(.fullScreen) else { return }
                        guard id == self.autoFullscreenAttempt else { return }
                        self.enterFullscreenForHandOverIgnoringPlayState()
                        self.verifyAutomaticFullscreen(serial: serial, attempt: attempt + 1, id: id)
                    }
                    return
                }
                // Tweede meting 0,3 s later: alleen opnieuw als het dan nog steeds niet fullscreen is.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.probeAutomaticFullscreen(serial: serial) { [weak self] again in
                        guard let self, let again, id == self.autoFullscreenAttempt, !again.fs, !again.achieved, again.watch, again.playing,
                              self.applicationActive, self.isVisibleTab, !self.pip.isActive, !self.pip.isRequesting,
                              !self.webKitFullscreenWindowVisible, !self.isFullscreen,
                              let window = self.webView.window else { return }
                        self.recordLifecycle("auto-fullscreen: retry \(attempt)")
                        switch self.settings.macFullscreenMode {
                        case .youtube: self.sendYouTubeFullscreenKey(in: window)
                        case .enhanced: self.openFullscreenFallback()
                        case .safe: self.openSafeFullscreen()
                        }
                        self.verifyAutomaticFullscreen(serial: serial, attempt: attempt + 1, id: id)
                    }
                }
            }
        }
    }

    private struct AutoFullscreenState: Decodable { let fs: Bool; let watch: Bool; let playing: Bool; let achieved: Bool }
    private func probeAutomaticFullscreen(serial: Int, _ done: @escaping @MainActor (AutoFullscreenState?) -> Void) {
        guard navigationSerial == serial else { done(nil); return }
        webView.evaluateJavaScript("window.JoeToepPreferences?.automaticFullscreenState?.()") { [weak self] value, _ in
            MainActor.assumeIsolated {
                guard let self, self.navigationSerial == serial, let text = value as? String,
                      let data = text.data(using: .utf8),
                      let state = try? JSONDecoder().decode(AutoFullscreenState.self, from: data) else { done(nil); return }
                done(state)
            }
        }
    }
    #endif

    /// V24: zet een automatisch-fullscreen-verzoek in de pagina terug, zodat het bij de volgende
    /// 'playing' (of activering van de app) opnieuw wordt geprobeerd.
    private func rearmAutomaticFullscreen(_ why: String) {
        webView.evaluateJavaScript("window.JoeToepPreferences?.rearmAutomaticFullscreen?.()") { [weak self] value, _ in
            MainActor.assumeIsolated {
                if (value as? Bool) == true { self?.recordLifecycle("auto-fullscreen re-armed (\(why))") }
            }
        }
    }

    /// V16.2.1 — step 3 of a hand-over: put THIS tab's (new) video in fullscreen.
    /// On the Mac a web page may only enter fullscreen right after a user action; a request
    /// made by a script 1–2 s later can be refused. YouTube's own "F" key handler counts as
    /// such an action, so we deliver a real key press to the web view (the same trick the
    /// automatic-fullscreen feature uses). iPhone/iPad use the Apple player request.
    /// V19.2: fullscreen ook als de video (nog) niet speelt (trekken-voor-fullscreen).
    func enterFullscreenForHandOverIgnoringPlayState() {
        guard !pip.isActive, !pip.isRequesting, !isFullscreen else { return }
        enterFullscreenCore()
    }
    func enterFullscreenForHandOver() {
        guard !pip.isActive, !pip.isRequesting, !isFullscreen, isPlaying else { return }
        enterFullscreenCore()
    }
    private func enterFullscreenCore() {
        #if os(macOS)
        switch settings.macFullscreenMode {
        case .youtube:
            // V19.1: F is een aan/uit-knop. Eerst de pagina vragen of hij al fullscreen is; alleen
            // zo niet, F sturen. (Een tweede F zette fullscreen weer uit → "theatermodus-bug".)
            let probe = "!!(document.fullscreenElement||document.webkitFullscreenElement||document.querySelector('ytd-watch-flexy')?.hasAttribute('fullscreen'))"
            webView.evaluateJavaScript(probe) { [weak self] value, _ in
                guard let self, (value as? Bool) != true, let window = self.webView.window else { return }
                window.makeFirstResponder(self.webView)                // keyboard focus → player page
                // Build a keyDown event for the letter F (keyCode 3 on every Mac keyboard layout).
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3) {
                    self.webView.keyDown(with: event)                  // YouTube toggles fullscreen
                }
            }
        case .enhanced:
            openFullscreenFallback()                                   // JoeToep's own controls
        case .safe:
            openSafeFullscreen()                                       // compatibility stage
        }
        #else
        openFullscreenFallback()
        #endif
    }

    /// V23: de kijkpagina is verlaten terwijl de video doorspeelt (YouTube's miniplayer/startpagina).
    /// Alleen een VERRUIMING van de paginacontrole — nooit een voorwaarde: de pagina beslist zelf
    /// (beginAutomaticHandoff) of er echt iets speelt.
    private var leftPlayerWhilePlaying: Bool { isPlaying && videoID != 0 }

    #if os(macOS)
    /// V23: laatste redmiddel van de fullscreen-bewaker — het fullscreen-vlak bleef te klein (oude
    /// schermmaat). Eén keer netjes uit en weer in fullscreen; de video blijft gewoon doorspelen.
    private func reenterFullscreenForFit() {
        // V25: nooit als jij fullscreen net zelf bediende (Esc/F/dubbelklik/knop): dan zou JoeToep je
        // na het verlaten weer fullscreen zetten ("fullscreen is niet te verlaten").
        guard isFullscreen, !pip.isActive, !pip.isRequesting,
              Date().timeIntervalSince(lastUserFullscreenActionAt) > 4 else { return }
        let serial = navigationSerial
        webView.evaluateJavaScript("(()=>{try{const d=document;if(d.fullscreenElement||d.webkitFullscreenElement){(d.exitFullscreen||d.webkitExitFullscreen).call(d);return 1}}catch(_){}return 0})()", completionHandler: nil)
        let asked = lastUserFullscreenActionAt
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
            guard let self, self.navigationSerial == serial, self.isVisibleTab, self.applicationActive,
                  !self.isFullscreen, !self.pip.isActive, self.lastUserFullscreenActionAt == asked else { return }
            if let w = self.webView.window, w.styleMask.contains(.fullScreen) { return }
            self.enterFullscreenForHandOverIgnoringPlayState()
        }
    }
    #endif

    func openFullscreenFallback() {
        guard !pip.isActive && !pip.isRequesting else { return }
        webView.evaluateJavaScript("window.JoeToepMedia?.fullscreen()", completionHandler: nil)
    }

    func openSafeFullscreen() {
        guard !pip.isActive && !pip.isRequesting else { return }
        webView.evaluateJavaScript("window.JoeToepStage?.enter()", completionHandler: nil)
    }

    private func updateBackgroundProtection() {
        #if os(iOS)
        // iOS: configured once in JTConfigureMedia. A live preference change during
        // lock/Home broadcasts to the web process and caused an audible skip.
        return
        #else
        let enabled = settings.backgroundProtection && !applicationActive &&
            (NavigationPolicy.isPlaybackPage(currentURL) || isTestMode || pip.isActive || isFullscreen || leftPlayerWhilePlaying) &&   // V23
            (isPlaying || pip.isActive || pip.isRequesting || systemFullscreenHandoff)
        guard enabled != visibilityProtectionApplied else { return }
        visibilityProtectionApplied = enabled
        JTSetBackgroundMediaProtection(webView, enabled)
        #endif
    }

    func showPiPFallback() {
        guard settings.pipFallbackEnabled else { return }
        webView.evaluateJavaScript("window.JoeToepMedia?.showFallback()") { [weak self] value, _ in
            if (value as? Bool) != true {
                self?.showNotice(.information, "Start a video first", "The direct PiP controls appear on the video page.")
            }
        }
    }

    func updateExperimentalFilters() {
        guard !isUpdatingFilters else { return }
        isUpdatingFilters = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isUpdatingFilters = false }
            do {
                try await self.filters.refreshExperimental()
                self.experimentalFilterStatus = self.filters.experimentalStatus
                self.filters.apply(self.tabSettings, to: self.contentController)
                self.showNotice(.success, "Experimental filters updated", "Compatible YouTube ad-card rules are ready. Reload when convenient; playback is not restarted.")
            } catch {
                self.showNotice(.warning, "Filter update failed", error.localizedDescription)
            }
        }
    }

    func copyPiPDiagnostics() {
        let base = "JoeToep \(AppConstants.version)\n\(ProcessInfo.processInfo.operatingSystemVersionString)\n" +
            "Native setup: \(mediaCompatibilityStatus)\nState: \(pip.state)\n" +
            "Playing: \(isPlaying); fullscreen: \(isFullscreen); video present: \(videoID != 0)\n" +
            "Auto PiP: \(settings.automaticPiP); protection: \(settings.backgroundProtection); fallback: \(settings.pipFallbackEnabled)\n" +
            "Last transition: \(diagnostic)\n" +
            "Engine: \(appleStreamingEngine ? "Apple HLS" : "MediaSource"); native PiP: \(nativePiPDiagnostic)\n" +
            "Lifecycle: \(lifecycleEvents.joined(separator: "; "))\n"
        webView.evaluateJavaScript("window.JoeToepMedia?.diagnostics()") { [weak self] value, _ in
            var report = base
            if let value, JSONSerialization.isValidJSONObject(value),
               let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
               let json = String(data: data, encoding: .utf8) { report += String(json.prefix(1800)) }
            #if os(iOS)
            UIPasteboard.general.string = report
            #else
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
            #endif
            self?.showNotice(.success, "Diagnostics copied", "Contains playback state and OS version, without video URLs or account data.")
        }
    }

    func showFloatingMiniPlayer() {
        #if os(macOS)
        guard !pip.isActive && !pip.isRequesting, videoID != 0 else {
            showNotice(.information, "Start a video first", "Return from system PiP before moving the webpage to the mini-player.")
            return
        }
        if isFullscreen {
            floatingAfterFullscreen = true
            bridge("window.JoeToepBridge?.exitFullscreen()")
        } else if floating.show(webView) {
            pip.confirmFloating()
            diagnostic = "Floating mini-player active"
        }
        #endif
    }

    func refreshQuality() {
        webView.evaluateJavaScript("window.JoeToepQuality?.read()") { [weak self] value, _ in
            guard let self, let data = value as? [String: Any] else { return }
            self.updateQuality(data)
        }
    }

    private func updateQuality(_ data: [String: Any]) {
        qualityLevels = (data["levels"] as? [String] ?? []).compactMap(PlaybackQualityPreference.init(rawValue:))
        qualityAPIAvailable = (data["supported"] as? Bool) ?? false
        measuredQuality = (data["actual"] as? String).flatMap(PlaybackQualityPreference.init(rawValue:))?.title ?? ""
    }

    private func requestQuality(_ quality: PlaybackQualityPreference, userInitiated: Bool) {
        let value = quality.rawValue
        webView.evaluateJavaScript("window.JoeToepQuality?.request('\(value)')") { [weak self] result, _ in
            guard let self, let data = result as? [String: Any] else { return }
            self.updateQuality(data)
            let status = data["status"] as? String
            if status != "requested" && userInitiated {
                self.showNotice(.information, "Use YouTube's quality menu", "The current player does not expose this resolution to JoeToep. Open the video's gear menu to select an available quality.")
            }
        }
    }

    private func configureBridge() {
        bridge("window.JoeToepBridge?.configure({fit:'\(settings.videoFit.rawValue)',pinch:'\(settings.pinchMode.rawValue)'})")
        configureCompatibility()
    }

    /// V19.1: op de Mac doet GestureScrubber het vegen (native); de pagina blokkeert alleen scrollen.
    #if os(macOS)
    static var nativeWheel: Bool { UserDefaults.standard.object(forKey: "nativeGesturesV191") as? Bool ?? true }
    #else
    static let nativeWheel = false
    #endif
    private func configureCompatibility() {
        webView.evaluateJavaScript("window.JoeToepMedia?.configure({protect:\(settings.backgroundProtection),automatic:\(settings.automaticPiP),nativeFullscreen:\(settings.nativeFullscreen),macFullscreen:'\(settings.macFullscreenMode.rawValue)',fallback:\(settings.pipFallbackEnabled),elementFullscreen:\(usesElementFullscreen),returnTarget:'\(settings.pipReturnTarget.rawValue)',keepPlaying:\(settings.pipReturnKeepsPlaying)})", completionHandler: nil)
        // V19: gebaren-instellingen naar de toets/veeg-bediening.
        webView.evaluateJavaScript("window.JoeToepControls?.configure({swipeSeek:\(settings.swipeSeekSeconds),keySeek:5,volumeStep:\(settings.volumeStepPercent / 100),showControlsOnSwipe:\(settings.showControlsWhileScrubbing),scrubThumbnail:\(settings.scrubThumbnail),showControlsOnKeys:\(settings.arrowKeysShowControls),nativeWheel:\(Self.nativeWheel),exitFullscreenOnPause:\(settings.exitFullscreenOnPause),touchScrub:\(UserDefaults.standard.object(forKey: "touchScrubV192") as? Bool ?? true),touchSeekPerPx:\(UserDefaults.standard.object(forKey: "touchSeekPerPxV192") as? Double ?? 0.25),invertTouch:\(UserDefaults.standard.object(forKey: "invertTouchV192") as? Bool ?? false),seekThrottleMs:\(UserDefaults.standard.object(forKey: "seekThrottleMsV192") as? Double ?? 60)}); 0", completionHandler: nil)
        webView.evaluateJavaScript("window.JoeToepPreferences?.configure({automaticFullscreen:\(settings.automaticFullscreen),fullscreenOnPlay:\(settings.fullscreenOnPlay),disableCaptions:\(settings.disableCaptions),disablePreviewCaptions:\(settings.disablePreviewCaptions),theater:\(settings.theaterMode)})", completionHandler: nil)
    }

    private func bridge(_ script: String, completion: ((Result<Any, Error>) -> Void)? = nil) {
        if (webView as? QuietWebView)?.hasNoPage == true { completion?(.failure(CancellationError())); return }   // V34
        webView.evaluateJavaScript(script, in: nil, in: Self.bridgeWorld) { result in completion?(result) }
    }

    // MARK: - V15 user scripts

    /// (Re)installs all user scripts. The ad-shield configuration is baked into its prefix because it
    /// must run before YouTube's own scripts; changes apply on the next page load.
    private func installUserScripts() {
        #if os(iOS)
        let mobile = "true"
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        #else
        let mobile = "false"
        let tablet = false
        #endif
        let level = settings.adBlockLevel
        let enabled = settings.blockAds
        // V17: de sleutel bevat nu ook de privacy-instellingen, zodat een wijziging daarvan de
        // scripts opnieuw installeert (en anders niets onnodig herlaadt → sneller).
        // V22.3: video die bij het laden al stil moet blijven (hersteld, niet zelf gekozen) — vanaf het
        // allereerste script, anders was YouTube soms sneller met autoplay dan didFinish.
        let quietVideo = quietUntilGestureURL.flatMap { SponsorBlockService.videoID(from: $0) }?
            .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } ?? ""
        // V26: alle Boosts gaan mee bij documentStart (per site gekozen in boosts.js) → geen flits van de
        // oorspronkelijke pagina; een gewijzigde Boost installeert de scripts opnieuw.
        let boosts = Self.boostBootstrap()
        #if os(macOS)
        let instantFullscreenKey = MacInstantFullscreen.mode.rawValue
        #else
        let instantFullscreenKey = ""
        #endif
        let key = "\(enabled)|\(level.rawValue)|\(settings.hideAdCards)|\(settings.cookieBannerMode.rawValue)|\(settings.stripTrackingParameters)|\(settings.globalPrivacyControl)|\(settings.blockTrackers)|\(settings.pipOnAllSites)|\(quietVideo)|\(boosts.hashValue)|\(instantFullscreenKey)"
        guard key != installedScriptKey else { return }
        installedScriptKey = key
        contentController.removeAllUserScripts()
        let flags = "window.JOETOEP_NATIVE_HOST = true; window.JOETOEP_MOBILE = \(mobile); window.JOETOEP_TEST = \(isTestMode); window.JOETOEP_IPAD = \(tablet);\n"
        let shield = "window.JOETOEP_ADSHIELD = {enabled:\(enabled && level.skipsAds || enabled && settings.hideAdCards),skip:\(enabled && level.skipsAds)," +
            "fastForward:\(enabled && level.fastForwardsAds),prune:\(enabled && level.prunesPlayerAds),pruneFeed:\(enabled && level.prunesFeedAds)," +
            "dismissWarnings:\(enabled && level.dismissesWarnings),cosmetic:\(enabled && settings.hideAdCards && level.blocksMeasurement)};\n"
        installScript("adShield", world: .page, time: .atDocumentStart, prefix: flags + shield)
        #if os(macOS)
        // V28: vóór alle andere scripts, zodat die (en de site) de directe fullscreen-API zien.
        installScript("instantFullscreen", world: .page, time: .atDocumentStart, prefix: flags + "window.JOETOEP_INSTANT_FS = \"\(MacInstantFullscreen.mode.rawValue)\";\n")
        #endif
        installScript("mediaCompatibility", world: .page, time: .atDocumentStart, prefix: flags + "window.JOETOEP_QUIET_VIDEO = \"\(quietVideo)\";\n")
        // V23.1 (iPhone): desktop-YouTube vanaf het eerste frame in één kolom — vóór elke opmaak.
        if mobile == "true" && !tablet { installScript("phoneLayout", world: .page, time: .atDocumentStart, prefix: flags) }
        installScript("linkBridge", world: Self.bridgeWorld, time: .atDocumentStart, prefix: flags)
        installScript("playerBridge", world: Self.bridgeWorld)
        installScript("qualityBridge", world: .page)
        installScript("siteChrome", world: .page)
        installScript("videoStage", world: .page)
        installScript("playbackControls", world: .page)
        installScript("sitePreferences", world: .page, prefix: flags)
        installScript("sponsorBlock", world: .page)
        installScript("findInPage", world: Self.bridgeWorld)
        // ── V17: scripts voor ALLE websites ──────────────────────────────────────────────
        // Privacy eerst (atDocumentStart = vóór de scripts van de site zelf draaien).
        let privacy = "window.JOETOEP_PRIVACY = {gpc:\(settings.globalPrivacyControl),strip:\(settings.stripTrackingParameters),trackers:\(settings.blockTrackers)};\n"
        installScript("privacyShield", world: .page, time: .atDocumentStart, prefix: privacy)
        // Cookiebanners: ook in iframes (sommige banners staan in een eigen frame) → allFrames.
        let cookie = "window.JOETOEP_COOKIE_MODE = \"\(settings.cookieBannerMode.rawValue)\";\n"
        installScript("cookieConsent", world: Self.bridgeWorld, prefix: cookie, allFrames: true)
        if settings.pipOnAllSites { installScript("webPiP", world: .page) }   // PiP op elke site
        installScript("creatorTools", world: .page)                          // snelheid, A-B-loop …
        // V26: Boosts (eigen CSS/Zap per site) en de paginalezer voor de pagina-assistent (alleen op verzoek actief).
        installScript("boosts", world: Self.bridgeWorld, time: .atDocumentStart, prefix: "window.JOETOEP_BOOSTS_ALL = \(boosts);\n")
        installScript("pageReader", world: Self.bridgeWorld)
        installScript("reader", world: Self.bridgeWorld)   // V34.3
    }

    // MARK: - V26 Boosts, Zap en de pagina-assistent

    /// `{ "youtube.com": {enabled, css, site}, … }` voor boosts.js (leeg als Boosts uit staan).
    static func boostBootstrap() -> String { BoostStore.bootstrap(globallyEnabled: V26Prefs.boostsEnabled()) }
    /// De Boost van de huidige site nu toepassen (na een wijziging; nieuwe pagina's krijgen hem bij documentStart).
    func applyBoost() {
        let payload = BoostStore.payload(for: currentURL, globallyEnabled: V26Prefs.boostsEnabled())
        bridge("window.JoeToepBoosts?.apply(\(payload)); 0")
    }
    private func boostsChanged() {
        guard hasStarted else { return }
        installUserScripts()
        applyBoost()
    }
    /// Sleutel van de site in deze tab (nil voor startpagina, bestanden …).
    var boostSite: String? { BoostStore.siteKey(for: currentURL) }
    func startZap() {
        guard boostSite != nil else {
            showNotice(.information, "Nothing to zap here", "Zap works on websites (http and https)."); return
        }
        zapsThisSession = 0
        bridge("window.JoeToepBoosts?.startZap({highlight: \(V26Prefs.zapHighlight())}) === true") { [weak self] result in
            guard let self else { return }
            if case .success(let value) = result, (value as? Bool) == true { self.isZapping = true }
            else { self.showNotice(.information, "Zap is not ready yet", "Wait until the page has loaded and try again.") }
        }
    }
    func stopZap() {
        isZapping = false
        bridge("window.JoeToepBoosts?.stopZap(); 0")
    }
    /// Laatste Zap ongedaan maken: element weer tonen en de selector uit de Boost halen.
    func undoZap() {
        // Alleen Zaps uit déze Zap-sessie (nooit een selector die je eerder bewust bewaarde).
        guard zapsThisSession > 0, let site = boostSite, var boost = BoostStore.loadAll()[site], !boost.hiddenSelectors.isEmpty else { return }
        boost.hiddenSelectors.removeLast()
        zapsThisSession = max(0, zapsThisSession - 1)
        bridge("window.JoeToepBoosts?.undoZap(); 0")
        BoostStore.save(boost)
    }
    private func handleZap(_ body: [String: Any]) {
        guard let site = boostSite, let selector = body["selector"] as? String else { return }
        var boost = BoostStore.loadAll()[site] ?? SiteBoost(site: site)
        guard boost.addHidden(selector) else { return }
        boost.enabled = true
        zapsThisSession += 1
        BoostStore.save(boost)
    }
    /// Tekst van de pagina voor de pagina-assistent (alleen lokaal verwerkt). nil = niet leesbaar.
    func readPage(maxCharacters: Int = 30_000) async -> PageContent? {
        // `false` (geen null) als de lezer er niet is: een lege uitkomst kan de async API laten haperen.
        let script = "window.JoeToepPageReader ? window.JoeToepPageReader.extract(\(maxCharacters)) : false"
        guard let object = (try? await webView.evaluateJavaScript(script, in: nil, contentWorld: Self.bridgeWorld)) as? [String: Any] else { return nil }
        let title = (object["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? pageTitle ?? ""
        let url = (object["url"] as? String).flatMap(URL.init(string:)) ?? currentURL
        let page = PageContent(title: title, url: url, text: (object["text"] as? String) ?? "",
                               summary: (object["description"] as? String) ?? "")
        return page.isEmpty ? nil : page
    }

    // MARK: - V15 titles, history

    private func titleChanged() {
        guard !isAsleep, !goingToSleep else { return }   // V33
        let title = webView.title
        guard title != pageTitle else { return }
        pageTitle = title
        if settings.recordHistory && !isPrivate, let url = currentURL {
            BrowserLibrary.shared.updateTitle(TabTitleSummarizer.cleanPageTitle(title, url: url), for: url)
        }
    }

    /// SPA navigations (YouTube) change the URL without a new page load; record them once settled.
    private func scheduleHistoryRecord(delay: Double = 1.5) {
        guard settings.recordHistory, !isPrivate, !isTestMode else { return }
        historyTask?.cancel()
        historyTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            // V32: op een trage verbinding is het adres al nieuw terwijl de titel nog van de vorige pagina is
            // ("Sea otter – Wikipedia" bij youtube.com). Wacht dan tot de pagina binnen is, hooguit 15 s.
            for _ in 0..<30 {
                guard !Task.isCancelled, let self, self.webView.isLoading else { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled, let self, let url = self.currentURL, url != self.lastRecordedURL else { return }
            self.lastRecordedURL = url
            BrowserLibrary.shared.recordVisit(title: TabTitleSummarizer.cleanPageTitle(self.webView.title, url: url), url: url)
        }
    }

    // MARK: - V15 SponsorBlock

    private func updateSponsorBlock() {
        let id = SponsorBlockService.videoID(from: currentURL)
        guard id != sponsorVideoID || id == nil else { return }
        sponsorTask?.cancel()
        sponsorVideoID = id
        sponsorSegments = []
        guard let id, settings.sponsorBlock.enabled, !isTestMode else {
            sponsorStatus = settings.sponsorBlock.enabled ? "No video" : "Off"
            pushSponsorBlock(); return
        }
        sponsorStatus = "Loading…"
        let options = settings.sponsorBlock
        sponsorTask = Task { @MainActor [weak self] in
            let segments = await SponsorBlockService.shared.segments(for: id, settings: options)
            guard !Task.isCancelled, let self, self.sponsorVideoID == id else { return }
            self.sponsorSegments = segments
            self.sponsorStatus = SponsorBlockService.shared.lastStatus
            self.pushSponsorBlock()
        }
    }

    private func pushSponsorBlock() {
        let options = settings.sponsorBlock
        guard let id = sponsorVideoID, SponsorBlockService.isValid(id), options.enabled else {
            webView.evaluateJavaScript("window.JoeToepSponsorBlock?.clear()", completionHandler: nil)
            return
        }
        let payload: [String: Any] = ["segments": sponsorSegments.map(\.dictionary), "options": options.scriptOptions]
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("(() => { const p = \(json); return window.JoeToepSponsorBlock?.set('\(id)', p.segments, p.options, true); })()",
                                   completionHandler: nil)
    }

    // MARK: - V15 browser features

    /// Address-bar input: a URL/domain loads directly, anything else searches.
    func loadAddress(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let url = Self.addressURL(text) { load(url) }
        else if let url = settings.searchEngine.url(for: text) { load(url) }
    }
    static func addressURL(_ text: String) -> URL? {
        guard !text.contains(" ") else { return nil }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil { return url }
        if text.range(of: #"^(localhost|[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,})(:\d+)?(/.*)?$"#, options: .regularExpression) != nil {
            return URL(string: "https://" + text)
        }
        return nil
    }
    var effectivePresentation: SitePresentation { sitePresentationOverride ?? settings.sitePresentation }
    /// Per-tab "Request desktop / mobile website".
    func requestSite(_ presentation: SitePresentation?) {
        sitePresentationOverride = presentation
        guard var url = currentURL else { return }
        if var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), NavigationPolicy.isYouTubeHost((url.host ?? "").lowercased()) {
            if effectivePresentation == .mobile && parts.host == "www.youtube.com" { parts.host = "m.youtube.com" }
            if effectivePresentation == .desktop && parts.host == "m.youtube.com" { parts.host = "www.youtube.com" }
            url = parts.url ?? url
        }
        if NavigationPolicy.isPlaybackPage(url), let point = resumePoint(for: url), point.time >= 3 {
            pendingResume = (point.time, point.playing); load(Self.url(url, at: point.time))
        } else { load(url) }
    }
    func zoom(by step: Double) {
        let current = zoomOverride ?? settings.pageZoom
        zoomOverride = min(max((current + step) * 100, 50), 300).rounded() / 100
        if !isPrivate { Self.storeSiteZoom(zoomOverride, host: currentURL?.host) }   // V34.2: privé laat geen sitenaam achter
        applyNativeSettings()
    }
    func resetZoom() { zoomOverride = nil; if !isPrivate { Self.storeSiteZoom(nil, host: currentURL?.host) }; applyNativeSettings() }

    // MARK: V19.2 — browserfuncties
    /// Zoom per website: onthouden per domein en bij het openen van die site weer toepassen.
    static func siteZoom(host: String?) -> Double? {
        guard let host = host?.lowercased() else { return nil }
        return (UserDefaults.standard.dictionary(forKey: "siteZoomV192") as? [String: Double])?[host]
    }
    static func storeSiteZoom(_ value: Double?, host: String?) {
        guard let host = host?.lowercased() else { return }
        var all = UserDefaults.standard.dictionary(forKey: "siteZoomV192") as? [String: Double] ?? [:]
        all[host] = value
        UserDefaults.standard.set(all, forKey: "siteZoomV192")
    }
    private func applySiteZoom() {
        let stored = Self.siteZoom(host: currentURL?.host)
        guard stored != zoomOverride else { return }
        zoomOverride = stored
        applyNativeSettings()
    }

    #if os(macOS)
    /// Afdrukken (ook "Bewaar als PDF" via het afdrukvenster van macOS).
    func printPage() {
        let info = NSPrintInfo.shared
        info.horizontalPagination = .fit; info.verticalPagination = .automatic
        let operation = webView.printOperation(with: info)
        operation.showsPrintPanel = true; operation.showsProgressPanel = true
        if let window = webView.window { operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil) }
    }
    #else
    /// V34.4: ook op iPhone en iPad, via AirPrint (daar ook te bewaren als PDF).
    func printPage() {
        let info = UIPrintInfo(dictionary: nil); info.outputType = .general; info.jobName = pageTitle ?? AppConstants.appName
        let printer = UIPrintInteractionController.shared
        printer.printInfo = info; printer.printFormatter = webView.viewPrintFormatter()
        if UIDevice.current.userInterfaceIdiom == .pad { printer.present(from: CGRect(x: webView.bounds.midX, y: webView.bounds.minY, width: 1, height: 1), in: webView, animated: true) }
        else { printer.present(animated: true) }
    }
    #endif

    /// Pagina als PDF opslaan (Mac: bewaarvenster; iPhone/iPad: deelmenu).
    func exportPDF(_ completion: @escaping (URL?) -> Void) {
        webView.createPDF { result in
            Task { @MainActor in
                guard case .success(let data) = result else { completion(nil); return }
                let name = (self.pageTitle ?? "Page").replacingOccurrences(of: "/", with: "-").prefix(60)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).pdf")
                do { try data.write(to: url); completion(url) } catch { completion(nil) }
            }
        }
    }
    var effectiveZoom: Double { zoomOverride ?? settings.pageZoom }

    #if os(iOS)
    func presentFind() { webView.findInteraction?.presentFindNavigator(showingReplace: false) }
    #endif
    /// V16: Chrome-style find on every platform: all matches highlighted, current one scrolled into view.
    struct FindState: Equatable { var count = 0; var index = 0 }
    func find(_ text: String, completion: @escaping (FindState) -> Void) { findCall("find(\(Self.jsString(text)))", completion) }
    func findNext(_ completion: @escaping (FindState) -> Void) { findCall("next()", completion) }
    func findPrevious(_ completion: @escaping (FindState) -> Void) { findCall("previous()", completion) }
    func clearFindHighlights() { bridge("window.JoeToepFind?.clear()") }
    private func findCall(_ call: String, _ completion: @escaping (FindState) -> Void) {
        bridge("window.JoeToepFind?.\(call)") { result in
            guard case let .success(value) = result, let d = value as? [String: Any] else { completion(FindState()); return }
            completion(FindState(count: (d["count"] as? Int) ?? 0, index: (d["index"] as? Int) ?? 0))
        }
    }
    static func jsString(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text]), let json = String(data: data, encoding: .utf8) else { return "''" }
        return String(json.dropFirst().dropLast())
    }

    private func applyTheaterCookie() {
        let store = webView.configuration.websiteDataStore.httpCookieStore
        if settings.theaterMode {
            guard let cookie = HTTPCookie(properties: [.domain: ".youtube.com", .path: "/", .name: "wide", .value: "1",
                                                        .secure: "TRUE", .expires: Date().addingTimeInterval(3600 * 24 * 365)]) else { return }
            store.setCookie(cookie)
        } else {
            store.getAllCookies { cookies in
                for cookie in cookies where cookie.name == "wide" && cookie.domain.hasSuffix("youtube.com") { store.delete(cookie) }
            }
        }
    }

    // MARK: - V16 PiP across tabs, force refresh

    /// Opening/switching tabs while this video plays: keep it playing in PiP.
    /// V29: wanneer een tabwissel om PiP vroeg (om een mislukking daarvan apart af te handelen).
    private var tabSwitchPiPAt = Date.distantPast
    func enterPiPForTabSwitch() {
        // V17: op andere sites weten we "speelt er iets" alleen in de pagina zelf → daar vragen.
        if !isOnYouTube && settings.pipOnAllSites && !isTestMode {
            webView.evaluateJavaScript("window.JoeToepWebPiP && window.JoeToepWebPiP.enterIfPlaying(); 0", completionHandler: nil)
            return
        }
        guard isPlaying, !pip.isActive, !pip.isRequesting, !isFloating else { return }
        recordLifecycle("tab switch: continue in PiP")
        tabSwitchPiPAt = Date()
        requestPictureInPicture(reason: .manual)
        if isFullscreen || isVideoStage {
            Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(2)); self?.uncoverNewTab() }   // V34.1
        }
    }
    /// V34.1: je opent een andere tab (bijvoorbeeld via een link in WhatsApp) terwijl hier een video in volledig scherm speelt.
    /// Normaal gaat die verder in PiP; lukt dat niet, dan bleef hij stilstaand over de nieuwe tab heen staan.
    private func uncoverNewTab() {
        guard isFullscreen || isVideoStage, !isVisibleTab, !isInPictureInPicture else { return }
        recordLifecycle("tab switch: no PiP, leave fullscreen")
        suppressExitPiP = true
        leaveFullscreenForTabSwitch()
    }
    /// Another tab started a video: pause this one and close its PiP window (inline, no fullscreen).
    func stopPiPAndPause() {
        // Step 1 of the hand-over (called by BrowserWorkspace when another tab starts playing):
        // mark this tab as "handing over" for 3 seconds so every automatic "welcome back from
        // PiP" behaviour below is skipped for it.
        pipHandoverUntil = Date().addingTimeInterval(3)
        Self.handOverClosingUntil = Date().addingTimeInterval(1.5)   // worst case: 1.5 s
        recordLifecycle("hand-over: pause and close PiP (another tab plays)")
        suppressExitPiP = true            // closing PiP must not start a new PiP
        fullscreenReturnDeadline = nil    // no "return to fullscreen" window for this tab
        fullscreenReturnTask?.cancel()    // cancel a fullscreen restore that was already planned
        #if os(macOS)
        macReturnTask?.cancel()           // cancel "bring the window forward" (the Space bug)
        fullscreenVerifyTask?.cancel()    // cancel the fullscreen retry that also raised the window
        #endif
        #if os(iOS)
        pipReturnSafetyTask?.cancel()
        // V22.2: native PiP (eigen AVPlayer) echt sluiten en pauzeren; pauzeren van de webvideo
        // alleen liet het PiP-venster doorspelen.
        if nativePiPActive || nativePiP.isStarting { nativePiP.close() }
        #endif
        // V22.2: een lopend PiP-verzoek intrekken, anders opent PiP alsnog na de overdracht.
        if pip.isRequesting {
            bridge("window.JoeToepBridge?.cancelRequest(\(pip.serial))")
            pipWatchdog?.cancel(); pip.reset()
        }
        webView.evaluateJavaScript("window.JoeToepMedia?.remoteAction('pause'); window.JoeToepMedia?.closePiPInline()", completionHandler: nil)
        #if os(macOS)
        floating.restore()
        #endif
    }
    /// Emergency fix (long-press / middle-click Refresh): restart the web process and PiP state,
    /// then continue the same video at the same moment. No need to force-quit the app.
    func forceRefresh() {
        recordLifecycle("force refresh")
        let point = resumePoint(for: currentURL)
        pipWatchdog?.cancel(); automaticHandoffTask?.cancel(); exitTask?.cancel(); fullscreenReturnTask?.cancel()
        returnFromPiPTask?.cancel(); resetPiPTask?.cancel(); reconcileTask?.cancel()
        systemFullscreenHandoff = false; endHandoff(); pip.reset()
        #if os(iOS)
        nativePiP.stop(); nativePiP.disarm(); nativePiPActive = false
        OrientationCoordinator.refreshSupportedOrientations()
        #else
        floating.restore()
        #endif
        if let point, point.time >= 1, NavigationPolicy.isPlaybackPage(point.url) { pendingResume = (point.time, point.playing) }
        forceRefreshing = true
        if !JTRestartWebContent(webView) {
            forceRefreshing = false
            reload()
        }
        showNotice(.information, "Force refresh", "The player was restarted.")
    }

    /// Mac: YouTube fullscreen after PiP must actually happen; verify and retry twice.
    private func verifyFullscreenRestore(document: String?, video: Int, attempt: Int) {
        #if os(macOS)
        fullscreenVerifyTask?.cancel()
        fullscreenVerifyTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self, self.applicationActive, self.isVisibleTab, !self.navigatingAway, !self.isHandingOver,
                  self.documentID == document, self.videoID == video, !self.pip.isActive, !self.pip.isRequesting else { return }
            let fullscreen = (try? await self.webView.evaluateJavaScript("Boolean(document.fullscreenElement || document.webkitFullscreenElement || document.documentElement.hasAttribute('data-joetoep-stage'))")) as? Bool
            guard fullscreen != true, attempt < 3 else { return }
            self.recordLifecycle("Mac PiP return: fullscreen retry \(attempt)")
            if let window = self.webView.window {
                window.makeKeyAndOrderFront(nil)
                window.makeFirstResponder(self.webView)
            }
            self.webView.evaluateJavaScript("window.JoeToepMedia?.restoreFullscreen(true)", completionHandler: nil)
            self.verifyFullscreenRestore(document: document, video: video, attempt: attempt + 1)
        }
        #endif
    }

    /// V22.2: scriptbronnen één keer van schijf lezen; elke volgende tab hergebruikt de tekst.
    private static var scriptSources: [String: String] = [:]
    static func bundledScript(_ name: String) -> String? {
        if let cached = scriptSources[name] { return cached }
        guard let url = Bundle.main.url(forResource: name, withExtension: "js", subdirectory: "Resources")
            ?? Bundle.main.url(forResource: name, withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        scriptSources[name] = text
        return text
    }

    /// Laadt een .js-bestand uit de app en voegt het toe aan elke pagina die deze tab opent.
    /// - `world`: `.page` = dezelfde wereld als de site (kan de site aanpassen); `bridgeWorld` =
    ///   een afgeschermde wereld die de site niet kan zien of verstoren.
    /// - `time`: vóór (`atDocumentStart`) of na (`atDocumentEnd`) het laden van de pagina.
    /// - `allFrames` (V17): ook in iframes (ingesloten stukjes pagina) uitvoeren.
    private func installScript(_ name: String, world: WKContentWorld, time: WKUserScriptInjectionTime = .atDocumentEnd, prefix: String = "", allFrames: Bool = false) {
        guard let text = Self.bundledScript(name) else {
            diagnostic = "Missing resource: \(name)"
            return
        }
        contentController.addUserScript(WKUserScript(source: prefix + text, injectionTime: time,
            forMainFrameOnly: !allFrames, in: world))
    }

    private func handle(_ event: WebBridgeEvent) {
        #if DEBUG
        recordLifecycle("bridge \(event.name.rawValue) video=\(event.videoID) play=\(event.playing) pip=\(event.pip) fs=\(event.fullscreen)")
        #endif
        guard !navigatingAway else { return }
        if event.name == .ready {
            documentID = event.documentID
            configureBridge(); holdPreviews(newPage: true); refreshQuality()
            if let resume = pendingResume {
                pendingResume = nil
                // V22.3: snel door tabs bladeren (⌃Tab) startte tabs die je alweer voorbij was; die speelden
                // dan op de achtergrond en pauzeerden de tab die je wél zag. Alleen spelen als hij nog in beeld is.
                let play = resume.play && isVisibleTab
                if resume.play && !play {
                    holdQuiet(8); if let url = currentURL { holdQuietUntilGesture(for: url) }
                    deferredPlay = true   // kom je terug naar deze tab, dan speelt hij alsnog
                }
                webView.evaluateJavaScript("window.JoeToepPreferences?.expectResume(\(resume.time), \(play))", completionHandler: nil)
            }
            if focusSearchWhenReady { focusSearchWhenReady = false; focusSearch() }
            pushSponsorBlock()
            return
        }
        if event.name == .sponsorSkipped {
            SponsorBlockService.recordSkip(seconds: event.seconds)
            return
        }
        guard event.documentID == documentID else { return }
        if event.name == .automaticFullscreen {
            guard applicationActive, settings.automaticFullscreen || settings.fullscreenOnPlay, !pip.isActive, !pip.isRequesting else { return }
            // Native evaluation provides WebKit's gesture context for the page's
            // one-shot automatic request; an async media event alone cannot.
            fulfillAutomaticFullscreen()
            return
        }
        if event.name == .finished { confirmFinished(); return }   // V34.3
        if event.name == .exitWindowFullscreen {
            #if os(macOS)
            // V25: jij wilde eruit (fullscreen-knop of dubbelklik) → nakijken dat WebKit er ook echt uit gaat.
            cancelAutomaticFullscreenFollowUp("button")
            if let window = webView.window, window.styleMask.contains(.fullScreen), !window.isWebKitFullScreenWindow { window.toggleFullScreen(nil) }
            #endif
            return
        }
        if event.name == .instantFullscreen {
            #if os(macOS)
            if event.fullscreen { enterInstantFullscreen() } else { leaveInstantFullscreen() }
            #endif
            return
        }
        if event.name == .enterWindowFullscreen {
            #if os(macOS)
            if let window = webView.window, !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
            #endif
            return
        }
        if event.name == .windowFullscreen {
            #if os(macOS)
            webView.window?.toggleFullScreen(nil)
            #endif
            return
        }
        if event.name == .pipFailure { handlePiPFailure(event.token, message: event.message); return }
        let wasFullscreen = isFullscreen
        #if os(macOS)
        // V19.3: video verlaat fullscreen terwijl het venster nog in macOS-fullscreen staat (YouTube-
        // modus, geen JoeToep-"stage") → venster ook terug, zodat je de theater-weergave in je
        // gewone venster ziet en niet "vast" zit in een leeg fullscreen-venster.
        // V23.1: NOOIT WebKit's eigen fullscreen-venster omschakelen — dat brak WebKit's eigen
        // terugweg halverwege de animatie en liet de webview los achter (zwarte tab).
        if wasFullscreen && !event.fullscreen && settings.macFullscreenMode == .youtube && !isVideoStage,
           Date().timeIntervalSince(instantFullscreenEndedAt) > 1, !instantFullscreen.isActive,   // V28: jouw eigen fullscreen-venster blijft staan
           let window = webView.window, window.styleMask.contains(.fullScreen), !window.isWebKitFullScreenWindow {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in   // V23.1: was 0,3 s
                guard let self, !self.isFullscreen, let w = self.webView.window, w.styleMask.contains(.fullScreen),
                      !w.isWebKitFullScreenWindow else { return }
                self.recordLifecycle("fullscreen ended → leave window fullscreen")
                w.toggleFullScreen(nil)
            }
        }
        #endif
        let wasNativePiP = pip.state == .native
        let previousVideo = videoID
        let wasPlaying = isPlaying
        videoID = event.videoID
        isPlaying = event.playing; isBuffering = event.buffering
        if let rate = event.rate { pageChangedRate(to: rate) }   // V34.3.1
        // V25: speelt de video écht (1,2 s, de stil-bewaking in de pagina liet hem dus toe — jouw tik,
        // ▶ in Apple's fullscreen-speler, of een opdracht van JoeToep)? Dan is "stil houden" voor deze
        // tab voorbij. Voorheen bleef het in de app staan en zette didFinish (pagina klaar met laden)
        // het in de pagina opnieuw aan, waarna de eerstvolgende "playing" de video weer pauzeerde.
        if event.playing && !wasPlaying && (quietUntilGestureURL != nil || syncQuietUntil > Date()) {
            let token = event.videoID
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.isPlaying, self.videoID == token,
                      self.quietUntilGestureURL != nil || self.syncQuietUntil > Date() else { return }
                self.recordLifecycle("playing → quiet released")
                self.releaseQuiet()
            }
        }
        // V21: native vangnet voor "gepauzeerd → uit fullscreen". De JavaScript-versie slaat het over
        // als de pagina zich "verborgen" voelt (Mac: fullscreen-venster terwijl JoeToep niet actief is);
        // daarom ook hier: na 0,45 s nog steeds gepauzeerd in fullscreen → fullscreen verlaten.
        if wasPlaying && !event.playing && event.fullscreen && !event.pip && !event.buffering && settings.exitFullscreenOnPause {
            let token = event.videoID
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self, !self.isPlaying, self.isFullscreen, !self.isBuffering, !self.isInPictureInPicture,
                      self.videoID == token else { return }
                self.recordLifecycle("paused in fullscreen → leave fullscreen (native)")
                self.webView.evaluateJavaScript("(()=>{window.__joetoepExitedByPause=true;try{if(document.fullscreenElement||document.webkitFullscreenElement){(document.exitFullscreen||document.webkitExitFullscreen).call(document);return 1}}catch(_){}const v=document.querySelector('video');try{if(v&&v.webkitDisplayingFullscreen){v.webkitExitFullscreen();return 2}}catch(_){}window.JoeToepStage&&window.JoeToepStage.exit&&window.JoeToepStage.exit();return 0})()", completionHandler: nil)
                #if os(macOS)
                if let w = self.webView.window, w.styleMask.contains(.fullScreen), !w.isWebKitFullScreenWindow, !self.instantFullscreen.isActive, Date().timeIntervalSince(self.instantFullscreenEndedAt) > 1,
                   self.settings.macFullscreenMode == .youtube || self.isVideoStage {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { if w.styleMask.contains(.fullScreen), !w.isWebKitFullScreenWindow, !self.isPlaying { w.toggleFullScreen(nil) } }
                }
                #endif
            }
        }
        updatePositionTracking()
        isElementMuted = event.muted
        noteAudibility()   // V33: ook bij een gedempte tab
        isFullscreen = event.fullscreen
        #if os(macOS)
        // V24.0.1: fullscreen bereikt of verlaten → automatische controle-ronde klaar (nooit meer zelf F).
        if wasFullscreen != event.fullscreen { autoFullscreenAttempt &+= 1 }
        if !wasFullscreen && event.fullscreen && pendingUserExitUntil > Date() {
            pendingUserExitUntil = .distantPast
            recordLifecycle("Esc during fullscreen entry → leave fullscreen")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.isFullscreen else { return }
                self.webView.evaluateJavaScript("(()=>{try{const d=document;if(d.fullscreenElement||d.webkitFullscreenElement){(d.exitFullscreen||d.webkitExitFullscreen).call(d);return 1}}catch(_){}return 0})()", completionHandler: nil)
            }
        } else if wasFullscreen && !event.fullscreen { pendingUserExitUntil = .distantPast }
        if wasFullscreen != event.fullscreen || (event.fullscreen && event.stage != isVideoStage) { fullscreenFit?.fullscreenChanged(event.fullscreen) }
        #endif
        #if os(macOS)
        // V28: de video staat nu in PiP → het schermvullende venster mag niet (leeg) over andere apps blijven staan.
        if event.pip && instantFullscreen.isActive { requestInstantFullscreenExit(); leaveInstantFullscreen() }
        #endif
        let wasStage = isVideoStage
        isVideoStage = event.stage
        #if os(macOS)
        if wasStage && !event.stage && isFloating && !event.pip { floating.restore() }
        #endif
        updateBackgroundProtection()
        if event.pip { confirmNativePiP() }
        else if wasNativePiP {
            pip.exitNative()
            suppressExitPiP = true // Closing PiP must not immediately reopen it.
            diagnostic = "PiP ended by player/system"
            if isHandingOver {
                // V16.2.1: PiP was closed because another tab took over. Stay in the
                // background: the new tab's video is the one that goes fullscreen.
                recordLifecycle("hand-over: PiP closed, stay in background")
                // PiP is gone: the new tab may go fullscreen 0.25 s from now (close animation).
                Self.handOverClosingUntil = min(Self.handOverClosingUntil, Date().addingTimeInterval(0.25))
            } else if !event.playing && !event.buffering {
                // V22: PiP met ✕ gesloten (de video staat stil): stoppen, niets terughalen —
                // geen fullscreen, geen venster naar voren, geen vangnet.
                recordLifecycle("PiP closed with ✕: stay paused, no fullscreen")
                fullscreenReturnDeadline = nil; fullscreenReturnTask?.cancel()
                #if os(macOS)
                macReturnTask?.cancel()
                if isFloating { floating.restore() }
                #else
                pipReturnSafetyTask?.cancel(); returnFromPiPTask?.cancel()
                #endif
                webView.evaluateJavaScript("(()=>{const v=document.querySelector('video.html5-main-video')||document.querySelector('video');if(v&&!v.paused)v.pause();try{if(document.fullscreenElement||document.webkitFullscreenElement)(document.exitFullscreen||document.webkitExitFullscreen).call(document)}catch(_){}})()", completionHandler: nil)
            } else {
                #if os(macOS)
                restoreMacAfterPiP()
                #endif
                // A system return can precede didBecomeActive. Keep a short intent
                // window, never turn a much later app launch into fullscreen.
                fullscreenReturnDeadline = resettingPiP ? nil : Date().addingTimeInterval(2)
                restoreFullscreenAfterPiPIfNeeded()
                #if os(iOS)
                if !resettingPiP { schedulePiPReturnSafetyNet() }
                #endif
            }
        }
        #if os(iOS)
        // V24: weet de oriëntatie-coördinator dat de zichtbare tab een video heeft, dan kan het
        // fullscreen-venster vanaf het eerste frame liggend verschijnen.
        if isVisibleTab { OrientationCoordinator.videoContextActive = event.videoID != 0 || event.fullscreen }
        #endif
        if !wasFullscreen && event.fullscreen {
            suppressExitPiP = false
            #if os(iOS)
            sawLandscapeWhileFullscreen = UIDevice.current.orientation.isLandscape
            #endif
            exitTask?.cancel()
            #if os(iOS)
            // V23.1: "Auto-rotate fullscreen" (iPhone, standaard aan) — meteen naar landscape, ook met
            // rotatievergrendeling aan; de interface blijft landscape tot fullscreen dicht gaat of je de
            // telefoon zelf kantelt.
            if OrientationCoordinator.autoRotateEnabled && UIDevice.current.userInterfaceIdiom == .phone {
                orientationTask?.cancel()
                if !pip.isActive && !pip.isRequesting && applicationActive && isVisibleTab {   // V24: beginFullscreenLandscape kijkt zelf naar de interface-stand (rotatievergrendeling + liggend vasthouden gaf anders portrait-fullscreen)
                    OrientationCoordinator.log = { [weak self] line in self?.recordLifecycle(line) }
                    recordLifecycle("fullscreen: auto-rotate to landscape")
                    OrientationCoordinator.beginFullscreenLandscape(appWindow: event.stage)
                }
            }
            // V31: meldt de pagina fullscreen maar kwam er geen venster? Dan terug naar inline en de klem eraf.
            if UIDevice.current.userInterfaceIdiom == .phone && !event.stage && !isTestMode {
                let token = event.videoID
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                    guard let self, self.isFullscreen, !self.isVideoStage, self.videoID == token, self.applicationActive,
                          !self.pip.isActive, !self.pip.isRequesting, !OrientationCoordinator.hasVideoFullscreenWindow else { return }
                    self.recordLifecycle("fullscreen without a window → repair")
                    OrientationCoordinator.endFullscreenLandscape(returnToPortrait: true)
                    self.webView.evaluateJavaScript("window.JoeToepMedia?.repairFullscreen?.()", completionHandler: nil)
                    // Eén nieuwe poging voor deze video.
                    guard self.fullscreenRetryVideo != token else { return }
                    self.fullscreenRetryVideo = token
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                        guard let self, !self.isFullscreen, self.isPlaying, self.videoID == token, self.applicationActive,
                              self.isVisibleTab, !self.pip.isActive, !self.pip.isRequesting else { return }
                        OrientationCoordinator.expectFullscreen()
                        self.webView.evaluateJavaScript("window.JoeToepMedia?.fullscreen?.()", completionHandler: nil)
                    }
                }
            }
            #endif
        }
        #if os(macOS)
        // V23.1: na elke fullscreen-wissel controleren of de webview weer in zijn tab hangt (WebKit liet hem
        // na een onderbroken terugkeer soms los → zwarte tab die zelfs herladen niet oploste).
        // Alleen na het VERLATEN, pas als WebKit's overgang klaar is, en alleen als de pagina zelf ook
        // zegt dat hij niet meer fullscreen is (nooit tijdens een fullscreen-overgang ingrijpen).
        // Pas ingrijpen als hij twee controles achter elkaar (2 s en 3,5 s na het verlaten) nog los hangt —
        // WebKit's eigen terugweg kan ruim een seconde duren en mag nooit onderbroken worden.
        if wasFullscreen && !event.fullscreen {
            // V26: de pagina is uit fullscreen, maar staat WebKit's fullscreen-venster er na 1,5 s nog
            // (fullscreen browser met een inline/theater-video)? Dan dat venster netjes sluiten.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, !self.isFullscreen, self.webView.fullscreenState == .inFullscreen else { return }
                self.webView.evaluateJavaScript("!!(document.fullscreenElement||document.webkitFullscreenElement)") { [weak self] value, _ in
                    guard let self, (value as? Bool) == false, !self.isFullscreen,
                          self.webView.fullscreenState == .inFullscreen else { return }
                    self.recordLifecycle("fullscreen window without page fullscreen → close")
                    self.webView.closeAllMediaPresentations { }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self, !self.isFullscreen, self.webView.superview == nil || self.webView.window == nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self, !self.isFullscreen,
                          self.webView.superview == nil || self.webView.window == nil else { return }
                    self.webView.evaluateJavaScript("!!(document.fullscreenElement||document.webkitFullscreenElement)") { [weak self] value, _ in
                        guard let self, (value as? Bool) == false, !self.isFullscreen, WebHostNSView.repair(self.webView) else { return }
                        self.recordLifecycle("web view re-attached after fullscreen")
                    }
                }
            }
        }
        #endif
        if wasFullscreen && !event.fullscreen && !wasNativePiP {
            orientationTask?.cancel()
            #if os(iOS)
            // V26: uit fullscreen terwijl de telefoon liggend is (omlaag vegen) → niet meteen weer fullscreen.
            if UIDevice.current.orientation.isLandscape { landscapeFullscreenArmed = false }
            // V30: vangnet tegen "app blijft liggend na fullscreen".
            if applicationActive && isVisibleTab {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self, self.applicationActive, !self.isFullscreen, !self.pip.isRequesting else { return }
                    OrientationCoordinator.ensurePortraitIfNeeded()
                }
            }
            // V23.1: op de achtergrond nooit "vast" in landscape blijven.
            if !applicationActive && OrientationCoordinator.fullscreenLandscape {
                // V29.3.2: stil (geen draai terwijl PiP vanuit fullscreen opstart → PiP verspringt niet).
                OrientationCoordinator.endFullscreenLandscape(returnToPortrait: false, quiet: true)
            }
            #endif
            #if os(macOS)
            if floatingAfterFullscreen {
                floatingAfterFullscreen = false
                if !pip.isActive && floating.show(webView) {
                    pip.confirmFloating()
                    diagnostic = "Floating mini-player after fullscreen"
                }
            } else { scheduleFullscreenExit() }
            #else
            scheduleFullscreenExit()
            #endif
        }
        #if os(iOS)
        if event.name == .state && !nativePiPActive { refreshNativeShadow() }
        #endif
        let resolution = event.height > 0 ? "\(event.height)p" : nil
        if mediaResolution != resolution {
            mediaResolution = resolution
            refreshQuality()
        }
        if previousVideo != event.videoID && event.videoID != 0 {
            refreshQuality()
            // One bounded attempt on a new player; never poll or fight adaptive streaming.
            if effectiveQuality != .automatic {
                qualityTask?.cancel()
                qualityTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let self else { return }
                    self.requestQuality(self.effectiveQuality, userInitiated: false)
                }
            }
        }
    }

    func clearWebsiteData() {
        guard !pip.isActive && !pip.isRequesting else {
            showNotice(.information, "Return from PiP first", "Website data was not deleted during active PiP playback.")
            return
        }
        webView.stopLoading()
        PrivacyCleaner.clearAll { [weak self] in   // V31: alle profielen
                guard let self else { return }
                self.showNotice(.success, "Website data cleared", "Cookies, cache and local website storage were removed.")
                self.goHome()
            }
    }

    // MARK: V34.1 — tab zonder pagina

    /// Waarom er niets in deze tab staat; nil = er is een gewone pagina.
    @Published private(set) var problem: PageProblem?
    /// Het adres dat bij deze tab hoort, ook als de pagina (nog) niet laadde.
    var shownURL: URL? { currentURL ?? restoredURL ?? problem?.url }
    /// Is er in deze webweergave al een pagina vastgelegd? Zo niet, dan is een tijdelijke melding boven een zwart vlak te weinig.
    private(set) var hasPage = false
    /// Focusfilters die je alleen voor deze tab opzij zette.
    private var allowedReasons: Set<NavigationPolicy.FilterReason> = []
    private var tabSettings: SettingsSnapshot { allowedReasons.isEmpty ? settings : settings.allowing(allowedReasons) }
    private func explain(_ kind: PageProblem.Kind, _ url: URL?) {
        guard !hasPage, let url else { return }
        problem = PageProblem(kind: kind, url: url); isLoading = false; uncover(after: 0)
    }
    /// De knop op de uitlegpagina (en in de melding): toch openen, of nog eens proberen.
    func resolveProblem() {
        guard let problem else { return }
        switch problem.kind {
        case let .filtered(reason): openDespiteFilter(problem.url, reason)
        case .stopped: terminations = []; suppressAutoFullscreenOnce = true; reload()   // verder op dezelfde plek
        case .offline, .failed: load(problem.url)
        }
    }
    /// V34.3.1: de pagina is gesloten en komt niet meer vanzelf terug. Voorheen bleef er een leeg vlak staan, soms zonder een woord.
    private func explainStopped() {
        needsProcessRecovery = false; hasPage = false
        recordLifecycle("web process ended; explained")
        explain(.stopped, currentURL ?? lastRequestedURL ?? settings.startPage.url)
    }
    /// Er staat al een pagina: melding met een knop erin.
    private func offerOpening(_ url: URL, _ reason: NavigationPolicy.FilterReason) {
        let text = PageProblem(kind: .filtered(reason), url: url)
        showNotice(.information, text.title, "Your focus filter kept this link closed.", action: text.action) { [weak self] in self?.openDespiteFilter(url, reason) }
    }
    private func openDespiteFilter(_ url: URL, _ reason: NavigationPolicy.FilterReason) {
        allowedReasons.insert(reason)
        filters.apply(tabSettings, to: contentController)
        load(url)
    }

    func showNotice(_ kind: SessionNotice.Kind, _ title: String, _ message: String, action: String? = nil, perform: (@MainActor () -> Void)? = nil) {
        notice = SessionNotice(kind: kind, title: title, message: message, action: action, perform: perform)
        if isTestMode { recordLifecycle("notice shown: " + title) }   // V17.1: zichtbaar in UI-tests
    }
    func dismissNotice() {
        if isTestMode && notice != nil { recordLifecycle("notice dismissed") }
        notice = nil
    }

    private func refreshNavigationState() {
        guard !isAsleep, !goingToSleep else { return }   // V33: een slapende tab houdt zijn adres
        canGoBack = webView.canGoBack; canGoForward = webView.canGoForward
        let shown = !hasPage && webView.url?.absoluteString == "about:blank" ? nil : webView.url   // V34.2: zie didCommit
        let changed = currentURL != shown
        currentURL = shown
        if changed { updateSponsorBlock(); scheduleHistoryRecord(); playbackSession.reviewHold(isPlaybackPage: NavigationPolicy.isPlaybackPage(currentURL)) }
    }
    private func openExternally(_ url: URL) {
        guard ["https", "http", "mailto", "tel", "sms", "facetime"].contains(url.scheme?.lowercased() ?? "") else { return }
        #if os(iOS)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }
    private func loadTestFixture() {
        #if DEBUG
        guard let url = Bundle.main.url(forResource: "offline-player", withExtension: "html", subdirectory: "Resources")
            ?? Bundle.main.url(forResource: "offline-player", withExtension: "html") else { return }
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        #endif
    }
}

extension WebSession: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == AppConstants.linkMessageName {
            // V26: Zap-meldingen van boosts.js (alleen uit de hoofdpagina; de site komt van ónze URL, niet uit het bericht).
            if let body = message.body as? [String: Any], let event = body["event"] as? String, event.hasPrefix("boostZap") {
                guard message.frameInfo.isMainFrame else { return }
                if event == "boostZap" { handleZap(body) } else if event == "boostZapEnded" { isZapping = false }
                return
            }
            // V34.3: de leesweergave (reader.js, zelfde afgeschermde wereld).
            if let body = message.body as? [String: Any], let event = body["event"] as? String, event.hasPrefix("reader") {
                guard message.frameInfo.isMainFrame else { return }
                if event == "readerClosed" { readerDidClose() }
                else if event == "readerTap", let i = body["index"] as? Int, ReaderVoice.shared.reads(self) { ReaderVoice.shared.jump(to: i) }
                return
            }
            if let body = message.body as? [String: Any], body["event"] as? String == "siteMedia" {   // V34.4
                if message.frameInfo.isMainFrame, !siteMedia { siteMedia = true }
                return
            }
            guard let body = message.body as? [String: Any], let raw = body["url"] as? String, raw.count < 4000,
                  let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                contextLink = nil; return
            }
            contextLink = (url, Date())
            return
        }
        guard message.frameInfo.isMainFrame else { return }
        let origin = message.frameInfo.securityOrigin.host.lowercased()
        guard NavigationPolicy.isYouTubeHost(origin) || (isTestMode && origin.isEmpty) else { return }
        guard let event = WebBridgeEvent(body: message.body) else { return }
        handle(event)
    }
}

extension WebSession: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        preferences.preferredContentMode = (sitePresentationOverride ?? settings.sitePresentation).contentMode
        guard let url = action.request.url else { decisionHandler(.cancel, preferences); return }
        if webView === authenticationWebView, NavigationPolicy.isYouTubeHost((url.host ?? "").lowercased()) {
            decisionHandler(.cancel, preferences)
            authenticationWebView = nil
            load(url)
            return
        }
        // V29: <a download> en vergelijkbare links: opslaan in plaats van openen.
        if action.shouldPerformDownload, !isOnYouTube || action.targetFrame?.isMainFrame == true, FileDownloads.allowed(url) { decisionHandler(.download, preferences); return }
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow, preferences); return }
        #if os(iOS)
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        #else
        let isPhone = false
        #endif
        if sitePresentationOverride == nil && FeedNavigation.needsDesktop(url, isPhone: isPhone) { preferences.preferredContentMode = .desktop }
        #if os(macOS)
        // Cmd-click / middle-click opens a background tab.
        if action.navigationType == .linkActivated && (action.modifierFlags.contains(.command) || action.buttonNumber == 4),
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            decisionHandler(.cancel, preferences)
            onOpenInNewTab?(url, action.modifierFlags.contains(.shift))
            return
        }
        // V26: ⇧-klik op een link → Peek (zwevend voorbeeld), zoals Arc.
        if action.navigationType == .linkActivated, action.modifierFlags.contains(.shift), !action.modifierFlags.contains(.command),
           !action.modifierFlags.contains(.option), V26Prefs.peekEnabled(), V26Prefs.peekShiftClick(), let onPeek,
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            decisionHandler(.cancel, preferences)
            onPeek(url)
            return
        }
        #endif
        if isTestMode && url.isFileURL { decisionHandler(.allow, preferences); return }
        // Keep the media document alive during PiP. Top-level navigation would destroy its video.
        if pip.isActive || pip.isRequesting {
            decisionHandler(.cancel, preferences)
            showNotice(.information, "Return from PiP first", "Navigation is paused while this video's document is in PiP.")
            return
        }
        switch NavigationPolicy(settings: tabSettings).decision(for: url) {
        case .allow: decisionHandler(.allow, preferences)
        case .openExternally: decisionHandler(.cancel, preferences); openExternally(url)
        case let .block(reason):
            decisionHandler(.cancel, preferences)
            guard action.targetFrame?.isMainFrame != false else { return }   // V34.1: een ingesloten filmpje is geen reden voor een melding
            explain(.filtered(reason), url)
            if hasPage { offerOpening(url, reason) }
        }
    }

    // V29: een bestand dat de webweergave niet kan tonen (zip, dmg …) of dat de site als bijlage stuurt → downloaden.
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        let wantsFile = !response.canShowMIMEType || disposition.hasPrefix("attachment")
        // V30.2: alleen een sub-frame óp YouTube blokkeren; een nieuwe hoofdpagina (bijv. een getypte link
        // terwijl de tab nog op YouTube stond) is gewoon een download.
        let blockedByPage = isOnYouTube && !response.isForMainFrame
        decisionHandler(wantsFile ? (!blockedByPage && FileDownloads.allowed(response.response.url) ? .download : .cancel) : .allow)
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { becameDownload(download) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { becameDownload(download) }
    private func becameDownload(_ download: WKDownload) {
        FileDownloads.shared.adopt(download, from: self)
        isLoading = false
        refreshNavigationState()
    }
    /// V29: websites achter een gebruikersnaam en wachtwoord (HTTP-inlog). De gebruiker vult zelf in; niets wordt bewaard na de sessie.
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest].contains(space.authenticationMethod) else {
            completionHandler(.performDefaultHandling, nil); return
        }
        guard isVisibleTab || webView === authenticationWebView, challenge.previousFailureCount < 4 else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        PageDialog.ask(in: webView, title: "Sign in to \(space.host)",
                       message: (space.receivesCredentialSecurely ? "" : "This connection is not encrypted. ") + (challenge.previousFailureCount > 0 ? "That did not work. Try again." : "This site asks for a user name and password."),
                       fields: [.init(placeholder: "User name"), .init(placeholder: "Password", secure: true)], ok: "Sign In") { answers in
            guard let answers, answers.count == 2 else { completionHandler(.cancelAuthenticationChallenge, nil); return }
            completionHandler(.useCredential, URLCredential(user: answers[0], password: answers[1], persistence: .forSession))
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
        guard webView === self.webView else { return }
        isLoading = true; exitTask?.cancel(); qualityTask?.cancel()
        if problem != nil { problem = nil }   // V34.1
        refreshNavigationState()
        // V34.1: YouTube laat elke eerste pagina van een tab in een nieuw proces beginnen (een beveiligingsinstelling van hun
        // site). Dat tweede proces start nu alvast, in plaats van pas als hun antwoord binnen is.
        if !processIsYouTube, let host = webView.url?.host, NavigationPolicy.isYouTubeHost(host) { TabSleeper.shared.keepOneWarm(after: 0) }
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        guard webView === self.webView else { return }
        defer { applySiteZoom() }      // V19.2: zoom per website
        processIsYouTube = webView.url?.host.map(NavigationPolicy.isYouTubeHost) ?? false   // V34.1
        // V34.2: een adres dat een browser nooit mag openen (sommige poorten). Oudere WebKit (o.a. iPadOS 17) meldt dan geen fout maar
        // zet er stilletjes een lege pagina neer; de tab bleef leeg zonder uitleg.
        if !hasPage, webView.url?.absoluteString == "about:blank", let asked = lastRequestedURL, ["http", "https"].contains(asked.scheme ?? "") {
            navigatingAway = false; explain(.failed("This address can’t be opened in a browser."), asked); return
        }
        hasPage = true; problem = nil
        readerDidClose()    // V34.3: hier, niet bij didFinish: wie hem al tijdens het laden opende, raakte de knoppen kwijt
        rateRequest += 1; rateAskedAt = .distantPast; confirmedRate = 1; if playbackRate != 1 { playbackRate = 1 }   // V34.3.1: een nieuwe pagina begint gewoon; YouTube meldt zelf als het anders is
        if siteMedia { siteMedia = false }   // V34.4: hoort bij de vorige pagina
        isZapping = false   // V34.2: Zap hoort bij de pagina waar je hem aanzette; de balk bleef anders staan
        uncover(after: 0.35)           // V33: de eerste tekening volgt vlak na het vastleggen van de pagina
        navigatingAway = false
        fullscreenReturnTask?.cancel(); fullscreenReturnDeadline = nil
        automaticHandoffTask?.cancel(); systemFullscreenHandoff = false; isVideoStage = false
        #if os(macOS)
        leaveInstantFullscreen()   // V28: nieuwe pagina of gecrasht webproces
        #endif
        endHandoff(); orientationTask?.cancel()
        documentID = nil; videoID = 0
        floatingAfterFullscreen = false
        isPlaying = false; isFullscreen = false; isBuffering = false; mediaResolution = nil
        qualityLevels = []; measuredQuality = ""; qualityAPIAvailable = false
        pipWatchdog?.cancel(); pip.reset()
        #if os(iOS)
        if !nativePiPActive { nativeSyncTask?.cancel(); nativePiP.disarm() }
        #endif
        updateBackgroundProtection()
        refreshNavigationState()
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard webView === self.webView else { return }
        isLoading = false; failedNavigationURL = nil; networkRetryCount = 0
        reapplyTabMuteIfNeeded()   // V28
        refreshNavigationState(); configureCompatibility()
        scheduleHistoryRecord(delay: 0.3)
        if suppressAutoFullscreenOnce {
            suppressAutoFullscreenOnce = false
            webView.evaluateJavaScript("window.__jtSkipFSUntil=Date.now()+5000;0", completionHandler: nil)
        }
        let quietLeft = syncQuietUntil.timeIntervalSinceNow
        if quietLeft > 0 { webView.evaluateJavaScript("window.JoeToepMedia?.quiet(\(Int(quietLeft * 1000)))", completionHandler: nil) }
        if let q = quietUntilGestureURL {
            if SyncDiff.sameDestination(currentURL, q) { webView.evaluateJavaScript("window.JoeToepMedia?.quiet(-1)", completionHandler: nil) }
            else { quietUntilGestureURL = nil; installUserScripts() }
        }
        MediaExtras.shared.reapply(to: self)      // V21: boost / alleen audio / herhalen blijven aan
        TabSleeper.shared.keepOneWarm()   // V34.1: de volgende nieuwe tab opent meteen
        #if DEBUG && targetEnvironment(simulator)
        // V34.1, alleen testen: SIMCTL_CHILD_JT_EVAL=<bestand.js> → draait na elke pagina en zet het antwoord in het logboek.
        if let path = ProcessInfo.processInfo.environment["JT_EVAL"], let js = try? String(contentsOfFile: path, encoding: .utf8) {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                NSLog("JT_EVAL %@", String(describing: (try? await webView.callAsyncJavaScript("return (\(js)\n)", contentWorld: .page)) ?? "-"))
            }
        }
        #endif
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
        guard webView === self.webView else { return }
        navigationFailed(error)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        guard webView === self.webView else { return }
        navigationFailed(error)
    }
    /// Transient network/DNS failures (Mac wake, Wi-Fi roaming, VPN changes) are retried
    /// silently with backoff. NWPathMonitor can lag behind the real path, so its state is
    /// not a precondition. A notice appears only when every retry failed.
    private static let transientNetworkCodes: Set<Int> = [
        NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut,
        NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed,
        NSURLErrorSecureConnectionFailed, NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed
    ]
    private func navigationFailed(_ error: Error) {
        let error = error as NSError, cancelled = error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled
        // V34.1: de vorige lading is afgebroken omdat jij al iets anders opende: dat laadt gewoon door.
        if cancelled, webView.isLoading { return }
        navigatingAway = false
        isLoading = false
        if cancelled || hasPage { uncover(after: 0) }   // V33
        guard !cancelled else { return }
        // WebKit reports policy/download/frame cancellations as 102; these are not offline errors.
        if error.domain == "WebKitErrorDomain" && error.code == 102 { uncover(after: 0); return }
        if error.domain == NSURLErrorDomain && Self.transientNetworkCodes.contains(error.code) {
            failedNavigationURL = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? lastRequestedURL ?? currentURL
            if retryFailedNavigationIfEligible() { return }
        }
        let message = error.code == NSURLErrorNotConnectedToInternet
            ? "The connection is unavailable. JoeToep reloads automatically when it returns, or tap Reload."
            : "\(error.localizedDescription) Tap Reload to try again."
        // V34.1: lege tab → uitleg die blijft staan; anders zoals altijd een melding boven de pagina.
        guard hasPage else {
            explain(error.code == NSURLErrorNotConnectedToInternet ? .offline : .failed(error.localizedDescription),
                    (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? lastRequestedURL)
            return
        }
        showNotice(.error, "Page could not load", message)
    }
    @discardableResult
    private func retryFailedNavigationIfEligible() -> Bool {
        guard let target = failedNavigationURL, networkRetryCount < Self.networkRetryDelays.count, !isPlaying,
              applicationActive, ["https", "http"].contains(target.scheme ?? "") else { return false }
        let delay = Self.networkRetryDelays[networkRetryCount]
        networkRetryCount += 1
        networkRetryTask?.cancel()
        networkRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.failedNavigationURL == target,
                  self.applicationActive, !self.isPlaying else { return }
            self.notice = nil
            self.recordLifecycle("network retry \(self.networkRetryCount)")
            self.webView.load(URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        }
        return true
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if goingToSleep { fallAsleep(); return }   // V33: zelf gestopt, geen crash
        processIsYouTube = false
        guard hasStarted else { return }   // V34: er stond nog niets in
        if forceRefreshing {
            forceRefreshing = false
            documentID = nil; videoID = 0; isPlaying = false; isFullscreen = false; pip.reset()
            let target = resumePoint(for: currentURL).map { Self.url($0.url, at: $0.time) } ?? currentURL ?? lastRequestedURL ?? settings.startPage.url
            load(target)
            return
        }
        automaticHandoffTask?.cancel(); systemFullscreenHandoff = false; isVideoStage = false
        #if os(macOS)
        leaveInstantFullscreen()   // V28: nieuwe pagina of gecrasht webproces
        #endif
        endHandoff(); orientationTask?.cancel()
        exitTask?.cancel(); qualityTask?.cancel(); pipWatchdog?.cancel()
        #if os(macOS)
        floating.restore()
        #endif
        pip.reset(); isPlaying = false; isBuffering = false; isFullscreen = false
        updateBackgroundProtection()
        documentID = nil; videoID = 0
        floatingAfterFullscreen = false
        let now = Date()
        terminations = terminations.filter { now.timeIntervalSince($0) < 120 }
        terminations.append(now)
        // V22.2: een verborgen tab herlaadt pas als hij zichtbaar wordt (recoverWebProcessIfNeeded).
        guard settings.recoverWebProcess && terminations.count <= 2 && applicationActive && isVisibleTab else {
            // V34.3.1: kijk je er nu naar (derde keer binnen twee minuten), dan komt dat moment niet: leg het meteen uit.
            guard settings.recoverWebProcess, !(applicationActive && isVisibleTab) else { explainStopped(); return }
            // V22.2: niet leeg laten staan — zodra je deze tab weer ziet (of de app terugkomt)
            // herstellen we hem vanzelf, gepauzeerd op dezelfde plek.
            needsProcessRecovery = true
            recordLifecycle("web process ended; recovery pending")
            return
        }
        showNotice(.warning, "Player recovered", "The web process restarted. Press Play to continue.")
        suppressAutoFullscreenOnce = true
        reload()
    }
}
extension WebSession: WKUIDelegate {
    func webViewDidClose(_ webView: WKWebView) {
        if webView === authenticationWebView { authenticationWebView = nil }
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url {
            let host = (url.host ?? "").lowercased()
            let signIn = host == "accounts.google.com" || host.hasSuffix(".accounts.google.com") || host == "accounts.youtube.com"
            // V29: een echte popup (met een eigen maat, zoals "Inloggen met …") heeft zijn opener nodig → eigen venstertje.
            let popup = windowFeatures.width != nil && windowFeatures.height != nil
            if !signIn, !popup, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
               NavigationPolicy(settings: tabSettings).decision(for: url) == .allow {
                #if os(macOS)
                let activate = !action.modifierFlags.contains(.command) || action.modifierFlags.contains(.shift)
                #else
                let activate = true
                #endif
                onOpenInNewTab?(url, activate)
                return nil
            }
            switch NavigationPolicy(settings: tabSettings).decision(for: url) {
            case .allow:
                let popup = WKWebView(frame: .zero, configuration: configuration)
                popup.navigationDelegate = self
                popup.uiDelegate = self
                authenticationWebView = popup
                return popup
            case .openExternally: openExternally(url)
            case let .block(reason): offerOpening(url, reason)
            }
        }
        return nil
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        showNotice(.information, "Website message", String(message.prefix(300)))
        completionHandler()
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        // V29: echt vragen (voorheen was het antwoord altijd "nee", waardoor sites niets konden bevestigen).
        guard isVisibleTab || webView === authenticationWebView else { completionHandler(false); return }
        PageDialog.ask(in: webView, title: frame.securityOrigin.host.isEmpty ? "This page asks" : frame.securityOrigin.host + " asks", message: String(message.prefix(600))) { completionHandler($0 != nil) }
    }
    /// V15: WebKit is about to return a PiP video to the inline player (iPad, Mac). Ask for
    /// fullscreen now, while PiP is still up, so the video goes straight to fullscreen.
    @objc(_webViewFullscreenMayReturnToInline:)
    func webViewFullscreenMayReturnToInline(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        recordLifecycle("WebKit: PiP may return inline")
        guard settings.pipReturnTarget != .inline else { return }
        #if os(iOS)
        returnFromPiPTask?.cancel()
        suppressExitPiP = true
        let target = settings.pipReturnTarget == .fullscreen ? "true" : "'origin'"
        webView.evaluateJavaScript("window.JoeToepMedia?.returnToApp(\(target))", completionHandler: nil)
        #else
        fullscreenReturnDeadline = Date().addingTimeInterval(4)
        #endif
    }
    #if os(iOS)
    /// V15: long-press on a link: "Open in New Tab and Switch" (top) and "Open in New Tab".
    func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                 completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
        guard let url = elementInfo.linkURL, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            completionHandler(nil); return
        }
        completionHandler(UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] suggested in
            let open = UIAction(title: "Open in New Tab and Switch", image: UIImage(systemName: "plus.square.on.square")) { _ in
                self?.onOpenInNewTab?(url, true)
            }
            let background = UIAction(title: "Open in New Tab", image: UIImage(systemName: "plus.square")) { _ in
                self?.onOpenInNewTab?(url, false)
            }
            let copy = UIAction(title: BrowserAction.copyLink.menuTitle, image: UIImage(systemName: BrowserAction.copyLink.symbol)) { _ in self?.copyLink(url) }
            let later = UIAction(title: BrowserAction.saveForLater.menuTitle, image: UIImage(systemName: BrowserAction.saveForLater.symbol)) { _ in self?.saveLinkForLater(url) }   // V34.3
            // V26: Peek — de link in een zwevend voorbeeld boven deze pagina.
            let peek = UIAction(title: "Open in Peek", image: UIImage(systemName: "eye")) { _ in self?.onPeek?(url) }
            // V17.1: op iPad (meerdere vensters mogelijk) ook "Open in nieuw venster".
            let window = UIAction(title: "Open in New Window", image: UIImage(systemName: "rectangle.badge.plus")) { _ in
                WindowOpener.open(url, isPrivate: self?.isPrivate ?? false)   // V34.2
            }
            var openers: [UIMenuElement] = UIApplication.shared.supportsMultipleScenes && UIDevice.current.userInterfaceIdiom == .pad
                ? [open, background, window] : [open, background]
            if V26Prefs.peekEnabled(), self?.onPeek != nil { openers.insert(peek, at: 1) }
            let others = suggested.filter { element in
                guard let action = element as? UIAction else { return true }
                return !action.title.localizedCaseInsensitiveContains("reading list") && !action.title.localizedCaseInsensitiveContains("copy link")
            }
            return UIMenu(children: [UIMenu(options: .displayInline, children: openers),
                                     UIMenu(options: .displayInline, children: ([later, copy] as [UIMenuElement]) + others)])
        })
    }
    #endif
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        // V29: invulvenster in plaats van altijd annuleren.
        guard isVisibleTab || webView === authenticationWebView else { completionHandler(nil); return }
        PageDialog.ask(in: webView, title: frame.securityOrigin.host.isEmpty ? "This page asks" : frame.securityOrigin.host + " asks",
                       message: String(prompt.prefix(600)), fields: [.init(placeholder: "", value: defaultText ?? "")]) { completionHandler($0?.first) }
    }
    #if os(macOS)
    /// V29: bestanden kiezen om te uploaden. Zonder deze functie doet een uploadknop op de Mac niets.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        guard let window = webView.window else { completionHandler(nil); return }
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }
    #endif
}


#if os(iOS)
// ── V17: rand-veeg op iPhone/iPad ─────────────────────────────────────────────────────────
extension WebSession: UIGestureRecognizerDelegate {
    /// Wordt aangeroepen tijdens de veeg. Pas bij het loslaten (`.ended`) beslissen we: ver genoeg
    /// (meer dan 90 punten) naar rechts geveegd en geen vorige pagina → "terug" = tab sluiten.
    @objc func edgeSwipe(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard gesture.state == .ended, !canGoBack else { return }
        let distance = gesture.translation(in: gesture.view).x
        if distance > 90 { goBack() }     // goBack() roept onCannotGoBack aan → tab dicht
    }
    /// Laat onze veeg tegelijk met WebKit's eigen gebaren werken (anders blokkeren ze elkaar).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    /// V30.1: knijpen om samen te vatten (één keer per gebaar).
    @objc func pinchToSummarize(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began: pinchFired = false
        case .changed:
            let scroll = webView.scrollView
            guard !pinchFired, pinch.scale < 0.62, scroll.zoomScale <= scroll.minimumZoomScale + 0.02,
                  !isFullscreen, !showsNewTabPage, currentURL != nil else { return }
            pinchFired = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onPinchSummarize?()
        default: break
        }
    }
    /// Alleen reageren als er echt geen vorige pagina is (anders doet WebKit het terug-vegen).
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UIScreenEdgePanGestureRecognizer ? !canGoBack : true
    }
}
#endif
