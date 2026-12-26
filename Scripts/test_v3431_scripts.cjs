// V34.3.1: snelheid, spoelen, volume en vegen op YouTube én op andere sites, PiP op andere sites, en stukken die nog nooit getest waren.
// Alleen één groep draaien:  ONLY=snelheid node Scripts/test_v3431_scripts.cjs
const assert = require('node:assert/strict');
const { page, media, everything, start, YT, player } = require('./test_v342_scripts.cjs');
const tests = [], test = (name, run) => tests.push([name, run]);
const plain = o => JSON.parse(JSON.stringify(o));

/// Een YouTube-pagina met een speler die, net als de echte, geen snelheid boven 2× kent.
async function youtube({ mobile = false, duration = 600, time = 100 } = {}) {
  const html = '<div id="movie_player" class="html5-video-player"><video class="html5-main-video"></video><div class="ytp-progress-bar"></div><div class="ytp-play-progress"></div><div class="ytp-scrubber-container"></div><span class="ytp-time-current"></span></div>';
  const p = everything({ mobile, html, mediaDefaults: { duration, time } }), v = p.$('video'), st = p.media.s(v), yt = p.$('#movie_player');
  let said = 1, loud = 100, quiet = false; const seeks = [];
  Object.assign(yt, { seekTo: t => { seeks.push(t); v.currentTime = t; }, getCurrentTime: () => st.time, getDuration: () => st.duration, playVideo: () => v.play(), pauseVideo: () => v.pause(),
    getPlaybackRate: () => said, setPlaybackRate: r => { said = Math.min(2, Math.max(.25, r)); v.playbackRate = said; },
    getVolume: () => loud, setVolume: n => { loud = n; v.volume = n / 100; }, isMuted: () => quiet, mute: () => { quiet = true; v.muted = true; }, unMute: () => { quiet = false; v.muted = false; } });
  p.install1(); await start(p);
  return { p, v, st, yt, seeks, c: p.w.JoeToepControls, volume: () => loud };
}
const site = (html, defaults) => { const p = page(html, { url: 'https://www.voorbeeld.nl/film' }); p.media = media(p, defaults); p.install('creatorTools', 'webPiP'); return p; };

// ── Snelheid ──────────────────────────────────────────────────────────────────────────────────────────────
test('snelheid: op YouTube kom je in vaste stappen tot 4× en weer terug, zonder een stap over te slaan', async () => {
  const { p, v, c } = await youtube();
  const up = [], down = [];
  for (let i = 0; i < 8; i++) { c.rate(1); up.push(v.playbackRate); } for (let i = 0; i < 8; i++) { c.rate(-1); down.push(v.playbackRate); }
  assert.deepEqual(up, [1.25, 1.5, 1.75, 2, 2.5, 3, 4, 4]); assert.deepEqual(down, [3, 2.5, 2, 1.75, 1.5, 1.25, 1, 0.75]);
  c.rate(0); assert.equal(v.playbackRate, 1); p.clean();
});
test('snelheid: kleine stapjes tellen verder vanaf wat de video echt doet, ook na een keuze in YouTube\'s menu', async () => {
  const { p, v, yt, c } = await youtube();
  yt.setPlaybackRate(1.75); assert.equal(c.rateBy(0.05), 1.8); assert.equal(v.playbackRate, 1.8);
  for (let i = 0; i < 100; i++) c.rateBy(0.25); assert.equal(v.playbackRate, 4); for (let i = 0; i < 100; i++) c.rateBy(-0.25); assert.equal(v.playbackRate, 0.1); p.clean();
});
test('snelheid: doorgespoelde reclame verandert jouw snelheid niet', async () => {
  const { p, v, yt, c } = await youtube();
  yt.setPlaybackRate(1.5); yt.classList.add('ad-showing'); v.playbackRate = 16; assert.equal(c.rateNow(), 1.5); yt.classList.remove('ad-showing'); p.clean();
});
test('snelheid: de app hoort elke echte snelheid, en nooit een onmogelijke', async () => {
  const { p, v } = await youtube(); v.play(); await p.advance(600);
  const last = () => p.posts.filter(m => m.event === 'state').at(-1)?.rate;
  v.playbackRate = 1.25; await p.advance(600); assert.equal(last(), 1.25);
  v.playbackRate = 16; await p.advance(600); assert.equal(last(), 1.25, 'reclame die wordt doorgespoeld');
  v.playbackRate = 0; await p.advance(600); assert.equal(last(), 1.25, 'even stil'); v.playbackRate = 1.0499999; await p.advance(600); assert.equal(last(), 1.05); p.clean();
});
test('snelheid: op elke andere site dezelfde stappen en grenzen', () => {
  const p = site('<video id="v"></video>'), v = p.$('#v'), t = p.w.JoeToepCreator, seen = []; v.play();
  for (let i = 0; i < 9; i++) seen.push(t.speedStep(1)); for (let i = 0; i < 12; i++) seen.push(t.speedStep(-1));
  assert.deepEqual(seen, [1.25, 1.5, 1.75, 2, 2.5, 3, 4, 4, 4, 3, 2.5, 2, 1.75, 1.5, 1.25, 1, 0.75, 0.5, 0.25, 0.25, 0.25]);
  assert.equal(t.speedStep(0), 1); assert.equal(t.speedBy(0.05), 1.05); assert.equal(t.speedBy(-9), 0.1); t.speed(0.25); assert.equal(t.speedBy(-0.25), 0.1, 'niet terug naar gewoon'); assert.equal(t.speed('x'), 1); assert.equal(t.speed(99), 4);
  assert.equal(v.defaultPlaybackRate, 4, 'blijft na het laden van het volgende stuk'); p.clean();
});

// ── Welke video bedien je? ────────────────────────────────────────────────────────────────────────────────
test('keuze: de video met geluid gaat voor, ook na pauzeren en als hij uit de pagina verdwijnt', async () => {
  const p = site('<video id="hero"></video><video id="film"></video><audio id="lied"></audio>'), hero = p.$('#hero'), film = p.$('#film'), t = p.w.JoeToepCreator;
  hero.muted = true; hero.play(); film.play(); await p.advance(50);
  assert.equal(t.toggle(), 'paused'); await p.advance(50); assert.ok(film.paused && !hero.paused);
  hero.pause(); await p.advance(50); assert.equal(t.toggle(), 'playing'); assert.ok(!film.paused && hero.paused, 'dezelfde video gaat verder');
  assert.equal(t.toggle(true), 'playing'); assert.ok(!film.paused); assert.equal(t.toggle(false), 'paused'); assert.equal(t.toggle(false), 'paused'); assert.ok(film.paused);
  film.remove(); assert.equal(t.toggle(), 'playing'); assert.ok(!hero.paused, 'de verwijderde video telt niet meer'); p.clean();
});
test('keuze: zonder video zegt elke opdracht netjes dat er niets is', () => {
  const p = site('<p>tekst</p>'), t = p.w.JoeToepCreator;
  for (const [name, arg] of [['toggle'], ['speed', 2], ['speedBy', 1], ['speedStep', 1], ['setRate', 2], ['step', 1], ['setLoopPoint', 'a']]) assert.equal(t[name](arg), 'no-media', name);
  assert.equal(t.skip(10), false); assert.equal(t.seek(10), false); assert.deepEqual(plain(t.state()), { none: true }); p.clean();
});
test('spoelen: blijft binnen de video, ook bij een livestream en bij rare getallen', () => {
  const p = site('<video id="v"></video>', { duration: 60, time: 50 }), v = p.$('#v'), t = p.w.JoeToepCreator, st = p.media.s(v);
  t.skip(30); assert.equal(v.currentTime, 60); t.skip(-500); assert.equal(v.currentTime, 0); assert.equal(t.skip(NaN), false); assert.equal(t.skip('x'), false); assert.equal(v.currentTime, 0);
  st.duration = Infinity; st.time = 30; t.skip(500); assert.equal(v.currentTime, 60, 'tot waar de uitzending nu is'); t.skip(-10); assert.equal(v.currentTime, 50);
  assert.equal(t.seek(-5), true); assert.equal(v.currentTime, 0); st.ready = 0; st.time = 7; t.skip(10); assert.equal(v.currentTime, 7, 'nog niets geladen: blijf waar je bent'); p.clean();
});
test('dempen: alles op de pagina, ook een tweede video en geluid', () => {
  const p = site('<video></video><video></video><audio></audio>'); p.w.JoeToepCreator.mute(true);
  assert.ok([...p.d.querySelectorAll('video,audio')].every(m => m.muted)); p.w.JoeToepCreator.mute(false); assert.ok([...p.d.querySelectorAll('video,audio')].every(m => !m.muted)); p.clean();
});

// ── Vegen, toetsen en volume op YouTube ───────────────────────────────────────────────────────────────────
const finger = (x, y, n = 1) => ({ touches: Array.from({ length: n }, () => ({ clientX: x, clientY: y })) });
const touch = (p, target, type, init) => { const e = new p.w.Event(type, { bubbles: true, cancelable: true }); Object.assign(e, init); target.dispatchEvent(e); return e; };
test('vegen: een vinger opzij spoelt en de balk loopt meteen mee', async () => {
  const { p, v, seeks } = await youtube({ mobile: true }); await p.advance(500);
  touch(p, v, 'touchstart', finger(100, 100)); const small = touch(p, v, 'touchmove', finger(108, 100)); assert.equal(small.defaultPrevented, false, 'te klein: nog geen veeg');
  for (let x = 110; x <= 200; x += 10) assert.equal(touch(p, v, 'touchmove', finger(x, 102)).defaultPrevented, x >= 120, 'bij ' + x);
  assert.match(p.$('.ytp-play-progress').style.transform, /scaleX/); assert.equal(touch(p, v, 'touchend', { touches: [] }).defaultPrevented, true);
  await p.advance(1000); assert.ok(v.currentTime > 115 && v.currentTime < 130, 'ongeveer 25 seconden verder: ' + v.currentTime); assert.ok(seeks.length < 12); assert.match(p.$('.ytp-time-current').textContent, /^2:0\d$|^1:5\d$/); p.clean();
});
test('vegen: omhoog of omlaag scrolt gewoon, twee vingers en vegen naast de video ook', async () => {
  const { p, v, seeks } = await youtube({ mobile: true });
  touch(p, v, 'touchstart', finger(100, 100)); for (let y = 110; y < 260; y += 10) assert.equal(touch(p, v, 'touchmove', finger(100 + (y - 100) / 5, y)).defaultPrevented, false);
  assert.equal(touch(p, v, 'touchmove', finger(300, 260)).defaultPrevented, false, 'wat als scrollen begon, wordt geen spoelen'); touch(p, v, 'touchend', { touches: [] });
  touch(p, v, 'touchstart', finger(100, 100, 2)); assert.equal(touch(p, v, 'touchmove', finger(200, 100, 2)).defaultPrevented, false);
  touch(p, p.d.body, 'touchstart', finger(100, 100)); assert.equal(touch(p, p.d.body, 'touchmove', finger(200, 100)).defaultPrevented, false);
  await p.advance(1000); assert.deepEqual(seeks, []); assert.equal(v.currentTime, 100); p.clean();
});
test('spoelen op YouTube: snel achter elkaar tikken telt op en blijft binnen de video', async () => {
  const { p, v, c } = await youtube({ duration: 130 });
  c.seek(10); c.seek(10); assert.equal(v.currentTime, 120); c.seek(10); c.seek(10); assert.equal(v.currentTime, 130); await p.advance(600); c.seek(-500); assert.equal(v.currentTime, 0); p.clean();
});
test('volume: blijft tussen 0 en 100, en na dempen hoor je hem weer', async () => {
  const { p, v, c } = await youtube();
  for (let i = 0; i < 30; i++) c.volume(-0.05); assert.ok(v.volume >= 0 && v.volume < 0.01, String(v.volume)); for (let i = 0; i < 40; i++) c.volume(0.05); assert.equal(v.volume, 1);
  assert.match(p.$('#joetoep-volume-hud')?.textContent || '', /100/); await p.advance(5000); p.clean();
});
test('fullscreen verlaten: elke soort fullscreen, en anders gebeurt er niets', async () => {
  const { p, v, c } = await youtube();
  assert.equal(c.exitFullscreen(), false); p.media.setMode(v, 'fullscreen'); assert.equal(c.exitFullscreen(), true); await p.advance(100); assert.equal(p.media.s(v).mode, 'inline');
  p.media.setMode(v, 'picture-in-picture'); assert.equal(c.exitFullscreen(), false, 'PiP blijft staan'); assert.equal(p.media.s(v).mode, 'picture-in-picture'); p.clean();
});

// ── PiP en pauze op andere sites ──────────────────────────────────────────────────────────────────────────
test('pip: aan, uit, stand en alles pauzeren, ook in een web component en een kader', async () => {
  const p = site('<video id="klein"></video><x-speler></x-speler><iframe></iframe>'), inner = p.$('x-speler').attachShadow({ mode: 'open' }); inner.innerHTML = '<video disablepictureinpicture></video>';
  const film = inner.firstChild, pip = p.w.JoeToepWebPiP;
  assert.deepEqual(plain(pip.state()), { video: true, playing: false, pip: false }); film.play(); await p.advance(50);
  assert.equal(await pip.toggle(), 'active'); assert.equal(film.hasAttribute('disablepictureinpicture'), false); assert.deepEqual(plain(pip.state()), { video: true, playing: true, pip: true });
  assert.equal(await pip.enterIfPlaying(), 'skipped', 'staat er al'); assert.equal(await pip.toggle(), 'inline'); assert.equal(pip.state().pip, false);
  p.$('#klein').play(); await pip.toggle(); assert.equal(await pip.pauseAll(), 'paused'); assert.deepEqual(plain(pip.state()), { video: true, playing: false, pip: false }); p.clean();
});
test('pip: lukt het niet, dan pauzeert de video in plaats van onzichtbaar door te spelen', async () => {
  const p = site('<video id="v"></video>'), v = p.$('#v'); v.requestPictureInPicture = () => Promise.reject(new Error('mag niet')); v.play();
  assert.match(await p.w.JoeToepWebPiP.enterIfPlaying(), /^failed: mag niet/); assert.equal(v.paused, true); assert.equal(await p.w.JoeToepWebPiP.enterIfPlaying(), 'skipped');
  const none = site('<p>x</p>'); assert.equal(await none.w.JoeToepWebPiP.toggle(), 'no-video'); assert.equal(none.w.JoeToepWebPiP.state().video, false); p.clean();
});

// ── Overig ────────────────────────────────────────────────────────────────────────────────────────────────
test('privacy: stille meldingen gaan alleen naar gewone sites, niet naar trackers', () => {
  const sent = [], p = page('', { before: q => { Object.defineProperty(q.w.navigator, 'sendBeacon', { configurable: true, writable: true, value: u => (sent.push(String(u)), true) });
    q.w.eval('window.JOETOEP_PRIVACY={gpc:true,strip:true,trackers:true}'); }, scripts: ['privacyShield'] });
  assert.equal(p.w.navigator.sendBeacon('https://www.google-analytics.com/collect', 'x'), true); assert.equal(p.w.navigator.sendBeacon('/opslaan', 'x'), true); assert.deepEqual(sent, ['/opslaan']); p.clean();
});
test('sponsor: een stuk zonder muziek wordt gedempt en daarna weer gewoon, ook als je zelf gedempt had', async () => {
  for (const own of [false, true]) {
    const p = page(player, { url: YT }), m = media(p), v = p.$('video'); p.install('sponsorBlock'); v.muted = own; const b = p.w.JoeToepSponsorBlock;
    b.set('dQw4w9WgXcQ', [{ category: 'music_offtopic', start: 5, end: 10, action: 'mute', uuid: 'a' }], { modes: { music_offtopic: 'skip' }, colors: {}, titles: {}, notice: true, noticeMs: 4000, markers: true, minimum: 1, once: true });
    assert.deepEqual(plain(b.status()), { videoID: 'dQw4w9WgXcQ', current: 'dQw4w9WgXcQ', count: 1, enabled: true, skipped: 0 });
    v.play(); await m.run(v, 7000); assert.equal(v.muted, true); assert.ok(v.currentTime < 8, 'niet overgeslagen'); await m.run(v, 5000); assert.equal(v.muted, own); b.clear(); assert.equal(b.status().count, 0); p.clean();
  }
});

(async () => {
  const only = process.env.ONLY, chosen = tests.filter(([name]) => !only || name.includes(only));
  let failed = 0;
  for (const [name, body] of chosen) {
    try { await body(); console.log('PASS ' + name); } catch (error) { failed++; console.error('FAIL ' + name); console.error(error); }
  }
  if (failed) { console.error(failed + ' failed'); process.exit(1); }
  console.log(`PASS ${chosen.length} V34.3.1 page-script scenarios (jsdom; media and clock simulated)`);
  process.exit(0);
})();
