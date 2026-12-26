// V34.2: de scripts die JoeToep in elke webpagina zet, op rare pagina's en in willekeurige volgorde (jsdom).
// De klok, de timers en de video zijn nagebootst; "echte" aanrakingen (isTrusted) kan jsdom niet maken, die geeft `trusted` door.
// Alleen één groep draaien:  ONLY=cookies node Scripts/test_v342_scripts.cjs     Andere reeks:  SEED=123 node Scripts/test_v342_scripts.cjs
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const { JSDOM, VirtualConsole } = require('jsdom');
const read = name => fs.readFileSync(path.join(__dirname, '../JoeToep/Resources/', name + '.js'), 'utf8');
const tests = [];
const test = (name, body) => tests.push([name, body]);

/// Een pagina met nagebootste klok en timers. Alles wat een script fout laat gaan (ook in een timer) komt in `errors`.
function page(html = '', { url = 'https://www.voorbeeld.nl/pagina', prefix = '', scripts = [], before, whole, contentType } = {}) {
  const errors = [];
  const virtualConsole = new VirtualConsole();
  virtualConsole.on('jsdomError', e => errors.push(e.detail || e));
  const dom = new JSDOM(whole ?? `<!doctype html><html><head></head><body>${html}</body></html>`,
    { url, runScripts: 'outside-only', pretendToBeVisual: false, virtualConsole, ...(contentType ? { contentType } : {}) });
  const w = dom.window, d = w.document;
  let now = 1_000_000, serial = 0;
  const timers = new Map();
  w.Date.now = () => now;
  w.setTimeout = (fn, ms = 0, ...args) => { timers.set(++serial, { at: now + Math.max(0, Number(ms) || 0), fn, args, id: serial }); return serial; };
  w.clearTimeout = id => { timers.delete(id); };
  w.setInterval = (fn, ms) => { timers.set(++serial, { at: now + ms, every: Math.max(1, ms), fn, args: [], id: serial }); return serial; };
  w.clearInterval = w.clearTimeout;
  w.requestAnimationFrame = fn => w.setTimeout(() => fn(now), 16);
  w.cancelAnimationFrame = w.clearTimeout;
  w.matchMedia ??= () => ({ matches: false, addEventListener() {}, removeEventListener() {} });
  // jsdom rekent geen opmaak uit: alles is zichtbaar en even groot, behalve wat display:none heeft.
  w.Element.prototype.getBoundingClientRect = function () { return { x: 0, y: 0, left: 0, top: 0, width: 120, height: 40, right: 120, bottom: 40 }; };
  w.Element.prototype.scrollIntoView = function () {};
  // Echte (trusted) gebeurtenissen: dezelfde gebeurtenis, maar elke luisteraar ziet isTrusted = true.
  const real = new WeakSet(), wrappers = new WeakMap(), ET = w.EventTarget.prototype;
  const nativeAdd = ET.addEventListener, nativeRemove = ET.removeEventListener;
  const wrap = fn => {
    if (typeof fn !== 'function') return fn;
    if (!wrappers.has(fn)) wrappers.set(fn, function (e) {
      return fn.call(this, !real.has(e) ? e : new Proxy(e, { get: (t, k) => { if (k === 'isTrusted') return true; const v = Reflect.get(t, k, t); return typeof v === 'function' ? v.bind(t) : v; } }));
    });
    return wrappers.get(fn);
  };
  // Per onderdeel van de pagina bijhouden welke luisteraars er echt zijn (dezelfde nog eens toevoegen telt niet, net als in de browser).
  const listeners = new Map(), key = (type, fn, o) => type + '|' + Boolean(typeof o === 'object' ? o?.capture : o);
  const note = (target, type, fn, o, on) => {
    if (typeof fn !== 'function') return;
    if (!listeners.has(target)) listeners.set(target, new Map());
    const kinds = listeners.get(target), k = key(type, fn, o); if (!kinds.has(k)) kinds.set(k, new Set());
    if (on) kinds.get(k).add(fn); else kinds.get(k).delete(fn);
  };
  ET.addEventListener = function (type, fn, options) { note(this ?? w, type, fn, options, true); return nativeAdd.call(this ?? w, type, wrap(fn), options); };
  ET.removeEventListener = function (type, fn, options) { note(this ?? w, type, fn, options, false); return nativeRemove.call(this ?? w, type, wrap(fn), options); };
  const observers = new Set(), Observer = w.MutationObserver;
  w.MutationObserver = class extends Observer {
    observe(...a) { observers.add(this); return super.observe(...a); }
    disconnect() { observers.delete(this); return super.disconnect(); }
  };
  const p = {
    dom, w, d, errors, timers, observers,
    /// Hoeveel luisteraars een onderdeel van de pagina heeft.
    listening: target => [...(listeners.get(target)?.values() || [])].reduce((n, set) => n + set.size, 0),
    get now() { return now; },
    /// Een taak van de browser zelf (telt niet mee als timer van een script).
    task(fn, ms = 0) { timers.set(++serial, { at: now + ms, fn, args: [], id: serial, browser: true }); },
    get scriptTimers() { return [...timers.values()].filter(t => !t.browser).length; },
    install(...names) { for (const n of names) w.eval(read(n)); return p; },
    $: s => d.querySelector(s),
    /// Laat de microtaken (promises, MutationObservers) lopen.
    settle: async () => { for (let i = 0; i < 4; i++) await new Promise(r => setImmediate(r)); },
    /// Zet de klok vooruit; timers lopen op volgorde, met microtaken ertussen.
    async advance(ms) {
      const end = now + ms;
      for (let round = 0; ; round++) {
        if (round > 20_000 + ms) throw new Error('een script blijft eindeloos bezig');
        await p.settle();
        const next = [...timers.values()].filter(t => t.at <= end).sort((a, b) => a.at - b.at || a.id - b.id)[0];
        if (!next) break;
        now = Math.max(now, next.at);
        if (next.every) next.at += next.every; else timers.delete(next.id);
        try { next.fn(...next.args); } catch (e) { errors.push(e); }
      }
      now = end; await p.settle();
    },
    fire(target, type, init = {}, Kind = 'Event') { const e = new w[Kind](type, { bubbles: true, cancelable: true, composed: true, ...init }); target.dispatchEvent(e); return e; },
    trusted(target, type, init = {}, Kind = 'MouseEvent') { const e = new w[Kind](type, { bubbles: true, cancelable: true, composed: true, ...init }); real.add(e); target.dispatchEvent(e); return e; },
    clean() { assert.deepEqual(errors.map(e => String(e?.stack || e)), [], 'een script gaf een fout'); },
    close() { w.close(); }
  };
  if (prefix) w.eval(prefix);
  before?.(p);
  p.install(...scripts);
  return p;
}
/// Nagebootste video zoals WebKit hem laat werken: de stand verandert meteen, de meldingen (play, pause, seeked …) komen daarna als losse taak.
function media(p, defaults = {}) {
  const w = p.w, store = new WeakMap(), ME = w.HTMLMediaElement.prototype, VE = w.HTMLVideoElement.prototype;
  const base = { paused: true, ended: false, seeking: false, time: 0, duration: 600, ready: 4, rate: 1, defaultRate: 1, volume: 1, muted: false, mode: 'inline', seeks: 0, ...defaults };
  const s = v => { if (!store.has(v)) store.set(v, { ...base }); return store.get(v); };
  const send = (v, ...types) => { for (const type of types) p.task(() => v.dispatchEvent(new w.Event(type))); };
  const def = (proto, key, get, set) => Object.defineProperty(proto, key, { configurable: true, get, set });
  const finite = x => { if (!Number.isFinite(Number(x))) throw new w.TypeError('The provided value is non-finite.'); return Number(x); };
  const end = v => Number.isFinite(s(v).duration) ? s(v).duration : 1e9;
  def(ME, 'paused', function () { return s(this).paused; }); def(ME, 'ended', function () { return s(this).ended; });
  def(ME, 'seeking', function () { return s(this).seeking; }); def(ME, 'readyState', function () { return s(this).ready; });
  def(ME, 'duration', function () { return s(this).ready ? s(this).duration : NaN; });
  def(ME, 'currentTime', function () { return s(this).time; }, function (x) {
    const v = this, st = s(v); st.time = Math.max(0, Math.min(end(v), finite(x))); st.seeks++; st.seeking = true; st.ended = false;
    send(v, 'seeking'); p.task(() => { st.seeking = false; v.dispatchEvent(new w.Event('timeupdate')); v.dispatchEvent(new w.Event('seeked')); }, 20);
  });
  def(ME, 'playbackRate', function () { return s(this).rate; }, function (x) { x = finite(x); if (s(this).rate !== x) { s(this).rate = x; send(this, 'ratechange'); } });
  def(ME, 'defaultPlaybackRate', function () { return s(this).defaultRate; }, function (x) { s(this).defaultRate = finite(x); });
  def(ME, 'volume', function () { return s(this).volume; }, function (x) { x = finite(x); if (x < 0 || x > 1) throw new w.DOMException('volume', 'IndexSizeError'); if (s(this).volume !== x) { s(this).volume = x; send(this, 'volumechange'); } });
  def(ME, 'muted', function () { return s(this).muted; }, function (x) { x = Boolean(x); if (s(this).muted !== x) { s(this).muted = x; send(this, 'volumechange'); } });
  def(ME, 'seekable', function () { const v = this; return { length: s(v).ready ? 1 : 0, start: () => 0, end: () => Number.isFinite(s(v).duration) ? s(v).duration : Math.max(s(v).time, 60) }; });
  def(ME, 'textTracks', () => []);
  def(VE, 'videoWidth', function () { return s(this).ready ? 1920 : 0; }); def(VE, 'videoHeight', function () { return s(this).ready ? 1080 : 0; });
  def(VE, 'webkitPresentationMode', function () { return s(this).mode; }); def(VE, 'webkitDisplayingFullscreen', function () { return s(this).mode === 'fullscreen'; });
  ME.play = function () { const st = s(this); if (st.ended) { st.ended = false; st.time = 0; } if (st.paused) { st.paused = false; send(this, 'play', ...(st.ready > 2 ? ['playing'] : ['waiting'])); } return w.Promise.resolve(); };
  ME.pause = function () { const st = s(this); if (!st.paused) { st.paused = true; send(this, 'timeupdate', 'pause'); } };
  ME.load = function () {};
  VE.webkitSupportsPresentationMode = () => true;
  const setMode = (v, mode) => {
    const st = s(v), was = st.mode; if (was === mode) return; st.mode = mode;
    send(v, 'webkitpresentationmodechanged', ...(mode === 'fullscreen' ? ['webkitbeginfullscreen'] : was === 'fullscreen' ? ['webkitendfullscreen'] : []));
  };
  VE.webkitSetPresentationMode = function (mode) { setMode(this, mode); };
  VE.webkitEnterFullscreen = function () { setMode(this, 'fullscreen'); }; VE.webkitExitFullscreen = function () { setMode(this, 'inline'); };
  return { s, send, setMode,
    /// Het systeem (geen script, geen klik) start of pauzeert: belletje, AirPods uit, knoppen van Apple's speler.
    systemPlay: v => { const st = s(v); if (st.ended) { st.ended = false; st.time = 0; } if (st.paused) { st.paused = false; send(v, 'play', 'playing'); } },
    systemPause: v => { const st = s(v); if (!st.paused) { st.paused = true; send(v, 'timeupdate', 'pause'); } },
    /// Laat de tijd lopen met een `timeupdate` per kwart seconde, tot het einde van de video.
    async run(v, ms) {
      for (let t = 0; t < ms; t += 250) {
        const st = s(v);
        if (!st.paused && !st.ended && v.isConnected) {
          st.time = Math.min(end(v), st.time + 0.25 * st.rate);
          v.dispatchEvent(new w.Event('timeupdate'));
          if (st.time >= end(v)) { st.ended = true; st.paused = true; send(v, 'pause', 'ended'); }
        }
        await p.advance(250);
      }
    } };
}
/// Alle scripts in dezelfde volgorde als de app ze zet (uit WebSession.swift gelezen, dus een nieuw script doet vanzelf mee), met alles aan.
const swift = name => fs.readFileSync(path.join(__dirname, '../JoeToep/', name), 'utf8');
const order = [...swift('Browser/WebSession.swift').matchAll(/installScript\("(\w+)"/g)].map(m => m[1]);
const onPhone = name => name !== 'instantFullscreen', onMac = name => name !== 'phoneLayout';
function everything({ mobile = false, url = YT, html = player, mediaDefaults, ...options } = {}) {
  const posts = [], links = [];
  const p = page(html, { url, ...options, before: q => {
    const w = q.w, yes = keys => keys.split(',').map(k => k + ':true').join(',');
    w.webkit = { messageHandlers: { joeToep: { postMessage: m => posts.push(m) }, joeToepLinks: { postMessage: m => links.push(m) } } };
    if (mobile) Object.defineProperty(w.navigator, 'userAgent', { configurable: true, value: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Mobile/15E148 Safari/604.1' });
    w.eval(`window.JOETOEP_NATIVE_HOST=true;window.JOETOEP_MOBILE=${mobile};window.JOETOEP_TEST=false;window.JOETOEP_IPAD=false;window.JOETOEP_INSTANT_FS="all";window.JOETOEP_QUIET_VIDEO="";
      window.JOETOEP_ADSHIELD={${yes('enabled,skip,fastForward,prune,pruneFeed,dismissWarnings,cosmetic')}};window.JOETOEP_PRIVACY={${yes('gpc,strip,trackers')}};window.JOETOEP_COOKIE_MODE="rejectAll";
      window.JOETOEP_BOOSTS_ALL={"youtube.com":{enabled:true,css:"p{color:red}",site:"youtube.com"}};`);
    q.media = media(q, mediaDefaults);
  } });
  p.scripts = order.filter(mobile ? onPhone : onMac);
  return Object.assign(p, { posts, links, install1: () => p.install(...p.scripts) });
}
/// Telt hoe vaak elk element (op id) is aangeklikt.
function clicks(p) { const n = {}; p.d.addEventListener('click', e => { n[e.target.id] = (n[e.target.id] || 0) + 1; e.preventDefault(); }, true); return n; }
const start = async p => { p.fire(p.d, 'DOMContentLoaded'); await p.advance(300); };

// ── cookieConsent: nooit een antwoord geven dat niet over cookies gaat ───────────────────────────────────
const cookiePage = async html => { const p = page(html, { scripts: ['cookieConsent'] }); const n = clicks(p); await start(p); p.clean(); return n; };
test('cookies: a payment, a login request and an invitation are never declined for you', async () => {
  const links = '<footer><a href="/privacy">Privacy</a> <a href="/cookies">Cookies</a></footer>';
  const bank = `<div id="app"><header>Mijn Bank</header><section><h1>Betaling bevestigen</h1><p>Je betaalt € 249,00 aan Webwinkel BV.</p>
    <div class="knoppen"><button id="ja">Goedkeuren</button><button id="nee">Afwijzen</button></div></section>${links}</div>`;
  const oauth = `<main class="oauth-consent"><h1>Notes wants to access your account</h1><p>By allowing this you consent to share your profile. See the privacy policy.</p>
    <form><button id="ja">Allow</button><button id="nee">Deny</button></form></main>`;
  const invite = `<div id="root"><p>Privacy first</p><article><p>Sam invites you to a meeting on Monday at ten.</p><button id="ja">Accept</button><a id="nee" href="/no">Decline</a></article>${links}</div>`;
  for (const [name, html] of Object.entries({ bank, oauth, invite })) assert.deepEqual(await cookiePage(html), {}, name);
});
test('cookies: a payment stays untouched even while the page also shows a cookie banner', async () => {
  const n = await cookiePage(`<div id="app"><section><p>Je betaalt € 249,00 aan Webwinkel BV.</p><button id="ja">Goedkeuren</button><button id="nee">Afwijzen</button></section>
    <div class="melding"><p>Wij gebruiken cookies om de site te verbeteren.</p><button id="ok">Prima</button><button id="weiger">Weiger</button></div></div>`);
  assert.deepEqual(n, { weiger: 1 });
});
test('cookies: ordinary banners are still refused, with a short or a long button text', async () => {
  const banner = (label, text = 'We use cookies to improve this site.') => `<div class="x"><div><h2>Hi</h2><p>${text}</p></div><div class="b"><button id="ja">OK</button><button id="nee">${label}</button></div></div>`;
  for (const label of ['Decline', 'Reject', 'Deny', 'Weiger', 'Afwijzen', 'Ablehnen', 'Refuser', 'Rechazar', 'Reject all', 'Alles weigeren', 'Only necessary', 'Weiger cookies'])
    assert.deepEqual(await cookiePage(banner(label)), { nee: 1 }, label);
  // "Alles weigeren" is op zichzelf al duidelijk: dan is een privacyblok genoeg, zoals voorheen.
  assert.deepEqual(await cookiePage(banner('Reject all', 'We value your privacy.')), { nee: 1 });
  // Een hele pagina die alleen over cookies gaat (zoals die van YouTube en Google).
  assert.deepEqual(await cookiePage('<h1>Voordat je verdergaat</h1><p>We gebruiken cookies en gegevens.</p><form><button id="nee">Alles afwijzen</button></form>'), { nee: 1 });
});
test('cookies: looking for a banner on a big, busy page stays cheap', async () => {
  const p = page(`<div>${'<p><a href="/x">Lees verder over dit onderwerp</a><b>tekst</b></p>'.repeat(1000)}</div>`);
  let shadow = 0, layout = 0;
  Object.defineProperty(p.w.Element.prototype, 'shadowRoot', { configurable: true, get() { shadow++; return null; } });
  Object.defineProperty(p.w.HTMLElement.prototype, 'innerText', { configurable: true, get() { layout++; return this.textContent; } });   // laat WebKit de opmaak uitrekenen
  p.install('cookieConsent'); p.fire(p.d, 'DOMContentLoaded');
  await p.settle();
  const elements = p.d.querySelectorAll('*').length;
  assert.ok(shadow <= elements * 1.1, `elk element hooguit één keer per ronde bekeken, niet ${(shadow / elements).toFixed(1)} keer`);
  assert.ok(layout < 20, `${layout}x om de opmaak gevraagd voor knoppen die er niet op lijken`);
  p.clean();
});
test('cookies: a numbered list item used as a button does not stop the search', async () => {
  const p = page('<ol><li role="button" value="3"></li></ol>', { scripts: ['cookieConsent'] }), n = clicks(p);
  await start(p); p.clean();
  p.$('ol').insertAdjacentHTML('afterend', '<div class="cookie-melding">Wij gebruiken cookies.<button id="nee">Alles weigeren</button></div>');
  await p.advance(400); p.clean(); assert.deepEqual(n, { nee: 1 });
});
test('cookies: a banner inside a web component is refused too', async () => {
  const p = page('<x-banner></x-banner>', { scripts: ['cookieConsent'] });
  let refused = 0; const root = p.$('x-banner').attachShadow({ mode: 'open' }), inner = p.d.createElement('x-inner'); root.append(inner);
  const button = p.d.createElement('button'); button.setAttribute('data-testid', 'uc-deny-all-button'); button.addEventListener('click', () => refused++);
  inner.attachShadow({ mode: 'open' }).append(button);
  await start(p); await p.advance(1000); assert.equal(refused, 1); p.clean();
});

// ── privacyShield: gewone sites blijven werken ─────────────────────────────────────────────────────────────
const addScript = (p, src, how = 'appendChild') => { const s = p.d.createElement('script'); s.src = src; if (how === 'appendChild') p.d.head.appendChild(s); else p.d.head.insertBefore(s, p.d.head.firstChild); return s; };
test('privacy: "Log in with Facebook" keeps working, the Facebook pixel does not', () => {
  const p = page('', { scripts: ['privacyShield'] });
  for (const src of ['https://connect.facebook.net/nl_NL/sdk.js#xfbml=1&version=v19.0', 'https://connect.facebook.net/en_US/all.js', 'https://connect.facebook.net/en_US/sdk/debug.js'])
    assert.equal(addScript(p, src).isConnected, true, src);
  for (const src of ['https://connect.facebook.net/en_US/fbevents.js', 'https://connect.facebook.net/signals/config/123', 'https://www.googletagmanager.com/gtag/js?id=G-1'])
    assert.equal(addScript(p, src).isConnected, false, src);
  p.clean();
});
test('privacy: the own site of a tracking company still loads its own scripts', () => {
  const p = page('', { url: 'https://www.hotjar.com/pricing', scripts: ['privacyShield'] });
  assert.equal(addScript(p, '/build/app.js').isConnected, true, 'relatief adres');
  assert.equal(addScript(p, 'https://static.hotjar.com/chunk.js', 'insertBefore').isConnected, true, 'eigen subdomein');
  assert.equal(addScript(p, 'https://www.google-analytics.com/analytics.js').isConnected, false, 'een ander volgbedrijf blijft weg');
  const q = page('', { url: 'https://nothotjar.com/', scripts: ['privacyShield'] });
  assert.equal(addScript(q, 'https://static.hotjar.com/c/hotjar-1.js').isConnected, false, 'een naam die erop lijkt telt niet');
  p.clean(); q.clean();
});
test('privacy: a page that waits for a tracker gets "failed" instead of waiting forever', async () => {
  const p = page('', { scripts: ['privacyShield'] });
  const wait = how => new Promise(resolve => { const s = p.d.createElement('script'); s.src = 'https://www.googletagmanager.com/gtm.js'; s.onerror = () => resolve('error'); s.onload = () => resolve('load');
    if (how === 'appendChild') p.d.head.appendChild(s); else p.d.head.insertBefore(s, null); });
  for (const how of ['appendChild', 'insertBefore']) {
    let answer = 'nog niets'; wait(how).then(a => { answer = a; });
    assert.equal(answer, 'nog niets', 'net als bij een echt verzoek nooit meteen'); await p.advance(50);
    assert.equal(answer, 'error', how);
  }
  p.clean();
});
test('privacy: removing a tracking code leaves the rest of the link exactly as it was', () => {
  const p = page('<a id="l">x</a>', { url: 'https://forum.nl/', scripts: ['privacyShield'] }), a = p.$('#l');
  const press = href => { a.href = href; p.trusted(a, 'pointerdown'); return a.href; };
  // Een adres als pad, een lege waarde, een spatie als %20 en een handtekening: opnieuw opschrijven maakt ze stuk.
  assert.equal(press('https://forum.nl/index.php?/topic/12-otters/&utm_source=mail'), 'https://forum.nl/index.php?/topic/12-otters/');
  assert.equal(press('https://cdn.nl/f.pdf?download&fbclid=1&Signature=a%2Fb~c*%20d'), 'https://cdn.nl/f.pdf?download&Signature=a%2Fb~c*%20d');
  assert.equal(press('https://x.nl/a?UTM_Medium=x&utm%5Fsource=y#kop'), 'https://x.nl/a#kop');
  assert.equal(press('https://x.nl/a?b=1&&c=%zz'), 'https://x.nl/a?b=1&&c=%zz', 'niets te halen: niets veranderen');
  p.clean();
});
test('privacy: "si" and "pp" are only tracking codes on YouTube and Spotify, elsewhere they mean something', () => {
  const p = page('<a id="l">x</a>', { url: 'https://forum.nl/showthread.php?t=12&pp=40&page=3', scripts: ['privacyShield'] }), a = p.$('#l');
  const press = href => { a.href = href; p.trusted(a, 'pointerdown'); return a.href; };
  assert.equal(p.w.location.href, 'https://forum.nl/showthread.php?t=12&pp=40&page=3', 'berichten per pagina op een forum');
  assert.equal(press('https://forum.nl/showthread.php?t=12&pp=40'), 'https://forum.nl/showthread.php?t=12&pp=40');
  assert.equal(press('https://www.youtube.com/watch?v=abc&pp=ygU&si=1'), 'https://www.youtube.com/watch?v=abc');
  assert.equal(press('https://youtu.be/abc?si=1'), 'https://youtu.be/abc'); assert.equal(press('https://open.spotify.com/track/1?si=2'), 'https://open.spotify.com/track/1');
  assert.equal(press('https://nietyoutube.com/a?si=1'), 'https://nietyoutube.com/a?si=1'); p.clean();
});

// ── linkBridge: "Open in New Tab" bij elke link ───────────────────────────────────────────────────────────
test('links: a link inside a web component or a drawing is recognised', () => {
  const posts = [], before = p => { p.w.webkit = { messageHandlers: { joeToepLinks: { postMessage: m => posts.push(m) } } }; };
  const p = page('<x-kaart></x-kaart><svg><a id="kaart" href="/stad?utm_source=x"><path></path></a></svg><p id="tekst">x</p><a id="mail" href="mailto:a@b.nl">m</a>', { scripts: ['privacyShield'], before });
  p.install('linkBridge');
  const root = p.$('x-kaart').attachShadow({ mode: 'open' }); root.innerHTML = '<a href="https://x.nl/a?utm_source=x"><b>Lees verder</b></a>';
  const menu = el => { p.trusted(el, 'contextmenu'); return posts.at(-1); };
  assert.deepEqual({ ...menu(root.querySelector('b')) }, { event: 'contextLink', url: 'https://x.nl/a', title: 'Lees verder' });
  assert.equal(menu(p.$('path')).url, 'https://www.voorbeeld.nl/stad?utm_source=x', 'link in een SVG-kaart');
  assert.equal(menu(p.$('#tekst')).url, '', 'geen link: het menu biedt niets aan'); assert.equal(menu(p.$('#mail')).url, '');
  const icon = p.d.createElement('x-icoon'); p.$('#tekst').innerHTML = '<a href="/om">'; p.$('#tekst a').append(icon); icon.attachShadow({ mode: 'open' }).innerHTML = '<i></i>';
  assert.equal(menu(icon.shadowRoot.firstChild).url, 'https://www.voorbeeld.nl/om', 'web component binnen een gewone link');
  assert.equal(posts.length, 5); p.clean();
});

// ── SponsorBlock ────────────────────────────────────────────────────────────────────────────────────────
const YT = 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';
const player = '<div id="movie_player" class="html5-video-player"><video class="html5-main-video"></video><div class="ytp-progress-bar"></div></div>';
const sponsorOptions = { modes: { sponsor: 'skip', selfpromo: 'ask', hook: 'show', filler: 'show', music_offtopic: 'mute' }, colors: {}, titles: {}, notice: true, noticeMs: 4000, markers: true, minimum: 1, once: true };
const seg = (category, start, end, action = 'skip') => ({ category, start, end, action, uuid: `${category}-${start}` });
function sponsorPage(segments, options = {}, video = {}) {
  const p = page(player, { url: YT }), m = media(p, video), v = p.$('video'); p.install('sponsorBlock');
  const skipped = []; p.d.addEventListener('joetoep-sponsor-skipped', () => skipped.push(JSON.parse(p.d.documentElement.dataset.joetoepSponsorSkip)));
  p.w.JoeToepSponsorBlock.set('dQw4w9WgXcQ', segments, { ...sponsorOptions, ...options });
  return { p, m, v, skipped };
}
test('sponsor: a sponsor inside a longer segment that is only shown is still skipped', async () => {
  // "Hook" en "filler" staan standaard op alleen tonen; samen met een sponsor komen ze vaak voor.
  const { p, m, v, skipped } = sponsorPage([seg('hook', 2, 60), seg('sponsor', 10, 25)]);
  v.play(); await m.run(v, 11_000);
  assert.deepEqual(skipped.map(s => s.category), ['sponsor']); assert.ok(m.s(v).time >= 25, 'sprong naar het einde van de sponsor'); p.clean();
});
test('sponsor: overlapping segments that mute, ask or were undone do not get in each other\'s way', async () => {
  // Stil stukje loopt door in een stuk dat alleen getoond wordt: het geluid komt gewoon terug.
  const a = sponsorPage([seg('music_offtopic', 2, 6), seg('hook', 1, 30)]);
  a.v.play(); await a.m.run(a.v, 4000); assert.equal(a.m.s(a.v).muted, true, 'gedempt tijdens het stukje');
  await a.m.run(a.v, 4000); assert.equal(a.m.s(a.v).muted, false, 'daarna weer geluid'); a.p.clean();
  // De vraag "Skip?" bij een lang stuk houdt de sponsor erbinnen niet tegen.
  const b = sponsorPage([seg('selfpromo', 1, 60), seg('sponsor', 10, 25)]);
  b.v.play(); await b.m.run(b.v, 5000); assert.equal(b.p.$('#joetoep-sponsorblock-toast button').textContent, 'Skip ▸'); assert.equal(b.skipped.length, 0);
  await b.m.run(b.v, 6000); assert.deepEqual(b.skipped.map(s => s.category), ['sponsor']); b.p.clean();
});
test('sponsor: "Undo" stays on screen when a sponsor directly follows a segment that asks', async () => {
  const { p, m, v, skipped } = sponsorPage([seg('selfpromo', 1, 10), seg('sponsor', 10, 25)]);
  v.play(); await m.run(v, 11_000); assert.equal(skipped.length, 1);
  const toast = p.$('#joetoep-sponsorblock-toast');
  assert.equal(toast.hidden, false); assert.equal(toast.querySelector('button').textContent, 'Undo');
  toast.querySelector('button').click(); await m.run(v, 1000);
  assert.ok(m.s(v).time >= 10 && m.s(v).time < 12, 'terug in de sponsor, en daar blijven'); assert.equal(skipped.length, 1); p.clean();
});
test('sponsor: a segment that runs past the end of the video is skipped once, not forever', async () => {
  // De tijden komen van andere kijkers en kloppen niet altijd op de seconde met de lengte van jouw versie.
  const { p, m, v, skipped } = sponsorPage([seg('sponsor', 80, 104)], { once: false }, { duration: 100, time: 79 });
  v.play(); await m.run(v, 5000);
  assert.equal(skipped.length, 1, `${skipped.length}x overgeslagen`); assert.equal(m.s(v).ended, true, 'de video loopt gewoon af'); p.clean();
});

// ── creatorTools ────────────────────────────────────────────────────────────────────────────────────────
/// Geen NaN of oneindig in wat naar Swift gaat: Int(Double.infinity) laat de app crashen.
const finiteDeep = (value, where = 'waarde') => {
  if (typeof value === 'number') assert.ok(Number.isFinite(value) && Math.abs(value) < 1e9, `${where} = ${value}`);
  else if (value && typeof value === 'object') for (const [k, v] of Object.entries(value)) finiteDeep(v, `${where}.${k}`);
};
test('creator: a loop on a livestream never sends an infinite time to the app', () => {
  const p = page('<video></video>', { url: 'https://www.twitch.tv/x' }), m = media(p, { duration: Infinity, time: 42 }); p.install('creatorTools');
  const c = p.w.JoeToepCreator;
  c.setLoopPoint('a'); finiteDeep(c.state(), 'state'); assert.equal(c.state().loop.a, 42); assert.equal(c.state().loop.b, null, 'er is nog geen einde');
  m.s(p.$('video')).time = 50; c.setLoopPoint('b'); finiteDeep(c.state(), 'state'); assert.deepEqual({ ...c.state().loop }, { a: 42, b: 50 });
  Object.defineProperty(p.w.HTMLMediaElement.prototype, 'currentTime', { configurable: true, get: () => 1e300, set() {} });   // kwaadwillige pagina
  finiteDeep(c.state(), 'state'); p.clean();
});
test('creator: a loop belongs to one video and does not follow you to the next', async () => {
  const p = page(player, { url: YT }), m = media(p, { time: 30 }), v = p.$('video'); p.install('creatorTools'); const c = p.w.JoeToepCreator;
  c.setLoopPoint('a'); m.s(v).time = 34; c.setLoopPoint('b'); v.play(); await m.run(v, 1000);
  assert.ok(m.s(v).time < 32, 'de loop werkt');
  // YouTube hergebruikt hetzelfde video-element; de advertentie ervoor telt ook niet mee.
  p.w.history.pushState(null, '', '/watch?v=anderevideo'); Object.assign(m.s(v), { time: 0, duration: 900 }); p.fire(p.d, 'yt-navigate-finish');
  await m.run(v, 3000); assert.ok(m.s(v).time >= 2.5 && m.s(v).time < 5, `nieuwe video speelt vanaf het begin, niet op ${m.s(v).time}`);
  assert.equal(c.state().loop, null);
  p.w.history.pushState(null, '', '/watch?v=dQw4w9WgXcQ&t=5'); Object.assign(m.s(v), { time: 2, duration: 15 }); p.$('#movie_player').classList.add('ad-showing');
  await m.run(v, 1000); assert.ok(m.s(v).time < 5, 'een advertentie loopt gewoon door');
  Object.assign(m.s(v), { time: 33, duration: 600 }); p.$('#movie_player').classList.remove('ad-showing'); await m.run(v, 2000); assert.ok(m.s(v).time < 32, 'terug bij de eerste video loopt hij weer'); p.clean();
});
test('creator: Set A at the very end does not jump around endlessly', async () => {
  const p = page(player, { url: YT }), m = media(p, { time: 600, ended: true }), v = p.$('video'); p.install('creatorTools');
  p.w.JoeToepCreator.setLoopPoint('a'); const before = m.s(v).seeks; p.fire(v, 'timeupdate'); await p.advance(2000);
  assert.ok(m.s(v).seeks - before <= 1, `${m.s(v).seeks - before} sprongen in 2 seconden`); p.clean();
});

// ── findInPage: de pagina krijgt precies terug wat er stond ───────────────────────────────────────────────
test('find: after closing the search the page has its own text nodes back, also when it changed them meanwhile', () => {
  const p = page('<p id="a"></p><p id="b">x</p>', { scripts: ['findInPage'] }), F = p.w.JoeToepFind;
  // Zoals React het doet: losse stukjes tekst naast elkaar, en de pagina onthoudt elk stukje.
  const nodes = ['12', ' likes, veel likes', ' vandaag'].map(t => p.d.createTextNode(t)); p.$('#a').append(...nodes);
  assert.equal(F.find('likes').count, 2);
  assert.equal(F.find('like').count, 2, 'letter weggehaald: opnieuw zoeken'); F.clear();
  assert.deepEqual([...p.$('#a').childNodes].map(n => nodes.indexOf(n)), [0, 1, 2], 'dezelfde knooppunten, niet samengevoegd');
  assert.equal(p.$('#a').textContent, '12 likes, veel likes vandaag');
  F.find('likes'); nodes[1].nodeValue = ' keer geliked'; F.clear();
  assert.equal(p.$('#a').textContent, '12 keer geliked vandaag', 'wat de pagina intussen neerzette blijft staan');
  F.find('vandaag'); p.$('#a').removeChild(nodes[2]); F.clear(); assert.equal(p.$('#a').textContent, '12 keer geliked');
  assert.equal(p.d.querySelectorAll('mark').length, 0); p.clean();
});
test('find: letters that grow when lowercased do not shift or break the marks', () => {
  const p = page('<p id="a">İstanbul İİİ kaart</p><p id="b">İİİ x</p>', { scripts: ['findInPage'] }), F = p.w.JoeToepFind;
  F.find('kaart'); assert.deepEqual([...p.d.querySelectorAll('mark')].map(m => m.textContent), ['kaart']);
  F.find('x'); assert.equal(p.$('mark').textContent, 'x'); assert.equal(F.find('İstanbul').count, 1); assert.equal(p.$('mark').textContent, 'İstanbul');
  F.clear(); assert.equal(p.$('#a').textContent, 'İstanbul İİİ kaart'); p.clean();
});
test('find: text the page highlighted itself is found too', () => {
  const p = page('<p>een <mark id="m">lofi</mark> mix</p>', { scripts: ['findInPage'] }), F = p.w.JoeToepFind;
  assert.equal(F.find('lofi').count, 1); F.clear(); assert.equal(p.$('#m').innerHTML, 'lofi'); assert.equal(p.d.querySelectorAll('mark').length, 1); p.clean();
});
test('find: a document you are editing and a drawing are never changed', () => {
  const p = page('<div contenteditable="true"><p id="doc">mijn tekst</p><span contenteditable="false" id="vast">tekst</span></div><svg><text id="t">tekst</text></svg><p>tekst</p>', { scripts: ['findInPage'] });
  const before = p.$('#doc').innerHTML, F = p.w.JoeToepFind;
  assert.equal(F.find('tekst').count, 2); assert.equal(p.$('#doc').innerHTML, before, 'een editor zou de markering mee opslaan');
  assert.equal(p.$('#t').children.length, 0, 'html in een tekening maakt de tekst onzichtbaar'); p.clean();
});

// ── instantFullscreen, boosts en pageReader ───────────────────────────────────────────────────────────────
test('fullscreen: when a site removes the fullscreen element, the window leaves fullscreen by itself', async () => {
  const p = page('<div id="wrap"><div id="speler"><video></video></div></div>', { url: 'https://www.voorbeeld.nl/', prefix: 'window.JOETOEP_INSTANT_FS="all";' });
  Object.defineProperty(p.w.navigator, 'userActivation', { configurable: true, value: { isActive: true } });
  p.install('instantFullscreen'); let signals = 0, changes = 0;
  p.d.addEventListener('joetoep-instant-fullscreen', () => signals++); p.d.addEventListener('fullscreenchange', () => changes++);
  await p.$('#speler').requestFullscreen(); await p.settle(); assert.equal(signals, 1); assert.ok(p.d.documentElement.hasAttribute('data-joetoep-instantfs'));
  p.$('#wrap').remove(); await p.settle();
  assert.equal(p.d.documentElement.hasAttribute('data-joetoep-instantfs'), false, 'de app moet het horen, ook als de site zelf niets navraagt');
  assert.equal(signals, 2); assert.equal(changes, 2); assert.equal(p.w.JoeToepInstantFS.active(), false); p.clean();
});
test('boosts: a site that keeps removing our stylesheet cannot freeze the tab', async () => {
  const p = page('', { scripts: ['boosts'] }); let removed = 0;
  p.w.JoeToepBoosts.apply({ enabled: true, css: 'p{color:red}', site: 'voorbeeld.nl' }); p.fire(p.d, 'DOMContentLoaded');
  // De site ruimt onbekende stijlen op zodra ze verschijnen (na 5000 keer houden we de test zelf tegen).
  new p.w.MutationObserver(() => { const s = p.$('#joetoep-boost-style'); if (s && removed < 5000) { removed++; s.remove(); } }).observe(p.d.head, { childList: true });
  p.$('#joetoep-boost-style').remove(); await p.advance(3000);
  assert.ok(removed < 100, `${removed}x heen en weer in 3 seconden`); p.clean();
  // En een site die het maar af en toe doet, krijgt hem altijd terug.
  const q = page('', { scripts: ['boosts'] }); q.w.JoeToepBoosts.apply({ enabled: true, css: 'p{color:red}', site: 'voorbeeld.nl' }); q.fire(q.d, 'DOMContentLoaded');
  for (let i = 0; i < 60; i++) { q.$('#joetoep-boost-style').remove(); await q.advance(5000); assert.ok(q.$('#joetoep-boost-style'), `keer ${i}`); } q.clean();
});
test('assistant: a page that sits inside one big form is still readable', () => {
  const p = page('<form id="aspnetForm"><h1>Openingstijden</h1><p>Wij zijn maandag open.</p></form>', { scripts: ['pageReader'] });
  assert.equal(p.w.JoeToepPageReader.extract(5000).text, 'Openingstijden\nWij zijn maandag open.');
  const q = page('<p>Artikel.</p><form><label>Schrijf je in</label><input><button>Ja</button></form>', { scripts: ['pageReader'] });
  assert.equal(q.w.JoeToepPageReader.extract(5000).text, 'Artikel.', 'een gewoon formulier blijft weg'); p.clean(); q.clean();
});

// ── mediaCompatibility: YouTube vervangt het video-element ────────────────────────────────────────────────
const phone = 'window.JOETOEP_NATIVE_HOST=true;window.JOETOEP_MOBILE=true;';
const replaceVideo = p => { const v = p.d.createElement('video'); v.className = 'html5-main-video'; p.$('#movie_player video').replaceWith(v); return v; };
test('media: after a video was replaced in fullscreen, taking out your AirPods still pauses the next one', async () => {
  const p = page(player, { url: YT, prefix: phone }), m = media(p); p.install('mediaCompatibility'); await p.advance(5000);
  const a = p.$('video'); m.systemPlay(a); m.setMode(a, 'fullscreen'); await p.advance(5000);
  const b = replaceVideo(p); m.setMode(a, 'inline'); await p.advance(3000);
  b.play(); await m.run(b, 5000); assert.equal(b.paused, false);
  m.systemPause(b); await p.advance(2000);
  assert.equal(b.paused, true, 'JoeToep startte hem weer, hard door de luidspreker'); p.clean();
});
test('media: after a video was replaced in PiP, the next PiP still survives the pause of the system', async () => {
  const run = async before => {
    // Op de Mac: een ander venster ervoor zetten maakt de pagina onzichtbaar, en JoeToep start dan zelf PiP.
    let seen = 'visible'; const look = value => { seen = value; p.fire(p.d, 'visibilitychange'); };
    const p = page(player, { url: YT, prefix: 'window.JOETOEP_NATIVE_HOST=true;' }), m = media(p);
    Object.defineProperty(p.w.Document.prototype, 'visibilityState', { configurable: true, get: () => seen });
    p.install('mediaCompatibility'); await p.advance(5000);
    let v = p.$('video');
    if (before) { v.play(); await p.advance(100); m.setMode(v, 'picture-in-picture'); await p.advance(9000); const next = replaceVideo(p); m.setMode(v, 'inline'); v = next; }
    v.play(); await m.run(v, 5000); look('hidden'); await p.advance(150);
    assert.equal(m.s(v).mode, 'picture-in-picture'); m.systemPause(v); await p.advance(400);
    p.clean(); return v.paused;
  };
  assert.equal(await run(false), false, 'zonder voorgeschiedenis speelt hij door'); assert.equal(await run(true), false, 'en na een vervangen video ook');
});

// ── playbackControls ────────────────────────────────────────────────────────────────────────────────────
test('controls: a swipe over the player does not bring back an old speed later', async () => {
  const p = page(player, { url: YT, prefix: phone }), m = media(p); p.install('mediaCompatibility', 'playbackControls'); const v = p.$('video'); v.play(); await p.advance(500);
  // Een veeg of scroll op een aanraakscherm eindigt met pointercancel of pointerup, zonder mouseup.
  for (const end of ['pointercancel', 'pointerup']) {
    m.s(v).rate = 1; p.trusted(v, 'pointerdown', { button: 0 }); await p.advance(80); p.trusted(v, end, { button: 0 }); await p.advance(500);
    v.playbackRate = 1.75; v.pause(); await p.advance(2000); p.fire(p.w, 'blur'); await p.advance(500);
    assert.equal(v.playbackRate, 1.75, `na ${end}: jouw nieuwe snelheid blijft`);
  }
  // Wél herstellen: ingedrukt houden = 2x, en de app gaat weg voordat je loslaat.
  m.s(v).rate = 1; p.trusted(v, 'pointerdown', { button: 0 }); await p.advance(600); v.playbackRate = 2; v.pause(); p.fire(p.w, 'blur'); await p.advance(500);
  assert.equal(v.playbackRate, 1); p.clean();
});

// ── Alle scripts samen ───────────────────────────────────────────────────────────────────────────────────
const sides = [['Mac', false], ['iPhone', true]];
test('all: the script list comes from the app and every script exists', () => {
  const files = fs.readdirSync(path.join(__dirname, '../JoeToep/Resources')).filter(f => f.endsWith('.js')).map(f => f.slice(0, -3)).sort();
  assert.deepEqual([...order].sort(), files, 'elk script hoort precies één keer geïnstalleerd te worden');
});
test('all: installing everything twice changes nothing', async () => {
  for (const [side, mobile] of sides) {
    const p = everything({ mobile }); p.install1(); p.fire(p.d, 'DOMContentLoaded'); p.fire(p.w, 'load'); await p.advance(30_000);
    const count = () => ({ window: p.listening(p.w), document: p.listening(p.d), video: p.listening(p.$('video')), observers: p.observers.size, timers: p.scriptTimers, styles: p.d.querySelectorAll('style').length });
    const before = count(); p.install1(); await p.advance(30_000);
    assert.deepEqual(count(), before, side); p.clean(); p.close();
  }
});
test('all: 100 videos in a row without reloading leave no listeners, observers or timers behind', async () => {
  for (const [side, mobile] of sides) {
    const p = everything({ mobile }); p.install1(); p.fire(p.d, 'DOMContentLoaded'); p.fire(p.w, 'load'); await p.advance(30_000);
    const count = () => ({ window: p.listening(p.w), document: p.listening(p.d), root: p.listening(p.d.documentElement), body: p.listening(p.d.body), player: p.listening(p.$('#movie_player')),
      video: p.listening(p.$('video')), observers: p.observers.size, timers: p.scriptTimers, elements: p.d.querySelectorAll('*').length });
    const go = async i => {
      p.fire(p.d, 'yt-navigate-start'); p.w.history.pushState(null, '', '/watch?v=video' + String(i).padStart(6, '0'));
      if (i % 3 === 0) replaceVideo(p);
      const v = p.$('video'); Object.assign(p.media.s(v), { time: 0, duration: 300 + i }); for (const t of ['emptied', 'loadstart', 'durationchange', 'loadedmetadata']) p.fire(v, t, { bubbles: false });
      p.fire(p.d, 'yt-navigate-finish'); p.fire(p.d, 'yt-page-data-updated'); v.play(); await p.media.run(v, 1500);
    };
    for (let i = 0; i < 6; i++) await go(i);
    await p.advance(60_000); const before = count();
    for (let i = 6; i < 105; i++) await go(i);
    await p.advance(60_000); assert.deepEqual(count(), before, side); p.clean(); p.close();
  }
});
const SITE = 'https://www.voorbeeld.nl/pagina';
/// Doet op een pagina van alles wat een bezoeker en de app kunnen doen; geen enkel script mag daar een fout van geven.
async function poke(p) {
  p.install1(); p.fire(p.d, 'DOMContentLoaded'); p.fire(p.w, 'load'); await p.advance(3000);
  const target = p.$('video') || p.d.body || p.d.documentElement;
  for (const [type, init, Kind] of [['pointerdown', { button: 0 }], ['mousedown', { button: 0, detail: 1 }], ['pointerup', { button: 0 }], ['mouseup', { button: 0 }], ['click', { button: 0, detail: 1 }], ['dblclick', { button: 0, detail: 2 }], ['contextmenu', {}],
    ...['f', '/', ' ', 'k', 'ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'Escape'].map(key => ['keydown', { key }, 'KeyboardEvent']), ['wheel', { deltaX: 40 }, 'WheelEvent']]) p.trusted(target, type, init, Kind || 'MouseEvent');
  for (const type of ['timeupdate', 'loadedmetadata', 'durationchange', 'pause', 'play', 'playing', 'ended', 'seeked', 'ratechange', 'volumechange', 'webkitbeginfullscreen', 'webkitendfullscreen', 'webkitpresentationmodechanged']) p.fire(target, type, { bubbles: false });
  for (const type of ['blur', 'focus', 'resize', 'orientationchange', 'pagehide', 'pageshow', 'popstate']) p.fire(p.w, type);
  for (const type of ['visibilitychange', 'fullscreenchange', 'yt-navigate-finish', 'yt-page-data-updated', 'joetoep-media-state', 'joetoep-presentation-state', 'joetoep-instantfs-exit']) p.fire(p.d, type);
  const w = p.w, call = (name, ...todo) => { for (const f of todo) if (w[name]) f(w[name]); };
  call('JoeToepFind', a => a.find('tekst'), a => a.next(), a => a.previous(), a => a.clear());
  call('JoeToepPageReader', a => a.extract(2000)); call('JoeToepCreator', a => a.setLoopPoint('a'), a => a.setRate(1.5, true), a => a.step(1), a => finiteDeep(a.state(), 'JoeToepCreator.state'));
  call('JoeToepBoosts', a => a.apply({ enabled: true, css: 'p{}', site: 'x' }), a => a.startZap(), a => a.stopZap());
  call('JoeToepMedia', a => a.sourceInfo(), a => a.enterPiP?.(), a => a.fullscreen?.(), a => a.beginAutomaticHandoff(), a => a.remoteAction('pause'), a => a.remoteAction('play'), a => a.returnToApp(true));
  call('JoeToepSponsorBlock', a => a.set('dQw4w9WgXcQ', [seg('sponsor', 1, 20)], sponsorOptions), a => a.clear());
  await p.advance(10_000);
}
test('all: strange documents give no errors: no body, no head, no video, svg, xhtml, about:blank', async () => {
  const pages = {
    'geen body': { prepare: p => p.d.body.remove() }, 'geen head': { prepare: p => p.d.head.remove() }, 'geen head en body': { prepare: p => { p.d.head.remove(); p.d.body.remove(); } },
    'geen video': { html: '<p>tekst</p>' }, 'losse audio': { html: '<p>tekst</p><audio></audio>' }, 'drie videos': { html: '<video></video><p>tekst</p><video></video><video></video>' },
    'frameset': { whole: '<html><frameset cols="50%,50%"><frame><frame></frameset></html>' },
    'svg': { whole: '<svg xmlns="http://www.w3.org/2000/svg"><a href="/x"><text>tekst</text></a></svg>', contentType: 'image/svg+xml' },
    'xml': { whole: '<feed xmlns="http://www.w3.org/2005/Atom"><title>tekst</title></feed>', contentType: 'application/xml' },
    'xhtml': { whole: '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>x</title></head><body><p>tekst</p><video></video></body></html>', contentType: 'application/xhtml+xml' }
  };
  const wrong = new Set();
  for (const [side, mobile] of sides) for (const [name, { prepare, ...options }] of Object.entries(pages)) for (const url of [YT, SITE, 'about:blank']) {
    const p = everything({ mobile, url, ...options }); prepare?.(p);
    try { await poke(p); } catch (e) { p.errors.push(e); }
    for (const e of p.errors) wrong.add(`${side}, ${name}, ${url}: ${e?.message} ${/<anonymous>:\d+/.exec(e?.stack)?.[0]}`);
    p.close();
  }
  assert.deepEqual([...wrong], []);
});

// ── Berichten naar Swift ─────────────────────────────────────────────────────────────────────────────────
const bridge = (() => {
  const code = swift('Support/WebBridgeEvent.swift');
  const names = /enum Name: String \{ case ([^}]+)\}/.exec(code)[1].split(',').map(s => s.trim());
  const fields = Object.fromEntries([...code.matchAll(/d\["(\w+)"\] as\? (\w+)/g)].map(m => [m[1], m[2]]));
  return { names, fields };
})();
/// Zou Swift dit bericht precies zo lezen als het bedoeld is? `as? Int` van 3,5 of `as? Bool` van "ja" geeft daar stil 0 of false.
function checkMessage(m) {
  const good = { String: v => typeof v === 'string', Bool: v => typeof v === 'boolean', Int: v => Number.isSafeInteger(v), Double: v => typeof v === 'number' && Number.isFinite(v) };
  assert.ok(bridge.names.includes(m.event), 'Swift kent het bericht niet: ' + m.event);
  assert.ok(m.documentID && m.documentID.length <= 80, 'documentID');
  for (const [k, v] of Object.entries(m)) { assert.ok(bridge.fields[k], `Swift leest het veld ${k} niet`); assert.ok(good[bridge.fields[k]](v), `${m.event}.${k} = ${v} is geen ${bridge.fields[k]}`); }
}
test('all: the names of the messages in the scripts and in Swift are the same', () => {
  const sent = [...read('playerBridge').matchAll(/emit\("(\w+)"/g)].map(m => m[1]);
  assert.deepEqual([...new Set(sent)].sort(), [...bridge.names].sort()); assert.ok(Object.keys(bridge.fields).length >= 14, 'velden uit Swift gelezen');
  const links = new Set(['linkBridge', 'boosts'].flatMap(n => [...read(n).matchAll(/event: '(\w+)'/g)].map(m => m[1])));
  const handler = swift('Browser/WebSession.swift');
  assert.ok(links.size >= 3); for (const name of links) assert.ok(name === 'contextLink' || handler.includes(`"${name}"`), 'WebSession.swift behandelt ' + name + ' niet');
});

// ── Willekeurige reeksen ────────────────────────────────────────────────────────────────────────────────
const random = seed => () => { seed = (seed + 0x6D2B79F5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
async function randomWalk(seed, mobile, steps) {
  const rnd = random(seed), pickOne = list => list[Math.floor(rnd() * list.length)], log = [];
  const p = everything({ mobile }), m = p.media; let seen = 'visible', checked = 0, video = 0;
  Object.defineProperty(p.w.Document.prototype, 'visibilityState', { configurable: true, get: () => seen });
  p.install1(); p.fire(p.d, 'DOMContentLoaded'); p.fire(p.w, 'load'); await p.advance(2000);
  const v = () => p.$('video.html5-main-video') || p.$('video'), root = p.$('#movie_player');
  const tap = () => { p.trusted(v(), 'pointerdown', { button: 0 }); p.trusted(v(), 'pointerup', { button: 0 }); };
  const actions = {
    play: () => { tap(); v().play(); }, pause: () => { tap(); v().pause(); }, sitePlay: () => { v().play(); }, sitePause: () => v().pause(),
    systemPause: () => m.systemPause(v()), systemPlay: () => m.systemPlay(v()),
    seek: () => { v().currentTime = rnd() * 700; }, seekEnd: () => { v().currentTime = 599.9; }, rate: () => { v().playbackRate = pickOne([0.25, 0.5, 1, 1.25, 2]); },
    volume: () => { v().volume = rnd(); }, mute: () => { v().muted = !v().muted; }, buffer: () => { m.s(v()).ready = 2; m.send(v(), 'waiting'); }, buffered: () => { m.s(v()).ready = 4; m.send(v(), 'canplay', 'playing'); },
    run: () => m.run(v(), 250 + rnd() * 6000), wait: () => p.advance(rnd() * 4000),
    navigate: () => {
      p.fire(p.d, 'yt-navigate-start'); p.w.history.pushState(null, '', pickOne(['/', '/watch?v=', '/shorts/', '/results?search_query=x&v=']) + 'video' + String(++video).padStart(6, '0'));
      Object.assign(m.s(v()), { time: 0, duration: pickOne([12, 300, 900, Infinity]), ended: false }); m.send(v(), 'emptied', 'durationchange', 'loadedmetadata'); p.fire(p.d, 'yt-navigate-finish');
    },
    replace: () => { const old = v(), playing = !old.paused; const next = replaceVideo(p); if (m.s(old).mode !== 'inline') m.setMode(old, 'inline'); m.systemPause(old); if (playing) next.play(); },
    fullscreen: () => mobile ? v().webkitEnterFullscreen() : p.d.fullscreenElement ? p.d.exitFullscreen() : root.requestFullscreen(),
    inline: () => { if (mobile) m.setMode(v(), 'inline'); else p.trusted(v(), 'keydown', { key: 'Escape' }, 'KeyboardEvent'); },
    pip: () => m.setMode(v(), m.s(v()).mode === 'picture-in-picture' ? 'inline' : 'picture-in-picture'),
    hide: () => { seen = 'hidden'; p.fire(p.d, 'visibilitychange'); }, show: () => { seen = 'visible'; p.fire(p.d, 'visibilitychange'); },
    ad: () => root.classList.toggle('ad-showing'), key: () => p.trusted(v(), 'keydown', { key: pickOne([' ', 'k', 'f', 'ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown']) }, 'KeyboardEvent'),
    wheel: () => p.trusted(v(), 'wheel', { deltaX: rnd() * 200 - 100, deltaY: rnd() * 40 - 20 }, 'WheelEvent'),
    sponsor: () => p.w.JoeToepSponsorBlock.set(new URL(p.w.location.href).searchParams.get('v') || 'x', [seg('sponsor', rnd() * 100, 100 + rnd() * 900), seg('hook', 0, 300), seg('music_offtopic', 50, 60), seg('selfpromo', 5, 40)], { once: rnd() < 0.5 }),
    loop: () => p.w.JoeToepCreator.setLoopPoint(pickOne(['a', 'b'])), noLoop: () => p.w.JoeToepCreator.clearLoop(), speed: () => p.w.JoeToepCreator.setRate(pickOne([0.5, 1, 4]), true),
    remote: () => p.w.JoeToepMedia.remoteAction(pickOne(['play', 'pause'])), handoff: () => p.w.JoeToepMedia.beginAutomaticHandoff(), back: () => p.w.JoeToepMedia.returnToApp(pickOne([true, false, 'origin']))
  };
  const names = Object.keys(actions);
  const check = () => {
    p.clean();
    for (; checked < p.posts.length; checked++) checkMessage(p.posts[checked]);
    const el = v(), s = m.s(el), last = p.posts.filter(x => x.event === 'state').at(-1);
    const { documentID, ...now } = p.w.JoeToepBridge.state(), { event, documentID: _, ...told } = last;
    assert.deepEqual(told, { ...now }, 'laatste bericht aan de app is bijgewerkt');
    // Een gedempt voorbeeldfilmpje in een overzicht telt bewust niet als spelen (V29).
    const page = /^\/(watch|shorts)/.test(p.w.location.pathname);
    if (page || !el.muted) assert.deepEqual([told.playing, told.muted, told.pip], [!el.paused && !el.ended, el.muted || el.volume === 0, s.mode === 'picture-in-picture'], 'bericht aan de app klopt met de video');
    assert.ok(s.rate >= 0.25 && s.rate <= 16 && s.volume >= 0 && s.volume <= 1 && s.time >= 0 && s.time <= Math.min(s.duration, 1e9), JSON.stringify(s));
    assert.ok(p.scriptTimers < 40, p.scriptTimers + ' timers'); finiteDeep(p.w.JoeToepCreator.state()); finiteDeep(p.w.JoeToepMedia.sourceInfo());
    if (!mobile) assert.equal(p.d.documentElement.hasAttribute('data-joetoep-instantfs'), p.w.JoeToepInstantFS.active(), 'fullscreen in de pagina en in de app');
  };
  try {
    for (let i = 1; i <= steps; i++) {
      const name = pickOne(names); log.push(name); await actions[name](); await p.advance(60); check();
      if (i % 20) continue;
      // Rustpunt: advertentie voorbij, app zichtbaar, en jij pauzeert. Dan blijft het stil, wat er ook aan voorafging.
      log.push('(rust)'); root.classList.remove('ad-showing'); seen = 'visible'; p.fire(p.d, 'visibilitychange'); await p.advance(6000);
      assert.ok(m.s(v()).rate <= 4, `na een advertentie nog op ${m.s(v()).rate}x`);
      if (v().paused) { tap(); v().play(); await p.advance(1500); assert.equal(v().paused, false, 'jouw klik op afspelen werkt'); }
      await p.advance(6000); if (!v().paused) { m.systemPause(v()); await p.advance(4000); assert.equal(v().paused, true, 'AirPods uit of een knop van Apple: ook die pauze blijft staan'); tap(); v().play(); await p.advance(500); }
      tap(); v().pause(); await p.advance(20_000); check(); assert.equal(v().paused, true, 'jouw pauze blijft staan');
    }
  } catch (e) { throw new Error(`SEED=${seed} ${mobile ? 'iPhone' : 'Mac'}, stap ${log.length}: ${e.message}\nlaatste stappen: ${log.slice(-25).join(' ')}`); }
  finally { p.close(); }
}
test('all: random sequences keep video, page and app in step', async () => {
  const seeds = process.env.SEED ? [Number(process.env.SEED)] : Array.from({ length: Number(process.env.WALKS || 12) }, (_, i) => 3420 + i);
  for (const seed of seeds) for (const [, mobile] of sides) await randomWalk(seed, mobile, 200);
});

// ── Gewone en kwaadwillige sites ─────────────────────────────────────────────────────────────────────────
test('all: an ordinary site with a login form, a payment and an editor keeps working', async () => {
  const html = `<form id="login" action="/in"><input id="naam" name="id"><input id="wachtwoord" type="password" name="className"><input type="hidden" name="parentElement"><button id="in">Inloggen</button></form>
    <iframe id="bank" src="https://bank.nl/3ds"></iframe><div id="editor" contenteditable="true">tekst</div><video id="film"></video><a id="link" href="/verder?utm_source=x">Verder</a><footer>Privacy en cookies</footer>`;
  for (const [side, mobile] of sides) {
    const p = everything({ mobile, url: SITE, html }), w = p.w, native = { parse: w.JSON.parse, play: w.HTMLMediaElement.prototype.play, pause: w.HTMLMediaElement.prototype.pause };
    const seen = []; for (const type of ['keydown', 'click', 'submit', 'contextmenu', 'wheel', 'dblclick', 'paste']) p.d.addEventListener(type, e => { seen.push(type); if (type === 'submit') e.preventDefault(); });
    const count = clicks(p);
    await poke(p); p.clean(); assert.deepEqual(count.in, undefined, 'niets aangeklikt namens jou');
    assert.equal(w.JSON.parse, native.parse, 'JSON.parse blijft van de site'); assert.equal(w.HTMLMediaElement.prototype.pause, native.pause); assert.equal(w.HTMLMediaElement.prototype.play, native.play);
    for (const id of ['naam', 'wachtwoord', 'editor']) for (const key of [' ', '/', 'k', 'f', 'm', 'ArrowLeft', 'ArrowUp', 'Enter', 'Escape']) {
      seen.length = 0; const e = p.trusted(p.$('#' + id), 'keydown', { key }, 'KeyboardEvent'); assert.equal(e.defaultPrevented, false, `${side}: ${key} in ${id}`); assert.deepEqual(seen, ['keydown']);
    }
    for (const [type, Kind] of [['contextmenu', 'MouseEvent'], ['wheel', 'WheelEvent'], ['dblclick', 'MouseEvent']]) { seen.length = 0; const e = p.trusted(p.$('#film'), type, { deltaY: 5, button: 0 }, Kind); assert.equal(e.defaultPrevented, false, side + ': ' + type); assert.deepEqual(seen, [type]); }
    seen.length = 0; p.trusted(p.$('#login'), 'submit'); assert.deepEqual(seen, ['submit']);
    // Eigen scripts, plaatjes en iframes van de site komen gewoon in de pagina.
    for (const [tag, src] of [['script', '/app.js'], ['script', 'https://js.stripe.com/v3/'], ['script', 'https://accounts.google.com/gsi/client'], ['script', 'https://www.google.com/recaptcha/api.js'], ['iframe', 'https://bank.nl/3ds'], ['img', 'data:image/gif;base64,R0lGODlhAQABAAAAACw='], ['script', '']]) {
      const el = p.d.createElement(tag); if (src) el.src = src; assert.equal(p.d.body.appendChild(el), el); assert.equal(el.isConnected, true, src);
    }
    assert.equal(p.$('#login').children.length, 4); p.close();
  }
});
test('all: a page with impossible video values never breaks a script or sends nonsense to the app', async () => {
  const values = { duration: [NaN, Infinity, -5, 0, 1e300], currentTime: [NaN, Infinity, -3, 1e300], playbackRate: [0, -1, NaN, 1e9], volume: [NaN, -1, 5], videoWidth: [NaN, -1, 3.7, 1e300], readyState: [-1, NaN], webkitPresentationMode: [undefined, 'rubbish', null] };
  const wrong = new Set();
  for (const [side, mobile] of sides) for (const [key, list] of Object.entries(values)) for (const value of list) {
    const p = everything({ mobile });
    const proto = [p.w.HTMLVideoElement.prototype, p.w.HTMLMediaElement.prototype].find(x => Object.getOwnPropertyDescriptor(x, key));
    Object.defineProperty(proto, key, { configurable: true, get: () => value, set() {} });
    try { await poke(p); for (const m of p.posts) checkMessage(m); finiteDeep(p.w.JoeToepCreator.state(), 'creator'); } catch (e) { p.errors.push(e); }
    for (const e of p.errors) wrong.add(`${side}, ${key}=${value}: ${e?.message} ${/<anonymous>:\d+/.exec(e?.stack)?.[0]}`);
    p.close();
  }
  assert.deepEqual([...wrong], []);
});

// V34.3.1: test_v3431_scripts.cjs gebruikt dezelfde nagebootste pagina en video.
if (require.main !== module) module.exports = { page, media, everything, start, YT, player };
else (async () => {
  const only = process.env.ONLY, chosen = tests.filter(([name]) => !only || name.includes(only));
  let failed = 0;
  for (const [name, body] of chosen) {
    try { await body(); console.log('PASS ' + name); } catch (error) { failed++; console.error('FAIL ' + name); console.error(error); }
  }
  if (failed) { console.error(failed + ' failed'); process.exit(1); }
  console.log(`PASS ${chosen.length} V34.2 page-script scenarios (jsdom; media and clock simulated)`);
  process.exit(0);
})();
