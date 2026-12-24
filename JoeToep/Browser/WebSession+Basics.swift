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

    // MARK: Leesweergave (⌥⌘R) — rustige weergave van het artikel, op de pagina zelf (geen netwerk).
    func toggleReader() {
        webView.evaluateJavaScript(Self.readerScript) { [weak self] result, _ in
            guard let self else { return }
            MainActor.assumeIsolated {
                switch (result as? Int) ?? -1 {
                case 1: self.isReaderActive = true
                case 0: self.isReaderActive = false
                default: self.showNotice(.information, "No article found", "Reader view works on pages with a longer piece of text.")
                }
            }
        }
    }
    static let readerScript = #"""
    (()=>{
      const old=document.getElementById('joetoep-reader');
      if(old){ old.remove(); document.documentElement.style.overflow=window.__joetoepReaderOverflow||''; return 0; }
      // V29: het kleinste vak dat (bijna) alle lopende tekst bevat. Voorheen won één hoofdstuk als een artikel in
      // losse secties is verdeeld (Wikipedia mobiel).
      const size=new Map();
      document.querySelectorAll('p').forEach(p=>{ if(p.closest('nav,footer,aside,form,[role=navigation]')) return;
        const n=p.textContent.trim().length; if(n<=60) return; for(let e=p.parentElement;e;e=e.parentElement) size.set(e,(size.get(e)||0)+n); });
      const len=e=>size.get(e)||0;
      let best=document.body;
      for(let next=best;next;){ best=next; next=[...best.children].find(c=>c.tagName!=='P'&&len(c)>=0.8*len(best)); }
      if(len(best)<600) return -1;
      const box=document.createElement('div'); box.id='joetoep-reader';
      const dark=matchMedia('(prefers-color-scheme: dark)').matches;
      box.style.cssText='position:fixed;inset:0;z-index:2147483646;overflow:auto;background:'+(dark?'#1c1c1e':'#fbfaf7')+';color:'+(dark?'#e8e6e1':'#1d1d1f')+';font:19px/1.65 -apple-system,"New York",Georgia,serif;';
      const inner=document.createElement('div'); inner.style.cssText='max-width:680px;margin:0 auto;padding:56px 24px 120px;';
      const h=document.createElement('h1'); h.textContent=(document.querySelector('h1')||{}).textContent||document.title; h.style.cssText='font:700 32px/1.2 -apple-system,sans-serif;margin:0 0 24px';
      inner.appendChild(h);
      const clone=best.cloneNode(true);
      clone.querySelectorAll('script,style,nav,aside,footer,form,iframe,button,[aria-hidden=true],.ad,.ads,[class*=share],[class*=related],[role=navigation],.infobox,.navbox,.reflist,.mw-editsection,.hatnote').forEach(e=>e.remove());
      clone.querySelectorAll('*').forEach(e=>{ e.removeAttribute('style'); e.removeAttribute('class'); });
      clone.querySelectorAll('img').forEach(i=>{ i.style.cssText='max-width:100%;height:auto;border-radius:8px'; });
      clone.querySelectorAll('a').forEach(a=>{ a.style.color='inherit'; });
      inner.appendChild(clone);
      const close=document.createElement('div'); close.textContent='✕'; close.title='Close reader view (⌥⌘R)';
      close.style.cssText='position:fixed;top:14px;right:18px;cursor:pointer;font:600 16px -apple-system;opacity:.6;padding:6px 10px';
      close.onclick=()=>{ box.remove(); document.documentElement.style.overflow=window.__joetoepReaderOverflow||''; };
      box.appendChild(close); box.appendChild(inner);
      const esc=e=>{ if(!box.isConnected) removeEventListener('keydown',esc,true); else if(e.key==='Escape'){ e.preventDefault(); e.stopPropagation(); close.onclick(); removeEventListener('keydown',esc,true); } };
      addEventListener('keydown',esc,true);
      window.__joetoepReaderOverflow=document.documentElement.style.overflow; document.documentElement.style.overflow='hidden';
      document.body.appendChild(box); return 1;
    })()
    """#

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
