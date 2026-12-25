// V28 (Mac) — directe fullscreen. WebKit's eigen fullscreen maakt altijd een tweede venster op een eigen
// macOS-Space; dat kost bijna een seconde animatie (en twee als JoeToep zelf al fullscreen staat).
// Hier zetten we het gevraagde element zelf in de "top layer" van de pagina (dezelfde laag als echte
// fullscreen, dus ongevoelig voor transform/overflow/z-index van de site) en melden we het aan de app,
// die de webview in één beeldje schermvullend maakt. Voor de pagina gedraagt alles zich als de gewone
// Fullscreen-API: document.fullscreenElement, fullscreenchange, exitFullscreen en Esc.
(() => {
  "use strict";
  if (window.JoeToepInstantFS || window.JOETOEP_MOBILE) return;
  const mode = window.JOETOEP_INSTANT_FS || "off";
  const youtube = /(^|\.)youtube\.com$/.test(location.hostname);
  const enabled = () => mode === "all" || (mode === "youtube" && youtube);
  window.JoeToepInstantFS = Object.freeze({ enabled, active: () => Boolean(current) });
  let current = null, undo = null;
  if (!enabled()) return;

  const EP = Element.prototype, DP = Document.prototype;
  const nativeRequest = EP.requestFullscreen || EP.webkitRequestFullscreen;
  const nativeExit = DP.exitFullscreen || DP.webkitExitFullscreen;
  const getter = name => Object.getOwnPropertyDescriptor(DP, name)?.get;
  const nativeElement = getter("fullscreenElement") || getter("webkitFullscreenElement") || (() => null);

  const fire = el => {
    for (const type of ["fullscreenchange", "webkitfullscreenchange"])
      (el?.isConnected ? el : document).dispatchEvent(new Event(type, { bubbles: true, composed: true }));
  };
  // De bridge (andere JS-wereld) ziet alleen DOM: daarom attributen + een gewoon event.
  const signal = () => document.dispatchEvent(new Event("joetoep-instant-fullscreen"));

  const mount = el => {
    if (el === document.documentElement || el === document.body) return () => {};
    const before = getComputedStyle(el);
    const background = before.backgroundColor;
    const soft = { color: before.color, padding: before.padding, overflow: before.overflow };
    const hard = { position: "fixed", inset: "0", width: "100%", height: "100%", "max-width": "none", "max-height": "none",
      "min-width": "0", "min-height": "0", margin: "0", border: "0", transform: "none", "box-sizing": "border-box", "z-index": "2147483647",
      "background-color": !background || background === "transparent" || /,\s*0\)$/.test(background) ? "#000" : background };
    if (el instanceof HTMLVideoElement) hard["object-fit"] = "contain";
    const saved = [];
    const set = (key, value, priority) => {
      saved.push([key, el.style.getPropertyValue(key), el.style.getPropertyPriority(key)]);
      el.style.setProperty(key, value, priority);
    };
    for (const key in soft) if (!el.style.getPropertyValue(key)) set(key, soft[key], "");
    for (const key in hard) set(key, hard[key], "important");
    let popover = false;
    if (typeof el.showPopover === "function" && !el.hasAttribute("popover") && !(window.HTMLDialogElement && el instanceof HTMLDialogElement)) {
      try { el.setAttribute("popover", "manual"); el.showPopover(); popover = true; }
      catch (_) { el.removeAttribute("popover"); }
    }
    return () => {
      if (popover) { try { el.hidePopover(); } catch (_) {} el.removeAttribute("popover"); }
      for (const [key, value, priority] of saved.reverse()) {
        if (value) el.style.setProperty(key, value, priority); else el.style.removeProperty(key);
      }
    };
  };

  // V34.2: haalt een site het element weg (volgende aflevering, venster gesloten), dan is fullscreen voorbij. Dat bleek
  // pas als iemand document.fullscreenElement opvroeg; tot dan bleef het hele scherm bezet. Kijkt alleen mee tijdens fullscreen.
  const gone = new MutationObserver(() => { if (current && !current.isConnected) leave(); });
  const enter = el => {
    if (current === el) return;
    const previous = current;
    if (undo) { undo(); undo = null; previous?.removeAttribute?.("data-joetoep-fs"); }
    current = el;
    undo = mount(el);
    gone.observe(document, { childList: true, subtree: true });
    el.setAttribute("data-joetoep-fs", "");
    document.documentElement.setAttribute("data-joetoep-instantfs", "");
    signal();
  };
  const leave = () => {
    const el = current;
    if (!el) return false;
    current = null; gone.disconnect();
    const restore = undo; undo = null;
    el.removeAttribute("data-joetoep-fs");
    document.documentElement.removeAttribute("data-joetoep-instantfs");
    try { restore?.(); } catch (_) {}
    signal();
    queueMicrotask(() => fire(el));
    return true;
  };

  function request(...args) {
    const el = this;
    // Zelfde regel als de browser: zonder gebaar van de gebruiker geen fullscreen (reclame!). Op YouTube
    // vraagt JoeToep het soms zelf aan (automatische fullscreen).
    if (!youtube && navigator.userActivation && !navigator.userActivation.isActive) return Promise.reject(new TypeError("Fullscreen needs a user gesture"));
    if (!el.isConnected || el.ownerDocument !== document) return Promise.reject(new TypeError("Element is not in the document"));
    if (document.pictureInPictureElement && el.contains(document.pictureInPictureElement)) return nativeRequest ? nativeRequest.apply(el, args) : Promise.reject(new TypeError());
    enter(el);
    queueMicrotask(() => { if (current === el) fire(el); });
    return Promise.resolve();
  }
  function exit() {
    if (leave()) return Promise.resolve();
    return nativeExit && nativeElement.call(document) ? nativeExit.call(document) : Promise.resolve();
  }
  const visible = () => {
    // Element door de site verwijderd: volgens de standaard is fullscreen dan voorbij.
    if (current && !current.isConnected) leave();
    if (!current) return nativeElement.call(document) || null;
    let el = current;
    for (let root = el.getRootNode(); root !== document && root.host; root = el.getRootNode()) el = root.host;
    return el;
  };
  for (const key of ["requestFullscreen", "webkitRequestFullscreen", "webkitRequestFullScreen"]) {
    if (key === "requestFullscreen" || key in EP) Object.defineProperty(EP, key, { value: request, configurable: true, writable: true });
  }
  for (const key of ["exitFullscreen", "webkitExitFullscreen", "webkitCancelFullScreen"]) {
    if (key === "exitFullscreen" || key in DP) Object.defineProperty(DP, key, { value: exit, configurable: true, writable: true });
  }
  for (const key of ["fullscreenElement", "webkitFullscreenElement", "webkitCurrentFullScreenElement"])
    Object.defineProperty(DP, key, { get: visible, configurable: true });
  for (const key of ["fullscreen", "webkitIsFullScreen"])
    Object.defineProperty(DP, key, { get: () => Boolean(visible()), configurable: true });
  for (const key of ["fullscreenEnabled", "webkitFullscreenEnabled"])
    Object.defineProperty(DP, key, { get: () => true, configurable: true });

  // Esc verlaat fullscreen altijd, vóór de site hem ziet (net als in elke browser).
  window.addEventListener("keydown", e => {
    if (!current || e.key !== "Escape" || !e.isTrusted) return;
    e.preventDefault(); e.stopImmediatePropagation(); leave();
  }, true);
  // Opdracht van de app (andere tab, PiP, venster weg).
  document.addEventListener("joetoep-instantfs-exit", leave);
  window.addEventListener("pagehide", leave);
  document.addEventListener("yt-navigate-finish", () => { visible(); });
})();
