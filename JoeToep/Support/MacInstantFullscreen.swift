#if os(macOS)
import AppKit
import WebKit

/// V28 — directe fullscreen. De webview verhuist in één beeldje naar een randloos zwart venster dat het
/// hele scherm bedekt. Geen nieuwe macOS-Space, dus geen schuif-animatie — ook niet als het JoeToep-venster
/// zelf al in macOS-fullscreen staat. De rest van de interface blijft eronder gewoon staan (geen hertekening),
/// waardoor teruggaan net zo snel is. Zie Resources/instantFullscreen.js voor de kant van de pagina.
@MainActor
final class MacInstantFullscreen {
    static let modeKey = "instantFullscreenV28"
    enum Mode: String, CaseIterable, Identifiable {
        case all, youtube, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "Instant, on every website"
            case .youtube: "Instant, only on YouTube"
            case .off: "macOS animation (separate Space)"
            }
        }
    }
    static var mode: Mode { Mode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .all }

    /// Randloze vensters krijgen standaard geen toetsenbord; dit venster wel.
    final class StageWindow: NSWindow {
        var onEscape: () -> Void = {}
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        override func sendEvent(_ event: NSEvent) {
            super.sendEvent(event)
            // Vangnet: reageert de pagina niet op Esc (vastgelopen), dan sluit het venster zichzelf.
            if event.type == .keyDown, event.keyCode == 53 { onEscape() }
        }
    }

    private var stage: StageWindow?
    private weak var webView: WKWebView?
    private weak var host: NSView?
    private weak var homeWindow: NSWindow?
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    var isActive: Bool { stage != nil }
    /// De pagina moet weten dat fullscreen voorbij is (als het venster zelf besloot te sluiten).
    var leavePage: () -> Void = {}

    @discardableResult
    func enter(_ webView: WKWebView) -> Bool {
        guard stage == nil, let host = webView.superview as? WebHostNSView,
              let home = host.window, home.isVisible, let screen = home.screen ?? NSScreen.main else { return false }
        self.webView = webView; self.host = host; homeWindow = home
        let window = StageWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.backgroundColor = .black
        window.isOpaque = true; window.hasShadow = false
        window.isMovable = false
        window.title = home.title
        window.collectionBehavior = [.managed, .fullScreenAuxiliary, .ignoresCycle]
        window.level = Self.coverLevel
        window.setFrame(screen.frame, display: false)
        window.onEscape = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.stage === window else { return }
                self.leavePage(); self.leave()
            }
        }
        stage = window
        // Eerst het venster tonen, dan pas de webview erin: anders voelt de pagina zich even "verborgen".
        window.orderFrontRegardless()
        if let content = window.contentView {
            webView.frame = content.bounds
            webView.autoresizingMask = [.width, .height]
            content.addSubview(webView)
        }
        if NSApp.isActive { window.makeKeyAndOrderFront(nil) }
        window.makeFirstResponder(webView)
        observe(window)
        return true
    }

    func leave() {
        guard let window = stage else { return }
        stage = nil
        for (center, token) in tokens { center.removeObserver(token) }
        tokens.removeAll()
        let wasKey = window.isKeyWindow
        if let webView, webView.window === window {
            if let host { (host as? WebHostNSView)?.adopt(webView) } else { webView.removeFromSuperview() }
            homeWindow?.displayIfNeeded()
            if wasKey, let homeWindow { homeWindow.makeKeyAndOrderFront(nil); homeWindow.makeFirstResponder(webView) }
        }
        window.orderOut(nil)
        window.close()
        webView = nil; host = nil
    }

    /// Boven de menubalk en het Dock, zodat er niets hoeft weg te schuiven.
    private static let coverLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)

    private func observe(_ window: StageWindow) {
        func add(_ center: NotificationCenter, _ name: Notification.Name, object: Any? = nil, _ body: @escaping @MainActor (Notification) -> Void) {
            tokens.append((center, center.addObserver(forName: name, object: object, queue: .main) { note in
                nonisolated(unsafe) let note = note
                MainActor.assumeIsolated { body(note) }
            }))
        }
        let center = NotificationCenter.default
        add(center, NSApplication.didChangeScreenParametersNotification) { [weak self, weak window] _ in
            guard let self, let window, let screen = window.screen ?? self.homeWindow?.screen ?? NSScreen.main else { return }
            window.setFrame(screen.frame, display: true)
        }
        add(center, NSApplication.didBecomeActiveNotification) { [weak window] _ in window?.level = Self.coverLevel }
        // Andere app op HETZELFDE scherm → die mag eroverheen (⌘-Tab). Werk je op een ander scherm, dan blijft
        // de video daar gewoon schermvullend, zonder menubalk eroverheen.
        add(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification) { [weak window] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                guard let window, !NSApp.isActive else { return }
                guard ScreenFocusMonitor.screenID(of: app) == ScreenFocusMonitor.id(of: window.screen) else { return }
                window.level = .normal
                window.order(.below, relativeTo: 0)
            }
        }
        add(center, NSWindow.willCloseNotification, object: homeWindow) { [weak self] _ in self?.leavePage(); self?.leave() }
    }
}
#endif
