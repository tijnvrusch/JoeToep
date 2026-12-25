// V34.2: de knoppen van het mediapaneel (MediaHub.helpers) samen met de afspeelbescherming (mediaCompatibility.js), met jsdom.
// Apart werkten ze allebei; samen hield de bescherming de knoppen tegen, omdat die een opdracht van JoeToep voor een
// pauze van de website aanzag.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { JSDOM } = require('jsdom');
const read = name => readFileSync(join(__dirname, '..', 'JoeToep', name), 'utf8');
const bescherming = read('Resources/mediaCompatibility.js');
const knop = read('Support/MediaHub.swift').match(/static let helpers = #"""\n([\s\S]*?)\n    """#/)[1];
const tests = [];
const test = (naam, body) => tests.push([naam, body]);

/// Een pagina met één video die zich gedraagt als een echte: play/pause veranderen `paused` en melden dat.
function pagina(url = 'https://m.youtube.com/watch?v=fixture1234') {
  const dom = new JSDOM('<!doctype html><body><video class="html5-main-video" src="https://example.com/a.mp4"></video></body>', { url, runScripts: 'outside-only' });
  const w = dom.window, d = w.document;
  let zichtbaar = 'visible', nu = 10000;
  w.Date.now = () => nu;
  const stand = { paused: false, ended: false, mode: 'inline' };
  Object.defineProperty(w.Document.prototype, 'visibilityState', { configurable: true, get: () => zichtbaar });
  Object.defineProperty(w.Document.prototype, 'hidden', { configurable: true, get: () => zichtbaar !== 'visible' });
  const M = w.HTMLMediaElement.prototype, V = w.HTMLVideoElement.prototype;
  for (const k of ['paused', 'ended']) Object.defineProperty(M, k, { configurable: true, get: () => stand[k] });
  Object.defineProperty(M, 'readyState', { configurable: true, get: () => 4 });
  Object.defineProperty(M, 'currentSrc', { configurable: true, get: () => 'https://example.com/a.mp4' });
  Object.defineProperty(V, 'webkitPresentationMode', { configurable: true, get: () => stand.mode });
  const meld = (v, soort) => v.dispatchEvent(new w.Event(soort));
  M.play = function () { stand.paused = false; stand.ended = false; meld(this, 'play'); meld(this, 'playing'); return Promise.resolve(); };
  M.pause = function () { if (stand.paused) return; stand.paused = true; meld(this, 'pause'); };
  V.webkitSupportsPresentationMode = () => true;
  V.webkitSetPresentationMode = function (m) { stand.mode = m; meld(this, 'webkitpresentationmodechanged'); };
  w.JOETOEP_MOBILE = true;
  w.eval(bescherming);
  const v = d.querySelector('video');
  meld(v, 'playing');
  return {
    v, media: w.JoeToepMedia, druk: (op, waarde) => w.eval(`(${knop})(${JSON.stringify(op)},${waarde})`),
    beeldInBeeld() { v.webkitSetPresentationMode('picture-in-picture'); nu += 5000; },
    verberg() { zichtbaar = 'hidden'; d.dispatchEvent(new w.Event('visibilitychange')); nu += 8000; },
    // Buiten de pagina om, zoals iOS of de knop van Apple's speler het doet.
    stopDoorSysteem() { stand.paused = true; meld(v, 'pause'); },
    speelDoorJou() { stand.paused = false; meld(v, 'play'); meld(v, 'playing'); },
    klok(ms) { nu += ms; }, sluit: () => w.close()
  };
}

test('❚❚ in het mediapaneel en de slaaptimer stoppen een video in beeld-in-beeld', () => {
  const p = pagina(); p.beeldInBeeld(); p.druk('pause');
  assert.equal(p.v.paused, true); p.sluit();
});
test('❚❚ stopt ook een video terwijl de app net naar de achtergrond ging', () => {
  const p = pagina(); p.verberg(); p.klok(-6000); p.druk('pause');
  assert.equal(p.v.paused, true); p.sluit();
});
test('▶ in het mediapaneel start een video in een verborgen tab die je zelf had gepauzeerd', () => {
  const p = pagina(); p.media.remoteAction('pause'); assert.equal(p.v.paused, true);
  p.verberg(); p.druk('play');
  assert.equal(p.v.paused, false); p.sluit();
});
test('▶ start een gepauzeerde video in beeld-in-beeld weer', () => {
  const p = pagina(); p.beeldInBeeld(); p.media.remoteAction('pause'); p.klok(3000); p.druk('play');
  assert.equal(p.v.paused, false); p.sluit();
});
test('de website zelf mag een video in beeld-in-beeld nog steeds niet stoppen', () => {
  const p = pagina(); p.beeldInBeeld(); p.v.pause();
  assert.equal(p.v.paused, false); p.sluit();
});
test('op een site zonder bescherming doen ❚❚ en ▶ het gewoon', () => {
  const p = pagina('https://vimeo.com/1'); assert.equal(p.media, undefined);
  p.druk('pause'); assert.equal(p.v.paused, true); p.druk('play'); assert.equal(p.v.paused, false); p.sluit();
});

test('speelt de video na een telefoontje weer, dan is de onderbreking voorbij, ook zonder bericht van iOS', () => {
  const p = pagina(); p.media.setInterrupted(true); p.stopDoorSysteem(); p.klok(60000);
  p.speelDoorJou(); assert.equal(p.v.paused, false);
  assert.equal(p.media.diagnostics().interrupted, false);
  // En daarmee werkt ▶ op het toegangsscherm weer.
  p.stopDoorSysteem(); p.media.remoteAction('play'); assert.equal(p.v.paused, false); p.sluit();
});
test('tijdens een telefoontje start ▶ van buiten de video niet', () => {
  const p = pagina(); p.media.setInterrupted(true); p.stopDoorSysteem(); p.media.remoteAction('play');
  assert.equal(p.v.paused, true); p.media.setInterrupted(false, true); assert.equal(p.v.paused, false); p.sluit();
});

// De lijst "Now playing": het gedempte voorproefje op YouTube's startpagina is geen video die jij afspeelt.
const zoek = read('Support/MediaHub.swift').match(/static let probeScript = #"""\n([\s\S]*?)\n    """#/)[1];
function gezien(url, { gedempt, omhulsel = '' }) {
  const p = pagina(url), d = p.v.ownerDocument; p.v.muted = gedempt;
  if (omhulsel) { const o = d.createElement(omhulsel); d.body.append(o); o.append(p.v); }
  const uit = d.defaultView.eval(zoek); p.sluit(); return uit ? JSON.parse(uit) : null;
}
test('een voorproefje in een YouTube-overzicht staat niet in Now playing', () => {
  for (const url of ['https://m.youtube.com/', 'https://www.youtube.com/results?search_query=kat', 'https://www.youtube.com/@kanaal/videos'])
    assert.equal(gezien(url, { gedempt: true }), null, url);
});
test('een echte video blijft in Now playing, ook als je hem dempt', () => {
  for (const url of ['https://m.youtube.com/watch?v=fixture1234', 'https://www.youtube.com/shorts/abc', 'https://music.youtube.com/', 'https://vimeo.com/1'])
    assert.equal(gezien(url, { gedempt: true })?.p, true, url);
  assert.equal(gezien('https://www.youtube.com/', { gedempt: true, omhulsel: 'ytd-miniplayer' })?.p, true, 'minispeler van YouTube zelf');
  assert.equal(gezien('https://m.youtube.com/', { gedempt: false })?.p, true, 'met geluid');
});

let fout = 0;
for (const [naam, body] of tests) { try { body(); } catch (e) { fout++; console.error('FAIL ' + naam + '\n  ' + e.message.split('\n').slice(0, 3).join(' ')); } }
console.log(`${fout ? 'FAIL' : 'PASS'} V34.2 mediapaneel en slaaptimer (${tests.length - fout}/${tests.length})`);
process.exitCode = fout ? 1 : 0;
