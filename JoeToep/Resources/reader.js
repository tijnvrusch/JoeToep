/* JoeToep V34.3: de leesweergave — het artikel zelf, rustig opgemaakt, over de pagina heen. Niets gaat naar een server.
 * Draait in de bridge-wereld: de site kan hem niet zien of verstoren, en strenge sites (CSP) kunnen de opmaak niet tegenhouden.
 *   JoeToepReader.toggle(stijl)  open of dicht; 1 = open, 0 = dicht, -1 = geen artikel gevonden
 *   JoeToepReader.style(stijl)   { size, theme, font } aanpassen terwijl hij open is
 *   JoeToepReader.texts()        de alinea's om voor te lezen
 *   JoeToepReader.first()        de eerste alinea die je nu ziet
 *   JoeToepReader.mark(i)        alinea i oplichten en in beeld brengen (-1 = geen)
 * Meldt aan de app: readerClosed (Esc) en readerTap (tik op een alinea tijdens het voorlezen).
 */
(() => {
  'use strict';
  if (window.JoeToepReader) return;
  const ID = 'joetoep-reader';
  const post = message => { try { window.webkit?.messageHandlers?.joeToepLinks?.postMessage(message); } catch (_) {} };
  const FONTS = { serif: '"New York","Iowan Old Style",Georgia,serif', sans: '-apple-system,system-ui,sans-serif', rounded: 'ui-rounded,"SF Pro Rounded",-apple-system,sans-serif' };
  const THEMES = ['auto', 'light', 'sepia', 'dark'];
  let box = null, parts = [], marked = -1, overflow = '', touchedAt = 0;

  // Alles terug naar de standaard van de browser (all: revert): zo lekt er geen opmaak van de site naar binnen.
  const CSS = `
  #${ID},#${ID} *{all:revert;box-sizing:border-box}
  #${ID}{--jt-bg:#fbfaf7;--jt-fg:#1d1d1f;--jt-dim:#6e6e73;--jt-line:#0000001f;--jt-now:#ffd60a55;position:fixed;inset:0;z-index:2147483646;overflow:auto;
    overscroll-behavior:contain;-webkit-overflow-scrolling:touch;background:var(--jt-bg);color:var(--jt-fg);font:var(--jt-size,19px)/1.62 var(--jt-font,serif);-webkit-text-size-adjust:100%;color-scheme:light}
  #${ID}[data-theme=sepia]{--jt-bg:#f6ecd9;--jt-fg:#4a3b28;--jt-dim:#8a765a;--jt-line:#4a3b2826;--jt-now:#e0a94a66}
  #${ID}[data-theme=dark]{--jt-bg:#1c1c1e;--jt-fg:#e8e6e1;--jt-dim:#98989d;--jt-line:#ffffff26;--jt-now:#ffd60a33;color-scheme:dark}
  @media (prefers-color-scheme:dark){#${ID}[data-theme=auto]{--jt-bg:#1c1c1e;--jt-fg:#e8e6e1;--jt-dim:#98989d;--jt-line:#ffffff26;--jt-now:#ffd60a33;color-scheme:dark}}
  #${ID}>article{display:block;max-width:36em;margin:0 auto;padding:48px 22px 160px;overflow-wrap:break-word;hyphens:auto}
  #${ID} h1,#${ID} h2,#${ID} h3,#${ID} h4{font-family:-apple-system,system-ui,sans-serif;line-height:1.22;hyphens:manual;margin:1.7em 0 .5em}
  #${ID} h1{font-size:1.7em;margin:0 0 .3em}#${ID} h2{font-size:1.32em}#${ID} h3{font-size:1.14em}#${ID} h4{font-size:1em}
  #${ID} .jt-about{font:.74em/1.4 -apple-system,system-ui,sans-serif;color:var(--jt-dim);margin:0 0 2.2em}
  #${ID} p{margin:0 0 1.05em}#${ID} li{margin:0 0 .45em}
  #${ID} a{color:inherit;text-decoration-color:var(--jt-dim);text-underline-offset:.15em}
  #${ID} img,#${ID} svg,#${ID} picture{max-width:100%;height:auto;border-radius:10px}
  #${ID} figure{margin:1.4em 0}#${ID} figcaption{font-size:.78em;color:var(--jt-dim);margin-top:.5em}
  #${ID} blockquote{margin:1.2em 0;padding:0 0 0 1em;border-left:3px solid var(--jt-line);color:var(--jt-dim)}
  #${ID} pre{overflow:auto;padding:14px;border-radius:10px;background:var(--jt-line);font-size:.8em;hyphens:none}
  #${ID} code{font-size:.86em;hyphens:none}
  #${ID} table{display:block;overflow:auto;border-collapse:collapse;font-size:.85em}#${ID} td,#${ID} th{border:1px solid var(--jt-line);padding:6px 9px;text-align:left}
  #${ID} [data-jt-now]{background:var(--jt-now);border-radius:6px;box-shadow:0 0 0 6px var(--jt-now)}`;
  let sheet = null;
  const addStyle = () => {
    try {
      if (!sheet) { sheet = new CSSStyleSheet(); sheet.replaceSync(CSS); }
      if (![...document.adoptedStyleSheets].includes(sheet)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
      return;
    } catch (_) { sheet = null; }
    const style = document.createElement('style'); style.textContent = CSS; box.prepend(style);   // oudere systemen
  };

  // V29: het kleinste vak dat (bijna) alle lopende tekst bevat. Voorheen won één hoofdstuk als een artikel in losse secties
  // is verdeeld (Wikipedia mobiel).
  function findArticle() {
    const size = new Map();
    for (const p of document.querySelectorAll('p')) {
      if (p.closest(`nav,footer,aside,form,[role=navigation],#${ID}`)) continue;
      const n = p.textContent.trim().length;
      if (n <= 60) continue;
      for (let e = p.parentElement; e; e = e.parentElement) size.set(e, (size.get(e) || 0) + n);
    }
    const len = e => size.get(e) || 0;
    let best = document.body;
    if (!best) return null;
    for (let next = best; next;) { best = next; next = [...best.children].find(c => c.tagName !== 'P' && len(c) >= 0.8 * len(best)); }
    return len(best) < 600 ? null : best;
  }
  const JUNK = 'script,style,link,nav,aside,footer,form,iframe,object,embed,video,audio,canvas,button,input,select,textarea,template,dialog,[aria-hidden=true],[hidden],' +
    '.ad,.ads,[class*=share],[class*=related],[role=navigation],[role=dialog],.infobox,.navbox,.reflist,.mw-editsection,.hatnote,.metadata,.ambox,.sidebar,.toc,#toc,.noprint,.mw-references-wrap';
  function clean(source) {
    const clone = source.cloneNode(true);
    clone.querySelectorAll(JUNK).forEach(e => e.remove());
    for (const img of clone.querySelectorAll('img')) {
      // Plaatjes die de site pas bij het scrollen laadt.
      const real = img.getAttribute('data-src') || img.getAttribute('data-original') || img.getAttribute('data-lazy-src');
      if (real && /^(https?:|\/)/i.test(real) && !/^https?:/i.test(img.getAttribute('src') || '')) img.setAttribute('src', real);
      img.loading = 'lazy'; img.removeAttribute('width'); img.removeAttribute('height'); img.removeAttribute('sizes');
      if (!img.getAttribute('src') && !img.getAttribute('srcset')) img.remove();
    }
    // Zonder namen en opmaak van de site. Ook geen id's: een script van de site mag de kopie niet voor het origineel aanzien.
    for (const e of [clone, ...clone.querySelectorAll('*')]) {
      for (const name of e.getAttributeNames()) if (/^(style|class|id|contenteditable|autofocus|tabindex|on.*)$/i.test(name)) e.removeAttribute(name);
      if (e.tagName === 'A' && /^\s*javascript:/i.test(e.getAttribute('href') || '')) e.removeAttribute('href');
    }
    return clone;
  }
  const SPOKEN = 'h1,h2,h3,h4,h5,h6,p,li,blockquote,dt,dd,figcaption';
  const spokenText = e => {
    const copy = e.cloneNode(true);
    copy.querySelectorAll('sup,rt,rp').forEach(x => x.remove());      // [1], voetnoten
    return copy.textContent.replace(/\s+/g, ' ').trim();
  };

  function applyStyle(options) {
    if (!box) return false;
    const o = options && typeof options === 'object' ? options : {};
    const size = Number(o.size);
    if (Number.isFinite(size)) box.style.setProperty('--jt-size', Math.min(40, Math.max(12, size)) + 'px');
    if (THEMES.includes(o.theme)) box.dataset.theme = o.theme; else if (!box.dataset.theme) box.dataset.theme = 'auto';
    if (Object.hasOwn(FONTS, o.font)) box.style.setProperty('--jt-font', FONTS[o.font]);
    return true;
  }
  function open(options) {
    const best = findArticle();
    if (!best) return -1;
    const clone = clean(best);
    const heading = (document.querySelector('h1')?.textContent || document.title || '').replace(/\s+/g, ' ').trim();
    // De kop staat al bovenaan; niet nog eens.
    const own = clone.querySelector('h1'); if (own && own.textContent.replace(/\s+/g, ' ').trim() === heading) own.remove();
    box = document.createElement('div'); box.id = ID; box.lang = document.documentElement.lang || '';
    box.setAttribute('role', 'document');
    const article = document.createElement('article');
    const h = document.createElement('h1'); h.textContent = heading;
    const about = document.createElement('div'); about.className = 'jt-about';
    const words = clone.textContent.trim().split(/\s+/).length;
    about.textContent = [location.hostname.replace(/^www\./, ''), Math.max(1, Math.round(words / 230)) + ' min read'].filter(Boolean).join(' · ');
    article.append(h, about, clone); box.append(article);
    parts = [...article.querySelectorAll(SPOKEN)].filter(e => !e.querySelector(SPOKEN) && spokenText(e));
    marked = -1; touchedAt = 0;
    applyStyle(options); addStyle();
    for (const name of ['wheel', 'touchmove']) box.addEventListener(name, () => { touchedAt = Date.now(); }, { passive: true });
    box.addEventListener('click', e => {
      if (marked < 0 || e.target.closest?.('a') || String(window.getSelection?.() || '')) return;
      const i = parts.findIndex(p => p.contains(e.target));
      if (i >= 0) { touchedAt = 0; post({ event: 'readerTap', index: i }); }
    });
    addEventListener('keydown', escape, true);
    overflow = document.documentElement.style.overflow; document.documentElement.style.overflow = 'hidden';
    document.body.append(box);
    return 1;
  }
  function close(tell) {
    if (!box) return 0;
    box.remove(); box = null; parts = []; marked = -1;
    removeEventListener('keydown', escape, true);
    document.documentElement.style.overflow = overflow;
    if (sheet) try { document.adoptedStyleSheets = [...document.adoptedStyleSheets].filter(s => s !== sheet); } catch (_) {}
    if (tell) post({ event: 'readerClosed' });
    return 0;
  }
  // Haalt de site onze laag weg (nieuwe pagina zonder herladen), dan is hij dicht.
  function alive() { if (box && !box.isConnected) close(true); return Boolean(box); }
  function escape(e) {
    if (!alive() || e.key !== 'Escape') return;
    e.preventDefault(); e.stopPropagation(); close(true);
  }

  window.JoeToepReader = Object.freeze({
    toggle: options => alive() ? close(false) : open(options),
    close: () => close(false),
    isOpen: alive,
    style: options => alive() && applyStyle(options),
    texts: () => alive() ? parts.map(spokenText) : [],
    first: () => {
      if (!alive()) return 0;
      const i = parts.findIndex(p => p.getBoundingClientRect().bottom > 60);
      return Math.max(0, i);
    },
    mark: i => {
      if (!alive()) return false;
      if (parts[marked]) parts[marked].removeAttribute('data-jt-now');
      const next = parts[i];
      marked = next ? i : -1;
      if (!next) return false;
      next.setAttribute('data-jt-now', '');
      // Scrol je zelf, dan trekt het voorlezen de pagina niet onder je vinger weg.
      if (Date.now() - touchedAt > 4000) next.scrollIntoView({ block: 'center', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
      return true;
    }
  });
})();
