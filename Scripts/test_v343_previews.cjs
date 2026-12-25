// V34.3: YouTube's gedempte voorproefjes spelen alleen in een tab die je ziet.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const { JSDOM } = require('jsdom');
const source = fs.readFileSync(path.join(__dirname, '../JoeToep/Resources/mediaCompatibility.js'), 'utf8');
async function page(url) {
  const dom = new JSDOM('<!doctype html><body><video id="a"></video><video id="b"></video></body>', { url, runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, sent = [];
  w.webkit = { messageHandlers: new Proxy({}, { get: () => ({ postMessage: m => sent.push(m) }) }) };
  const states = new Map(), of = v => states.get(v), P = w.HTMLMediaElement.prototype;
  const define = (k, get) => Object.defineProperty(P, k, { configurable: true, get, set() {} });
  define('paused', function () { return of(this).paused; }); define('muted', function () { return of(this).muted; });
  define('ended', () => false); define('readyState', () => 4); define('currentSrc', () => 'blob:x');
  P.play = function () { const s = of(this); s.paused = false; s.plays++; this.dispatchEvent(new w.Event('play')); if (!s.paused) this.dispatchEvent(new w.Event('playing')); return Promise.resolve(); };
  P.pause = function () { const s = of(this); if (s.paused) return; s.paused = true; s.pauses++; this.dispatchEvent(new w.Event('pause')); };
  const make = id => {
    const v = w.document.getElementById(id), s = { paused: true, muted: true, plays: 0, pauses: 0 }; states.set(v, s);
    v.getBoundingClientRect = () => ({ width: 640, height: 360, top: 0, left: 0, right: 640, bottom: 360 });
    return Object.assign(v, { s });
  };
  const a = make('a'), b = make('b'); w.JOETOEP_MOBILE = true; w.eval(source); await new Promise(r => setTimeout(r, 40));
  return { w, a, b, sent, hold: on => w.JoeToepMedia?.holdPreviews(on) };
}
let failed = 0;
const tests = [], test = (name, run) => tests.push([name, run]);
const home = 'https://m.youtube.com/';

test('in beeld speelt een voorproefje gewoon', async () => { const p = await page(home); p.a.play(); assert.equal(p.a.s.paused, false); assert.equal(p.a.s.pauses, 0); });
test('tab uit beeld: het lopende voorproefje stopt, terug in beeld gaat het verder', async () => {
  const p = await page(home); p.a.play(); p.hold(true); assert.equal(p.a.s.paused, true); p.hold(false); assert.equal(p.a.s.paused, false);
});
test('een voorproefje dat YouTube later start in een verborgen tab, stopt meteen', async () => {
  const p = await page(home); p.hold(true); p.a.play(); assert.equal(p.a.s.paused, true); p.b.play(); assert.equal(p.b.s.paused, true);
  p.hold(false); assert.deepEqual([p.a.s.paused, p.b.s.paused], [true, false], 'alleen het laatste gaat verder');
});
test('wat al stilstond blijft stil als je terugkomt', async () => { const p = await page(home); p.a.play(); p.a.pause(); p.hold(true); p.hold(false); assert.equal(p.a.s.paused, true); assert.equal(p.a.s.plays, 1); });
test('een weggehaald voorproefje komt niet terug', async () => { const p = await page(home); p.a.play(); p.hold(true); p.a.remove(); p.hold(false); assert.equal(p.a.s.paused, true); });
test('een echte video in een verborgen tab speelt door, ook gedempt', async () => {
  const p = await page('https://www.youtube.com/watch?v=jNQXAC9IVRw'); p.a.play(); p.hold(true); assert.equal(p.a.s.paused, false); p.b.play(); assert.equal(p.b.s.paused, false);
});
test('met geluid aan is het geen voorproefje meer', async () => { const p = await page(home); p.a.s.muted = false; p.a.play(); p.hold(true); assert.equal(p.a.s.paused, false); });
test('in beeld-in-beeld blijft hij spelen', async () => { const p = await page(home); p.a.webkitPresentationMode = 'picture-in-picture'; p.a.play(); p.hold(true); assert.equal(p.a.s.paused, false); });
test('andere sites blijven zoals ze waren', async () => { const p = await page('https://example.com/'); p.a.play(); p.hold(true); assert.equal(p.a.s.paused, false); });
test('vaak heen en weer wisselen loopt niet uit de pas', async () => {
  const p = await page(home); p.a.play(); for (let i = 0; i < 50; i++) { p.hold(true); p.hold(true); assert.equal(p.a.s.paused, true); p.hold(false); p.hold(false); assert.equal(p.a.s.paused, false); }
});
(async () => {
  for (const [name, run] of tests) { try { await run(); console.log('PASS ' + name); } catch (e) { failed++; console.error('FAIL ' + name, e); } }
  process.exit(failed ? 1 : 0);
})();
