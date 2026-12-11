// V28: directe fullscreen gedraagt zich als de echte Fullscreen-API.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const { JSDOM } = require('jsdom');
const source = fs.readFileSync(path.join(__dirname, '../JoeToep/Resources/instantFullscreen.js'), 'utf8');
const make = (mode = 'all', url = 'https://www.youtube.com/watch?v=x', extra = '') => {
  const dom = new JSDOM('<!doctype html><body><div id="p" style="width:50px;position:relative"><video></video></div><div id="q"></div></body>', { url, runScripts: 'outside-only' });
  const w = dom.window;
  w.eval(`Element.prototype.requestFullscreen=function(){window.nativeCalls=(window.nativeCalls||0)+1;return Promise.resolve()};
    Document.prototype.exitFullscreen=function(){return Promise.resolve()};
    Object.defineProperty(Document.prototype,'fullscreenElement',{get(){return null},configurable:true});${extra}window.JOETOEP_INSTANT_FS='${mode}';`);
  w.eval(source);
  const d = w.document, events = [], signals = [];
  d.addEventListener('fullscreenchange', () => events.push(d.fullscreenElement?.id ?? null));
  d.addEventListener('joetoep-instant-fullscreen', () => signals.push(d.documentElement.hasAttribute('data-joetoep-instantfs')));
  return { w, d, p: d.getElementById('p'), q: d.getElementById('q'), events, signals };
};
const tests = [];
const test = (n, f) => tests.push([n, f]);
test('V28 enter/exit: state, events, signal and styles', async () => {
  const h = make(); const before = h.p.getAttribute('style');
  await h.p.requestFullscreen(); await null;
  assert.equal(h.d.fullscreenElement, h.p); assert.equal(h.d.webkitFullscreenElement, h.p); assert.equal(h.d.webkitIsFullScreen, true);
  assert.equal(h.p.style.position, 'fixed'); assert.equal(h.w.nativeCalls, undefined);
  await h.d.exitFullscreen(); await null;
  assert.equal(h.d.fullscreenElement, null); assert.deepEqual(h.events, ['p', null]); assert.deepEqual(h.signals, [true, false]);
  assert.equal(h.p.getAttribute('style').replace(/\s/g, ''), before.replace(/\s/g, '') + ';'.repeat(before.endsWith(';') ? 0 : 1), 'styles restored exactly');
});
test('V28 500 quick toggles leave nothing behind', async () => {
  const h = make();
  for (let i = 0; i < 500; i++) { h.p.requestFullscreen(); h.d.exitFullscreen(); }
  await null; await null;
  assert.equal(h.d.fullscreenElement, null); assert.equal(h.d.querySelectorAll('[data-joetoep-fs],[popover]').length, 0);
  assert.equal(h.p.style.position, 'relative'); assert.equal(h.signals.length, 1000); assert.ok(!h.events.includes('p'), 'no late "entered" event');
});
test('V28 removed element ends fullscreen', async () => {
  const h = make(); await h.p.requestFullscreen(); h.p.remove();
  assert.equal(h.d.fullscreenElement, null); assert.equal(h.d.documentElement.hasAttribute('data-joetoep-instantfs'), false);
});
test('V28 switching element keeps fullscreen on and restores the first', async () => {
  const h = make(); await h.p.requestFullscreen(); await h.q.requestFullscreen();
  assert.equal(h.d.fullscreenElement, h.q); assert.equal(h.p.style.position, 'relative'); assert.equal(h.p.hasAttribute('data-joetoep-fs'), false);
});
test('V28 other sites need a user gesture; mode youtube/off stays native', async () => {
  const gesture = v => `Object.defineProperty(navigator,'userActivation',{value:{isActive:${v}}});`;
  const no = make('all', 'https://ads.example/', gesture(false)); await assert.rejects(no.p.requestFullscreen()); assert.equal(no.d.fullscreenElement, null);
  const yes = make('all', 'https://vimeo.com/1', gesture(true)); await yes.p.requestFullscreen(); assert.equal(yes.d.fullscreenElement, yes.p);
  for (const h of [make('youtube', 'https://vimeo.com/1'), make('off')]) { await h.p.requestFullscreen(); assert.equal(h.w.nativeCalls, 1); }
  assert.equal(make('youtube', 'https://evil-youtube.com/').w.JoeToepInstantFS.enabled(), false);
});
test('V28 app can close fullscreen (other tab, PiP)', async () => {
  const h = make(); await h.p.requestFullscreen(); h.d.dispatchEvent(new h.w.Event('joetoep-instantfs-exit')); assert.equal(h.d.fullscreenElement, null);
});
(async () => { for (const [n, f] of tests) { await f(); console.log('PASS ' + n); } })().catch(e => { console.error(e); process.exit(1); });
