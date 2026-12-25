// V34.3: de leesweergave (reader.js), de namen van bewaarde links (linkBridge.js) en "de video is uit" (playerBridge.js), met jsdom.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { JSDOM } = require('jsdom');
const read = name => readFileSync(join(__dirname, '../JoeToep/Resources/', name + '.js'), 'utf8');
const reader = read('reader'), links = read('linkBridge'), bridge = read('playerBridge');
const tests = [];
const test = (naam, body) => tests.push([naam, body]);
const zin = 'Een gewone zin met genoeg woorden om mee te tellen als tekst. ';
const alinea = (n, extra = '') => `<p>${extra}Alinea ${n}. ${zin.repeat(4)}</p>`;
const verhaal = Array.from({ length: 6 }, (_, i) => alinea(i + 1)).join('');

function pagina(html, { url = 'https://www.voorbeeld.nl/artikel', lees = true } = {}) {
  const dom = new JSDOM(`<!doctype html><html lang="nl"><head><title>Titel van de pagina</title></head><body>${html}</body></html>`, { url, runScripts: 'outside-only' });
  const w = dom.window, berichten = [], gescrold = [];
  let nu = 1_000_000, wachtrij = [];
  w.Date.now = () => nu;
  w.setTimeout = (fn, ms = 0) => { wachtrij.push({ op: nu + ms, fn }); return wachtrij.length; };
  w.matchMedia = () => ({ matches: false });
  w.Element.prototype.scrollIntoView = function () { gescrold.push(this.textContent.slice(0, 9)); };
  w.webkit = { messageHandlers: { joeToepLinks: { postMessage: m => berichten.push(m) }, joeToep: { postMessage: m => berichten.push(m) } } };
  if (lees) w.eval(reader);
  return { w, d: w.document, berichten, gescrold, lezer: w.JoeToepReader, vak: () => w.document.getElementById('joetoep-reader'),
    klok(ms) { nu += ms; const klaar = wachtrij.filter(t => t.op <= nu); wachtrij = wachtrij.filter(t => t.op > nu); klaar.forEach(t => t.fn()); } };
}

test('open, dicht en weer open laat de pagina precies achter zoals hij was', () => {
  const p = pagina(`<h1>Kop</h1><article>${verhaal}</article>`); p.d.documentElement.style.overflow = 'scroll';
  const voor = p.d.body.innerHTML;
  for (let i = 0; i < 3; i++) {
    assert.equal(p.lezer.toggle({ size: 21, theme: 'sepia', font: 'sans' }), 1); assert.equal(p.lezer.isOpen(), true); assert.equal(p.d.documentElement.style.overflow, 'hidden');
    assert.equal(p.vak().dataset.theme, 'sepia'); assert.equal(p.vak().style.getPropertyValue('--jt-size'), '21px');
    assert.equal(p.lezer.toggle(), 0); assert.equal(p.d.body.innerHTML, voor); assert.equal(p.d.documentElement.style.overflow, 'scroll');
  }
  assert.deepEqual(p.berichten, [], 'de app wist dit al, dus geen berichten');
});
test('te weinig tekst: -1 en er verandert niets', () => {
  for (const html of ['', '<p>kort</p>', `<nav>${verhaal}</nav>`, `<form>${verhaal}</form>`]) {
    const p = pagina(html), voor = p.d.body.innerHTML;
    assert.equal(p.lezer.toggle(), -1); assert.equal(p.lezer.isOpen(), false); assert.equal(p.d.body.innerHTML, voor); assert.deepEqual([...p.lezer.texts()], []);
    assert.equal(p.lezer.first(), 0); assert.equal(p.lezer.mark(3), false); assert.equal(p.lezer.style({ size: 20 }), false); assert.equal(p.lezer.close(), 0);
  }
});
test('niets van de site komt mee: geen scripts, video, knoppen, namen of opmaak', () => {
  const p = pagina(`<article id="a" class="b"><script>window.stuk = 1</script><style>p{color:red}</style><video autoplay src="/x.mp4"></video><audio src="/x.mp3"></audio><iframe src="https://reclame.nl"></iframe>
    <button onclick="stuk()">Koop</button><input autofocus><nav>menu</nav><div class="share-buttons">Deel</div><div aria-hidden="true">weg</div><div hidden>ook weg</div><link rel="stylesheet" href="x.css">
    ${alinea(0, '<a href="javascript:alert(1)" onclick="x()" id="bijzonder">klik</a> <a href="/goed">goed</a> <span contenteditable>typ</span> ')}${verhaal}</article>`);
  assert.equal(p.lezer.toggle(), 1);
  const vak = p.vak(), art = vak.querySelector('article');
  assert.equal(vak.querySelectorAll('script,video,audio,iframe,button,input,nav,link,[hidden],[aria-hidden]').length, 0);
  assert.equal(art.querySelectorAll('[id],[style],[onclick],[contenteditable],[class]:not(.jt-about)').length, 0);
  assert.equal(p.d.querySelectorAll('#a').length, 1, 'een script van de site vindt nog steeds het origineel'); assert.equal(p.w.stuk, undefined);
  assert.deepEqual([...art.querySelectorAll('a')].map(a => a.getAttribute('href')), [null, '/goed']);
  assert.doesNotMatch(vak.textContent, /Koop|menu|Deel|weg/);
});
test('kop één keer, met site en leestijd eronder', () => {
  const p = pagina(`<article><h1>Grote  kop</h1>${verhaal}<h2>Tussenkop</h2>${verhaal}</article>`); p.lezer.toggle();
  assert.deepEqual([...p.vak().querySelectorAll('h1')].map(h => h.textContent), ['Grote kop']); assert.match(p.vak().querySelector('.jt-about').textContent, /^voorbeeld\.nl · \d+ min read$/);
  const zonder = pagina(`<article>${verhaal}</article>`); zonder.lezer.toggle(); assert.equal(zonder.vak().querySelector('h1').textContent, 'Titel van de pagina');
  assert.equal(p.vak().lang, 'nl', 'de taal van de pagina, voor het afbreken van woorden');
});
test('plaatjes die pas bij het scrollen laden staan er meteen; lege plaatjes niet', () => {
  const p = pagina(`<article>${verhaal}<img data-src="https://x.nl/a.jpg" src="data:image/gif;base64,AAAA" width="2000" height="9"><img src="https://x.nl/b.jpg" data-src="https://x.nl/c.jpg"><img alt="leeg"><img data-src="javascript:alert(1)"></article>`);
  p.lezer.toggle();
  assert.deepEqual([...p.vak().querySelectorAll('img')].map(i => i.getAttribute('src')), ['https://x.nl/a.jpg', 'https://x.nl/b.jpg']); assert.equal(p.vak().querySelector('img').hasAttribute('width'), false);
});
test('voorlezen: elke alinea één keer, zonder voetnoten', () => {
  const p = pagina(`<h1>Kop</h1><article>${alinea(1, '<sup>[1]</sup>')}<ul><li>punt een</li><li><p>punt twee</p></li></ul><blockquote><p>citaat</p></blockquote><p> </p>${verhaal}</article>`); p.lezer.toggle();
  const t = [...p.lezer.texts()];
  assert.equal(t[0], 'Kop'); assert.match(t[1], /^Alinea 1\. /); assert.deepEqual(t.slice(2, 5), ['punt een', 'punt twee', 'citaat']); assert.equal(t.length, 11); assert.ok(t.every(x => x && !/\s\s/.test(x)));
});
test('oplichten volgt het voorlezen, maar trekt de pagina niet weg terwijl je zelf scrolt', () => {
  const p = pagina(`<article>${verhaal}</article>`); p.lezer.toggle();
  const nu = () => [...p.d.querySelectorAll('[data-jt-now]')].map(e => e.textContent.slice(0, 9));
  p.lezer.mark(1); assert.deepEqual(nu(), ['Alinea 1.']); p.lezer.mark(2); assert.deepEqual(nu(), ['Alinea 2.']); assert.deepEqual(p.gescrold, ['Alinea 1.', 'Alinea 2.']);
  p.vak().dispatchEvent(new p.w.Event('touchmove')); p.klok(1000); p.lezer.mark(3); assert.deepEqual(nu(), ['Alinea 3.']); assert.equal(p.gescrold.length, 2);
  p.klok(5000); p.lezer.mark(4); assert.equal(p.gescrold.length, 3); p.lezer.mark(-1); assert.deepEqual(nu(), []); assert.equal(p.lezer.mark(999), false);
});
test('tik op een alinea = daar verder, alleen tijdens het voorlezen en niet op een link', () => {
  const p = pagina(`<article>${alinea(0, '<a href="/x">link</a> ')}${verhaal}</article>`); p.lezer.toggle();
  const tik = e => e.dispatchEvent(new p.w.MouseEvent('click', { bubbles: true, cancelable: true })), alles = p.vak().querySelectorAll('p');
  tik(alles[3]); assert.deepEqual(p.berichten, []); p.lezer.mark(1); p.vak().querySelector('a').addEventListener('click', e => e.preventDefault());
  tik(p.vak().querySelector('a')); tik(p.vak()); assert.deepEqual(p.berichten, []); tik(alles[3]); assert.deepEqual(p.berichten.map(m => ({ ...m })), [{ event: 'readerTap', index: 4 }]);
});
test('Esc sluit en meldt dat; andere toetsen niet, en daarna is Esc weer van de site', () => {
  const p = pagina(`<article>${verhaal}</article>`); p.lezer.toggle(); let site = 0; p.d.addEventListener('keydown', () => site++);
  const toets = key => p.d.body.dispatchEvent(new p.w.KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
  toets('a'); assert.equal(site, 1); assert.equal(p.lezer.isOpen(), true); toets('Escape'); assert.equal(site, 1); assert.equal(p.lezer.isOpen(), false);
  assert.deepEqual(p.berichten.map(m => m.event), ['readerClosed']); toets('Escape'); assert.equal(site, 2); assert.equal(p.berichten.length, 1);
});
test('haalt de site de laag weg, dan is hij ook voor de app dicht', () => {
  const p = pagina(`<article>${verhaal}</article>`); p.lezer.toggle(); p.vak().remove();
  assert.equal(p.lezer.isOpen(), false); assert.deepEqual(p.berichten.map(m => m.event), ['readerClosed']); assert.equal(p.d.documentElement.style.overflow, ''); assert.equal(p.lezer.toggle(), 1, 'en gaat hij gewoon weer open');
});
test('onzin als opmaak verandert niets raars', () => {
  const p = pagina(`<article>${verhaal}</article>`); p.lezer.toggle(null); assert.equal(p.vak().dataset.theme, 'auto');
  for (const o of [undefined, 5, 'x', { size: 'NaN', theme: '"><script>', font: '__proto__' }, { size: Infinity, font: 'constructor' }, { size: -5 }, { size: 900 }]) p.lezer.style(o);
  assert.equal(p.vak().dataset.theme, 'auto'); assert.equal(p.vak().style.getPropertyValue('--jt-size'), '40px'); assert.equal(p.vak().style.getPropertyValue('--jt-font'), '');
});
test('nog eens laden verandert niets', () => { const p = pagina(`<article>${verhaal}</article>`); p.lezer.toggle(); p.w.eval(reader); assert.equal(p.w.JoeToepReader, p.lezer); assert.equal(p.lezer.isOpen(), true); });

test('naam van een bewaarde link: de titel, niet de tijd op het plaatje', () => {
  const p = pagina(`<a href="/watch?v=abc&pp=xyz">12:34</a><a href="/watch?v=abc"><h3>Een mooie  video</h3><span>12K weergaven</span></a><a href="/watch?v=def" title="Andere"></a><a href="/leeg"><img></a>`, { url: 'https://m.youtube.com/', lees: false });
  p.w.eval(links); const naam = u => p.w.JoeToepLinkTitle(u);
  assert.match(naam('https://m.youtube.com/watch?v=abc&t=9'), /^Een mooie video/); assert.equal(naam('https://m.youtube.com/watch?v=def'), 'Andere');
  for (const u of ['https://m.youtube.com/leeg', 'https://x.nl/', '', null, undefined]) assert.equal(naam(u), '');
});

function speler(extra = '', url = 'https://m.youtube.com/watch?v=fixture1234') {
  const p = pagina(`<div id="movie_player"><video class="html5-main-video" src="https://x.nl/a.mp4"></video></div>${extra}`, { url, lees: false });
  const v = p.d.querySelector('video'), stand = { paused: false, ended: false };
  for (const k of ['paused', 'ended']) Object.defineProperty(v, k, { get: () => stand[k] });
  Object.defineProperty(v, 'readyState', { get: () => 4 }); v.getBoundingClientRect = () => ({ width: 640, height: 360, left: 0, top: 0, right: 640, bottom: 360 });
  p.w.eval(bridge); p.d.dispatchEvent(new p.w.Event('DOMContentLoaded')); v.dispatchEvent(new p.w.Event('playing'));
  const uit = () => { stand.ended = true; stand.paused = true; v.dispatchEvent(new p.w.Event('ended')); };
  return { ...p, v, stand, uit, klaar: () => p.berichten.filter(m => m.event === 'finished').length };
}
const vraag = readFileSync(join(__dirname, '../JoeToep/Browser/WebSession+Basics.swift'), 'utf8').match(/static let finishedCheck = """\n([\s\S]*?)\n    """/)[1];
test('de video is uit: meteen gemeld, en even later nog eens nagevraagd', () => {
  const p = speler(); assert.equal(p.w.eval(vraag), false, 'hij speelt nog'); p.uit(); assert.equal(p.klaar(), 1); assert.equal(p.w.eval(vraag), true);
  p.stand.ended = false; assert.equal(p.w.eval(vraag), false, 'herhalen: hij is alweer begonnen');
  const r = speler('<div class="ad-showing"></div>'); r.uit(); assert.equal(r.w.eval(vraag), false, 'reclame telt niet');
  assert.equal(pagina('', { lees: false }).w.eval(vraag), false);
});
test('een voorproefje op de startpagina telt niet als uitgekeken', () => {
  const p = speler('', 'https://m.youtube.com/'); p.v.muted = true; p.uit(); assert.equal(p.klaar(), 0);
});

let fout = 0;
for (const [naam, body] of tests) { try { body(); console.log('PASS ' + naam); } catch (e) { fout++; console.error('FAIL ' + naam + '\n  ' + (e.stack || e)); } }
if (fout) process.exit(1);
