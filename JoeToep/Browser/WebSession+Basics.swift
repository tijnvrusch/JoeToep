// V28 — Basisfuncties van een volwaardige browser: tab dempen, leesweergave, PDF bewaren.
import Foundation
import WebKit
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

extension WebSession {
    // MARK: Tab dempen — ook video's/geluiden die later op de pagina verschijnen.
    func setTabMuted(_ muted: Bool) {
        isTabMuted = muted
        // V33: de pagina dempen in plaats van de video. YouTube onthoudt een gedempte video voor álle tabs, ook na een
        // herstart; één tab dempen maakte zo ook je andere YouTube-tabs stil.
        if !applyPageMute() { webView.evaluateJavaScript(Self.muteScript(muted), completionHandler: nil) }
        noteAudibility()
        showNotice(.information, muted ? "Tab muted" : "Tab unmuted", muted ? "Press ⌃M to hear this tab again." : "")
    }
    func toggleTabMuted() { setTabMuted(!isTabMuted) }
    /// Na een nieuwe pagina opnieuw toepassen (de JS-toestand verdwijnt bij navigeren).
    func reapplyTabMuteIfNeeded() { if isTabMuted, !applyPageMute() { webView.evaluateJavaScript(Self.muteScript(true), completionHandler: nil) } }

    /// Onthoudt per element of het al gedempt wás: dempen uit zet alleen terug wat JoeToep zelf dempte.
    static func muteScript(_ muted: Bool) -> String {
        """
        (()=>{const S=window.__joetoepMute||(window.__joetoepMute={on:false,before:new Map()});S.on=\(muted);
        const all=()=>document.querySelectorAll('video,audio');
        const hush=m=>{if(!S.on||!m||!('muted' in m))return;if(!S.before.has(m))S.before.set(m,m.muted);if(!m.muted)m.muted=true;};
        if(!S.ready){S.ready=true;
          for(const t of ['play','volumechange','loadedmetadata'])document.addEventListener(t,e=>hush(e.target),true);
          new MutationObserver(l=>{if(S.on&&l.some(x=>x.addedNodes.length))all().forEach(hush)}).observe(document.documentElement,{childList:true,subtree:true});}
        if(S.on)all().forEach(hush);else{for(const [m,was] of S.before)m.muted=was;S.before.clear();}
        return S.before.size})()
        """
    }

    // MARK: V34.3 — bewaren voor later

    /// Een link op de pagina; zijn naam komt van de pagina zelf.
    func saveLinkForLater(_ url: URL) {
        let text = (try? JSONEncoder().encode(url.absoluteString)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        webView.evaluateJavaScript("window.JoeToepLinkTitle ? window.JoeToepLinkTitle(\(text)) : ''", in: nil, in: Self.bridgeWorld) { [weak self] result in
            MainActor.assumeIsolated { self?.saveForLater(title: (try? result.get()) as? String ?? "", url: url) }
        }
    }
    func saveForLater(title: String, url: URL) {
        let library = BrowserLibrary.shared
        let new = library.saveForLater(title: TabTitleSummarizer.cleanPageTitle(title, url: url), url: url)
        let name = library.later.item(for: url, same: BrowserLibrary.sameLater)?.title ?? title
        if new { showNotice(.success, "Saved for later", name, action: "Undo") { library.removeLater(url) } }
        else { showNotice(.information, "Already saved for later", name) }
    }

    /// De video meldt dat hij uit is. Een herhaling begint meteen opnieuw en een reclame telt niet, dus even later nog eens kijken.
    func confirmFinished() {
        let page = currentURL
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self, self.hasPage, self.currentURL == page else { return }
            self.webView.evaluateJavaScript(Self.finishedCheck, in: nil, in: Self.bridgeWorld) { result in
                MainActor.assumeIsolated { if (try? result.get()) as? Bool == true, self.currentURL == page { self.onVideoFinished?() } }
            }
        }
    }
    static let finishedCheck = """
    (() => { const all = [...document.querySelectorAll('video')], main = all.find(v => v.classList.contains('html5-main-video')) || all[0];
      return Boolean(main && main.ended && !document.querySelector('.ad-showing,.ad-interrupting')); })()
    """

    // MARK: Leesweergave (⌥⌘R) — het artikel zelf, rustig opgemaakt over de pagina heen (Resources/reader.js, geen netwerk).
    func toggleReader(then: ((Bool) -> Void)? = nil) {
        guard hasPage else { return }
        reader("toggle(\(ReaderStyle.load().script))") { [weak self] result in
            guard let self else { return }
            switch (result as? Int) ?? -1 {
            case 1: self.isReaderActive = true
            case 0: self.readerDidClose()
            default: self.showNotice(.information, "No article found", "Reader view works on pages with a longer piece of text.")
            }
            then?(self.isReaderActive)
        }
    }
    func closeReader() { reader("close()") { [weak self] _ in self?.readerDidClose() } }
    /// V34.3: dicht, hoe dan ook: knop, Esc, een andere pagina of de site zelf.
    func readerDidClose() {
        if ReaderVoice.shared.reads(self) { ReaderVoice.shared.stop() }
        if isReaderActive { isReaderActive = false }
    }
    func applyReaderStyle(_ style: ReaderStyle) { reader("style(\(style.script))") }
    func markInReader(_ index: Int) { reader("mark(\(index))") }
    /// Eén opdracht: leesweergave open (als dat nog niet zo is) en meteen voorlezen.
    func readAloud() {
        if isReaderActive { listen() } else { toggleReader { [weak self] open in if open { self?.listen() } } }
    }
    /// Voorlezen vanaf de alinea die je nu bovenaan ziet.
    func listen() {
        reader("texts()") { [weak self] result in
            guard let self, let parts = result as? [String], !parts.isEmpty else { return }
            self.reader("first()") { [weak self] first in
                guard let self, self.isReaderActive else { return }
                MediaHub.shared.scan(); MediaHub.shared.pauseAll()   // geen twee stemmen door elkaar
                ReaderVoice.shared.start(parts, from: (first as? Int) ?? 0, title: self.pageTitle ?? parts[0], in: self)
            }
        }
    }
    private func reader(_ call: String, then: ((Any?) -> Void)? = nil) {
        guard hasPage else { then?(nil); return }
        webView.evaluateJavaScript("window.JoeToepReader ? window.JoeToepReader.\(call) : null", in: nil, in: Self.bridgeWorld) { result in
            MainActor.assumeIsolated { then?(try? result.get()) }
        }
    }
    /// Los uit te voeren (tests): laadt de lezer en zet hem open of dicht.
    static var readerScript: String { (bundledScript("reader") ?? "") + "\n;window.JoeToepReader.toggle()" }

    #if os(macOS)
    /// PDF bewaren met een bewaarvenster.
    func savePDFWithPanel() {
        exportPDF { url in
            guard let url else { self.showNotice(.information, "Could not make a PDF", "Try again once the page has loaded."); return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = url.lastPathComponent
            let save = { (response: NSApplication.ModalResponse) in
                guard response == .OK, let target = panel.url else { return }
                try? FileManager.default.removeItem(at: target)
                try? FileManager.default.copyItem(at: url, to: target)
            }
            if let window = self.webView.window { panel.beginSheetModal(for: window, completionHandler: save) }
            else { save(panel.runModal()) }
        }
    }
    #endif
}
