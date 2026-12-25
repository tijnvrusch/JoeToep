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
  const listeners = { total: 0 };
  ET.addEventListener = function (type, fn, options) { listeners.total++; return nativeAdd.call(this ?? w, type, wrap(fn), options); };
  ET.removeEventListener = function (type, fn, options) { listeners.total--; return nativeRemove.call(this ?? w, type, wrap(fn), options); };
  const p = {
    dom, w, d, errors, timers, listeners,
    get now() { return now; },
    install(...names) { for (const n of names) w.eval(read(n)); return p; },
    $: s => d.querySelector(s),
    /// Laat de microtaken (promises, MutationObservers) lopen.
    settle: async () => { for (let i = 0; i < 4; i++) await new Promise(r => setImmediate(r)); },
    /// Zet de klok vooruit; timers lopen op volgorde, met microtaken ertussen.
    async advance(ms) {
      const end = now + ms;
      for (;;) {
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

(async () => {
  const only = process.env.ONLY, chosen = tests.filter(([name]) => !only || name.includes(only));
  let failed = 0;
  for (const [name, body] of chosen) {
    try { await body(); console.log('PASS ' + name); } catch (error) { failed++; console.error('FAIL ' + name); console.error(error); }
  }
  if (failed) { console.error(failed + ' failed'); process.exit(1); }
  console.log(`PASS ${chosen.length} V34.2 page-script scenarios (jsdom; media and clock simulated)`);
  process.exit(0);
})();
