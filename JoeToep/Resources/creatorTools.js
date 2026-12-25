/* JoeToep V17 — Creator tools voor muziek, DJ en design (werkt op elke site met een <video>/<audio>).
 *  • Afspeelsnelheid 0.25×–4× met of zonder toonhoogte-behoud ("keep pitch"): handig om een
 *    solo, drop of dansstap langzamer te bestuderen, of om een track in een andere toonhoogte te horen.
 *  • A-B-loop: herhaal een stukje (bijv. 4 maten) eindeloos om te oefenen of te analyseren.
 *  • Frame-stap: 1 beeldje (1/30 s) voor- of achteruit, voor animatie/design-studie.
 *  • Tap tempo (BPM) doet de app zelf; dit script levert de huidige tijd voor cue-punten.
 * De app praat met `window.JoeToepCreator`.
 */
(() => {
  "use strict";
  if (window.JoeToepCreator) return;
  // De hoofdvideo (of audio): de spelende, anders de grootste.
  const media = () => {
    const all = [...document.querySelectorAll("video, audio")];
    return all.find(m => !m.paused) || all.sort((a, b) => (b.clientWidth * b.clientHeight) - (a.clientWidth * a.clientHeight))[0] || null;
  };
  // V34.2: alleen gewone getallen naar de app. Een livestream duurt oneindig, en daar crashte het paneel op bij "Set A".
  const finite = (n, other = 0) => typeof n === "number" && Math.abs(n) <= 1e9 ? n : other;
  let loop = null;                 // {a: seconden, b: seconden} of null
  // V34.2: bij welke video hoort de loop? YouTube zet de volgende video in hetzelfde element: die sprong dan naar punt A
  // van de vorige en bleef daar hangen. Op andere sites zegt het adres van het bestand of het nog dezelfde is.
  let loopKey = "";
  const keyOf = m => {
    const youtube = /(^|\.)youtube\.com$/.test(location.hostname);
    return location.pathname + "?" + (youtube ? new URLSearchParams(location.search).get("v") : m.currentSrc);
  };
  const sameVideo = m => loopKey === keyOf(m) && !m.closest(".ad-showing");
  // Bij elke tijd-update: voorbij punt B? Terug naar A. (timeupdate komt ~4× per seconde.)
  const onTime = e => {
    const m = e.target;
    if (!loop || m !== media() || !sameVideo(m)) return;
    if (loop.b - loop.a < 0.1) return;   // V34.2: A op het allerlaatste moment gezet: er is niets te herhalen, alleen eindeloos te springen
    if (m.currentTime >= loop.b || m.currentTime < loop.a - 0.25) m.currentTime = loop.a;
  };
  window.addEventListener("timeupdate", onTime, true);

  window.JoeToepCreator = Object.freeze({
    // Snelheid instellen. `keepPitch` true = stem/toon blijft gelijk (tijdrek), false = als een plaat.
    setRate(rate, keepPitch) {
      const m = media(); if (!m) return "no-media";
      const r = Math.min(4, Math.max(0.25, Number(rate) || 1));
      m.preservesPitch = m.webkitPreservesPitch = Boolean(keepPitch);
      m.playbackRate = r;
      m.defaultPlaybackRate = r;
      return r;
    },
    // A-B-loop zetten (in seconden). Leeg laten = huidige tijd gebruiken.
    setLoopPoint(which) {
      const m = media(); if (!m) return "no-media";
      if (!loop || !sameVideo(m)) { loop = { a: 0, b: m.duration || 0 }; loopKey = keyOf(m); }
      loop[which] = m.currentTime;
      if (loop.b <= loop.a) loop.b = Math.min(m.duration || loop.a + 4, loop.a + 4);   // B altijd na A
      return loop;
    },
    clearLoop() { loop = null; return true; },
    // Stap vooruit/achteruit: `frames` beeldjes van 1/30 seconde. Pauzeert eerst.
    step(frames) {
      const m = media(); if (!m) return "no-media";
      m.pause();
      m.currentTime = Math.max(0, m.currentTime + frames / 30);
      return m.currentTime;
    },
    seek(seconds) { const m = media(); if (m) m.currentTime = Math.max(0, seconds); return Boolean(m); },
    // Alle video's op deze pagina (on)dempen: "tab dempen".
    mute(on) { document.querySelectorAll("video, audio").forEach(m => { m.muted = Boolean(on); }); return Boolean(on); },
    state() {
      const m = media();
      return m ? { time: finite(m.currentTime), duration: finite(m.duration), rate: finite(m.playbackRate, 1),
        keepPitch: m.preservesPitch !== false, loop: loop && loopKey === keyOf(m) ? { a: finite(loop.a), b: finite(loop.b, null) } : null, paused: m.paused, muted: m.muted } : { none: true };
    }
  });
})();
