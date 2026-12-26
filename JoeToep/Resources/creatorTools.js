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
  // V34.3.1: wat er het laatst met geluid speelde. Na een pauze bedienen de knoppen díe weer, niet toevallig de grootste.
  let recent = null;
  window.addEventListener("playing", e => { const m = e.target; if (m instanceof HTMLMediaElement && !m.muted) recent = m; }, true);
  // De hoofdvideo (of audio): de spelende (V34.3.1: liefst die met geluid, niet een stil achtergrondfilmpje), anders de grootste.
  const media = () => {
    const all = [...document.querySelectorAll("video, audio")], playing = all.filter(m => !m.paused && !m.ended);
    if (recent && !recent.isConnected) recent = null;
    return playing.find(m => !m.muted) || playing[0] || recent ||
      all.sort((a, b) => (b.clientWidth * b.clientHeight) - (a.clientWidth * a.clientHeight))[0] || null;
  };
  // V34.2: alleen gewone getallen naar de app. Een livestream duurt oneindig, en daar crashte het paneel op bij "Set A".
  const finite = (n, other = 0) => typeof n === "number" && Math.abs(n) < 1e9 ? n : other;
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
    // ── V34.3.1: de snelheidsknoppen en -toetsen, de Watch en de widgets op elke site ──
    // Ze gingen allemaal via playbackControls.js, en dat bestaat alleen op YouTube: elders deden ze niets.
    // Zonder `play`: wisselen. Met true/false: alleen starten of alleen stoppen.
    toggle(play) {
      const m = media(); if (!m) return "no-media";
      const on = typeof play === "boolean" ? play : m.paused;
      if (on) m.play()?.catch(() => {}); else m.pause();
      return on ? "playing" : "paused";
    },
    skip(seconds) {
      const m = media(), by = Number(seconds); if (!m || !Number.isFinite(by)) return false;
      // Bij een livestream is er geen lengte; dan tot waar er nu gespoeld kan worden.
      const live = m.seekable?.length ? m.seekable.end(m.seekable.length - 1) : NaN;
      const end = Number.isFinite(m.duration) && m.duration > 0 ? m.duration : Number.isFinite(live) && live > 0 ? live : m.currentTime;
      m.currentTime = Math.max(0, Math.min(end, m.currentTime + by));
      return true;
    },
    // Snelheid zonder de toonhoogte-keuze aan te raken.
    speed(rate) {
      const m = media(); if (!m) return "no-media";
      const asked = Number(rate), r = Math.round(Math.max(0.1, Math.min(4, Number.isFinite(asked) ? asked : 1)) * 100) / 100;   // 0 is "zo langzaam mogelijk", niet "gewoon"
      m.playbackRate = r; m.defaultPlaybackRate = r;
      return r;
    },
    speedBy(delta) { const m = media(); return m ? this.speed((m.playbackRate || 1) + Number(delta)) : "no-media"; },
    // Eén vaste stap sneller (1), langzamer (-1) of terug naar gewoon (0).
    speedStep(direction) {
      const m = media(); if (!m) return "no-media";
      const steps = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3, 4], now = m.playbackRate || 1;
      const next = direction > 0 ? steps.find(r => r > now + 1e-6) ?? 4 : direction < 0 ? steps.findLast(r => r < now - 1e-6) ?? 0.25 : 1;
      return this.speed(next);
    },
    // Alle video's op deze pagina (on)dempen: "tab dempen".
    mute(on) { document.querySelectorAll("video, audio").forEach(m => { m.muted = Boolean(on); }); return Boolean(on); },
    state() {
      const m = media();
      return m ? { time: finite(m.currentTime), duration: finite(m.duration), rate: finite(m.playbackRate, 1),
        keepPitch: m.preservesPitch !== false, loop: loop && loopKey === keyOf(m) ? { a: finite(loop.a), b: finite(loop.b, null) } : null, paused: m.paused, muted: m.muted } : { none: true };
    }
  });
})();
