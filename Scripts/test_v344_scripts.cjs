// V34.4: elke website meldt één keer dat er iets met geluid speelt (linkBridge.js), zodat de mediafuncties in het menu staan.
// Alleen één test draaien:  ONLY=stil node Scripts/test_v344_scripts.cjs
const assert = require('node:assert/strict');
const { page, media } = require('./test_v342_scripts.cjs');
const tests = [], test = (name, run) => tests.push([name, run]);

/// Een gewone site; `posts` zijn de berichten aan de app.
function site(html) {
  const posts = [], before = p => { p.w.webkit = { messageHandlers: { joeToepLinks: { postMessage: m => posts.push(m) } } }; };
  const p = page(html, { url: 'https://www.voorbeeld.nl/film', before }); p.media = media(p, { duration: 60 }); p.install('linkBridge');
  const say = (el, name) => el.dispatchEvent(new p.w.Event(name)), told = () => posts.filter(m => m.event === 'siteMedia').length;
  return { p, posts, say, told };
}
/// Zet een speler in deze stand, zonder dat hij dat zelf al meldt.
const set = (el, { paused = false, muted = false, volume = 1 } = {}) => { for (const [k, value] of Object.entries({ paused, muted, volume })) Object.defineProperty(el, k, { value, configurable: true }); };

test('film met geluid: één melding, hoe vaak hij ook speelt en pauzeert', () => {
  const { p, say, told } = site('<video></video>'), v = p.$('video'); assert.equal(told(), 0);
  set(v); say(v, 'playing'); assert.equal(told(), 1);
  for (let i = 0; i < 50; i++) { say(v, 'timeupdate'); say(v, 'playing'); } assert.equal(told(), 1); p.clean();
});
test('geluid zonder beeld telt ook', () => { const { p, say, told } = site('<audio></audio>'), a = p.$('audio'); set(a); say(a, 'playing'); assert.equal(told(), 1); p.clean(); });
test('stil achtergrondfilmpje: geen melding, tot je het geluid aanzet', () => {
  const { p, say, told } = site('<video autoplay muted loop></video>'), v = p.$('video');
  set(v, { muted: true }); for (const n of ['playing', 'timeupdate', 'volumechange']) say(v, n); assert.equal(told(), 0);
  set(v, { volume: 0 }); say(v, 'volumechange'); assert.equal(told(), 0, 'volume op nul is ook stil');
  set(v); say(v, 'volumechange'); assert.equal(told(), 1); p.clean();
});
test('een film die nog niet speelt: geen melding', () => { const { p, say, told } = site('<video></video>'), v = p.$('video'); set(v, { paused: true }); say(v, 'volumechange'); say(v, 'timeupdate'); assert.equal(told(), 0); p.clean(); });
test('andere elementen met dezelfde gebeurtenis: geen melding en geen fout', () => { const { p, say, told } = site('<p>x</p>'); say(p.$('p'), 'playing'); say(p.d, 'playing'); assert.equal(told(), 0); p.clean(); });
test('het script twee keer geladen: nog steeds één melding', () => { const { p, say, told } = site('<video></video>'), v = p.$('video'); p.install('linkBridge'); set(v); say(v, 'playing'); assert.equal(told(), 1); p.clean(); });
test('een film die er later bij komt telt ook', () => { const { p, say, told } = site('<div></div>'), v = p.d.createElement('video'); p.$('div').append(v); set(v); say(v, 'playing'); assert.equal(told(), 1); p.clean(); });

(async () => {
  const only = process.env.ONLY, chosen = tests.filter(([name]) => !only || name.includes(only));
  let failed = 0;
  for (const [name, body] of chosen) {
    try { await body(); console.log('PASS ' + name); } catch (error) { failed++; console.error('FAIL ' + name); console.error(error); }
  }
  if (failed) { console.error(failed + ' failed'); process.exit(1); }
  console.log(`PASS ${chosen.length} V34.4 page-script scenarios (jsdom)`);
  process.exit(0);
})();
