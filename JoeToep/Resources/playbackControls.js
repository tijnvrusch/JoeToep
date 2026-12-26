/* Shared keyboard/trackpad controls; no periodic work, no duplicate media player. */
// Deze IIFE (meteen aangeroepen functie) voegt toetsenbord- en trackpad-bediening toe
// aan de video: pijltjes om te spoelen/volume te wijzigen, spatie om te pauzeren, en
// twee-vinger swipes (wheel-event) in fullscreen.
(() => {
  'use strict';
  // Alleen actief als de basisbridge (JoeToepMedia) er al is, en niet dubbel opzetten.
  if (!window.JoeToepMedia || window.JoeToepControls) return;
  // Zoekt het video-element van de pagina op (YouTube's hoofdvideo, of anders de eerste
  // <video> die er is).
  // V19: instelbaar vanuit de app (Instellingen › Playback › Gestures).
  const cfg = {swipeSeek: 5, keySeek: 5, volumeStep: 0.01, swipeThreshold: 28, showControlsOnSwipe: true, scrubThumbnail: true, showControlsOnKeys: false, nativeWheel: false, exitFullscreenOnPause: false, touchScrub: true, touchSeekPerPx: 0.25, invertTouch: false, seekThrottleMs: 60};
  const pick = () => document.querySelector('video.html5-main-video') || document.querySelector('video');
  // V21: de pagina mag nooit horizontaal "meeveren" (elastische overscroll) tijdens scrubben
  // met trackpad, muis of vinger. Verticaal scrollen blijft gewoon werken.
  try {
    const noBounce = document.createElement('style');
    noBounce.id = 'joetoep-no-hbounce';
    noBounce.textContent = (/iPhone/.test(navigator.userAgent) ? 'html,body{overflow-x:hidden!important;max-width:100vw!important;width:100%!important;margin:0!important}ytm-app,#app,ytm-mobile-topbar-renderer,ytm-pivot-bar-renderer{max-width:100vw!important;left:0!important}' : (/Mobile|iPad/.test(navigator.userAgent) ? 'html,body{overflow-x:hidden!important;max-width:100%!important}' : '')) + 'html,body{overscroll-behavior-x:none!important}#movie_player,.html5-video-player,video{touch-action:pan-y pinch-zoom}';
    // V22.1: desktop-YouTube (ytd-…) in een smal venster (iPhone met "Desktop site", smalle iPad/Mac-
    // vensters): de kolom onder de speler had een minimale breedte van ±443 px en viel links en rechts
    // van het scherm af. In smalle vensters mag alles krimpen tot de schermbreedte.
    noBounce.textContent += '@media (max-width: 760px){ytd-app,ytd-page-manager,ytd-watch-flexy,ytd-browse{min-width:0!important}' +
      'ytd-watch-flexy{--ytd-watch-flexy-min-player-width:0px!important;--ytd-watch-flexy-sidebar-min-width:0px!important}' +
      'ytd-watch-flexy #columns,ytd-watch-flexy #primary,ytd-watch-flexy #primary-inner,ytd-watch-flexy #below,ytd-watch-flexy #secondary,ytd-watch-metadata,ytd-watch-flexy #player-container-outer{min-width:0!important;max-width:100vw!important;box-sizing:border-box!important}' +
      'ytd-watch-flexy #primary,ytd-watch-flexy #secondary{margin-left:0!important;margin-right:0!important;padding-left:12px!important;padding-right:12px!important;width:100%!important}' +
      'ytd-watch-flexy #columns{display:block!important}}';
    (document.head || document.documentElement).appendChild(noBounce);
    // V22.1 (iPhone): altijd een viewport van precies de schermbreedte.
    if (/iPhone/.test(navigator.userAgent)) {
      const fixViewport = () => {
        let m = document.querySelector('meta[name=viewport]');
        if (!m) { m = document.createElement('meta'); m.name = 'viewport'; (document.head || document.documentElement).appendChild(m); }
        const want = 'width=device-width,initial-scale=1,viewport-fit=cover';
        if (!/width=device-width/.test(m.content) || /minimum-scale=0|initial-scale=0/.test(m.content)) m.content = want;
        if (document.scrollingElement && document.scrollingElement.scrollLeft) document.scrollingElement.scrollLeft = 0;
      };
      fixViewport();
      document.addEventListener('DOMContentLoaded', fixViewport);
      window.addEventListener('resize', fixViewport);
      window.addEventListener('scroll', () => { if (window.scrollX) window.scrollTo(0, window.scrollY); }, {passive: true});
      // Een binnen-container die per ongeluk een klein stukje horizontaal is verschoven (veeg/scrub)
      // → terug naar links. Echte carrousels (chips, shelves) zijn veel breder en blijven werken.
      const unshift = el => { if (el && el.nodeType === 1 && el.scrollLeft && el.scrollWidth - el.clientWidth < 90) el.scrollLeft = 0; };
      document.addEventListener('scroll', e => unshift(e.target), {capture: true, passive: true});
      const sweep = () => { try { document.querySelectorAll('ytm-app *, body > *').forEach(unshift); } catch (_) {} };
      setTimeout(sweep, 800); setTimeout(sweep, 2500);
      document.addEventListener('yt-navigate-finish', () => setTimeout(sweep, 500));
      window.addEventListener('state-navigateend', () => setTimeout(sweep, 500));
      // V34: ging een video liggend open en sloot je volledig scherm, dan hield YouTube de liggende maat: het beeld stond
      // te groot en naar rechts geschoven. Steekt de video buiten zijn speler, dan eerst YouTube opnieuw laten meten; helpt
      // dat niet, dan passen we hem zelf in. Klopt het al, dan gebeurt er niets.
      let fitTimer = 0;
      const checkFit = (pass = 0) => {
        clearTimeout(fitTimer);
        fitTimer = setTimeout(() => {
          const v = document.querySelector('video.html5-main-video'), box = v?.closest('.html5-video-player');
          if (!v || !box || document.fullscreenElement || document.webkitFullscreenElement || v.webkitDisplayingFullscreen) return;
          const a = v.getBoundingClientRect(), b = box.getBoundingClientRect();
          if (a.width < 2 || b.width < 2) return;
          if (a.left < b.left - 3 || a.right > b.right + 3 || a.top < b.top - 3 || a.bottom > b.bottom + 3) {
            if (pass < 2) window.dispatchEvent(new Event('resize'));
            else if (v.videoWidth && v.videoHeight) {
              const k = Math.min(b.width / v.videoWidth, b.height / v.videoHeight), w = v.videoWidth * k, h = v.videoHeight * k;
              Object.assign(v.style, {width: w + 'px', height: h + 'px', left: (b.width - w) / 2 + 'px', top: (b.height - h) / 2 + 'px'});
              return;
            }
          }
          if (pass < 3) checkFit(pass + 1);
        }, [350, 500, 700, 1200][pass]);
      };
      for (const t of ['fullscreenchange', 'webkitfullscreenchange']) document.addEventListener(t, () => checkFit());
      window.addEventListener('webkitendfullscreen', () => checkFit(), true);
      window.addEventListener('orientationchange', () => checkFit());
    }
  } catch (_) {}
  // Checkt of het element waarop getypt wordt een tekstveld is (input, textarea, etc.),
  // zodat onze sneltoetsen daar niet per ongeluk ingrijpen terwijl iemand aan het typen is.
  const editable = target => target?.closest?.('input,textarea,select,[contenteditable="true"],[role="textbox"]');
  // Geeft het bereik terug waarbinnen je mag spoelen: [begin, eind] in seconden.
  // v.seekable is de info die de browser bijhoudt over welk deel van de video al
  // beschikbaar is om naartoe te springen (bij livestreams is dat niet [0, duration]).
  function bounds(v) {
    try { if (v.seekable.length) return [v.seekable.start(0),v.seekable.end(v.seekable.length-1)]; } catch (_) {}
    return Number.isFinite(v.duration) && v.duration > 0 ? [0,v.duration] : null;
  }
  // Spoelt "delta" seconden vooruit (positief) of achteruit (negatief), maar nooit
  // buiten het toegestane bereik (Math.max/Math.min knijpen de waarde daartussen).
  // V18: bij YouTube via de eigen speler (movie_player) — dan blijven YouTube's tijdbalk,
  // volumeschuif en interne status gelijk — terwijl de bedieningslaag onzichtbaar blijft.
  const ytPlayer = () => { const p=document.getElementById('movie_player'); return p && typeof p.seekTo==='function' ? p : null; };
  // Verbergt YouTube's controls/"bezel" (het ◀◀ 5 / 🔊-plaatje) heel even na onze bediening.
  function hideOverlay() {
    const p=document.getElementById('movie_player'); if(!p) return;
    let st=document.getElementById('joetoep-quiet-controls');
    if(!st){st=document.createElement('style');st.id='joetoep-quiet-controls';
      st.textContent='#movie_player.joetoep-quiet .ytp-chrome-bottom,#movie_player.joetoep-quiet .ytp-chrome-top,#movie_player.joetoep-quiet .ytp-gradient-bottom,#movie_player.joetoep-quiet .ytp-gradient-top,#movie_player.joetoep-quiet .ytp-bezel,#movie_player.joetoep-quiet .ytp-bezel-text-wrapper,#movie_player.joetoep-quiet .ytp-doubletap-ui-legacy,#movie_player.joetoep-quiet .ytp-seek-overlay,#movie_player.joetoep-quiet .ytp-volume-hud{opacity:0 !important;visibility:hidden !important;transition:none !important}';
      (document.head||document.documentElement).appendChild(st);}
    p.classList.add('joetoep-quiet');
    // Zonder "ytp-autohide" toont YouTube de balk bij de eerstvolgende muisbeweging; met blijft hij weg.
    p.classList.add('ytp-autohide');
    clearTimeout(hideOverlay.t);
    hideOverlay.t=setTimeout(()=>p.classList.remove('joetoep-quiet'),1200);
  }
  // V19: YouTube's bediening tonen (en optioneel het voorbeeldplaatje op de tijdbalk) tijdens
  // het scrubben met een veeg: we "bewegen" de muis over de tijdbalk op de nieuwe positie, dan
  // tekent YouTube zelf zijn balk + storyboard-thumbnail.
  function revealAt(p, time, duration) {
    try {
      p.classList.remove('joetoep-quiet','ytp-autohide');
      p.dispatchEvent(new MouseEvent('mousemove',{bubbles:true,clientX:10,clientY:10}));
      if (!cfg.scrubThumbnail || !Number.isFinite(duration) || duration <= 0) return;
      const bar=p.querySelector('.ytp-progress-bar'); if(!bar) return;
      const r=bar.getBoundingClientRect(); if(!r.width) return;
      const x=r.left+r.width*Math.max(0,Math.min(1,time/duration)), y=r.top+r.height/2;
      for (const type of ['mouseover','mousemove']) bar.dispatchEvent(new MouseEvent(type,{bubbles:true,clientX:x,clientY:y}));
      clearTimeout(revealAt.t);
      revealAt.t=setTimeout(()=>{ try{ bar.dispatchEvent(new MouseEvent('mouseout',{bubbles:true,clientX:x,clientY:y})); }catch(_){} },900);
    } catch (_) {}
  }
  // V19.2: ultra-responsief scrubben. Tijdens een veeg rekenen we verder vanaf ons EIGEN doel
  // (niet vanaf YouTube's tijd, die na een seek even achterloopt), tekenen we het rode bolletje en
  // de rode balk METEEN op de nieuwe plek, en laten we YouTube hooguit elke `seekThrottleMs` echt
  // spoelen (+ altijd een laatste seek als je stopt). Zo volgt de balk je vingers per frame.
  const scrub = {target: 0, last: 0, lastSeek: 0, timer: 0};
  function paintProgress(p, time, duration) {
    if (!Number.isFinite(duration) || duration <= 0) return;
    const f = Math.max(0, Math.min(1, time / duration));
    const bar = p.querySelector('.ytp-progress-bar'), play = p.querySelector('.ytp-play-progress'), knob = p.querySelector('.ytp-scrubber-container');
    const width = bar?.getBoundingClientRect().width || 0;
    if (play) { play.style.transition = 'none'; play.style.transform = `scaleX(${f})`; }
    if (knob && width) { knob.style.transition = 'none'; knob.style.transform = `translateX(${f * width}px)`; }
    const label = p.querySelector('.ytp-time-current');
    if (label) { const t = Math.floor(time), h = Math.floor(t / 3600), m = Math.floor(t % 3600 / 60), sec = String(t % 60).padStart(2, '0');
      label.textContent = h ? `${h}:${String(m).padStart(2, '0')}:${sec}` : `${m}:${sec}`; }
  }
  function seek(delta, reveal=false) {
    const p=ytPlayer();
    if(p){ try {
      const now=Date.now(), dur=Number(p.getDuration?.())||Infinity;
      const base = now - scrub.last < 450 ? scrub.target : Number(p.getCurrentTime());
      if(Number.isFinite(base)){
        const target=Math.max(0,Math.min(dur,base+delta));
        scrub.target = target; scrub.last = now;
        if (reveal) revealAt(p,target,dur); else hideOverlay();
        paintProgress(p, target, dur);                     // direct zichtbaar, elk frame
        const doSeek = () => { scrub.lastSeek = Date.now(); try { p.seekTo(scrub.target, true); } catch (_) {} paintProgress(p, scrub.target, dur); };
        clearTimeout(scrub.timer);
        // Pijltjestoetsen (geen veeg) spoelen altijd meteen; alleen vegen wordt gedoseerd.
        if (!reveal || now - scrub.lastSeek >= cfg.seekThrottleMs) { doSeek(); if (!reveal) return true; }
        scrub.timer = setTimeout(doSeek, cfg.seekThrottleMs);  // laatste positie altijd echt spoelen
        return true;
      }
    } catch(_){} }
    const v=pick(), range=v && bounds(v);if (!range) return false;
    v.currentTime=Math.max(range[0],Math.min(range[1],v.currentTime+delta));return true;
  }
  // V23: volumepercentage in beeld (zoals YouTube bij de pijltjestoetsen) — bij vegen én pijltjes.
  // Eigen element in de speler (dus ook zichtbaar in fullscreen); YouTube's eigen bezel blijft
  // tijdens onze bediening verborgen, zodat je nooit twee plaatjes ziet.
  function volumeHud(percent, muted) {
    try {
      const fs = document.fullscreenElement || document.webkitFullscreenElement;
      const player = document.getElementById('movie_player');
      const host = (player && player.getBoundingClientRect().width > 0) ? player : (fs || document.body);
      if (!host) return;
      let hud = document.getElementById('joetoep-volume-hud');
      if (!hud) {
        hud = document.createElement('div'); hud.id = 'joetoep-volume-hud';
        hud.setAttribute('role', 'status'); hud.setAttribute('aria-live', 'polite');
        hud.style.cssText = 'position:absolute;top:10%;left:50%;transform:translateX(-50%);display:flex;align-items:center;gap:10px;' +
          'padding:9px 18px 9px 14px;border-radius:999px;background:rgba(0,0,0,.62);color:#fff;font:500 19px/1.1 "YouTube Sans",Roboto,Arial,system-ui,sans-serif;' +
          'font-variant-numeric:tabular-nums;z-index:2147483646;pointer-events:none;opacity:0;transition:opacity .12s ease-out;visibility:visible!important';
      }
      if (hud.parentNode !== host) host.appendChild(hud);
      hud.style.position = host === document.body ? 'fixed' : 'absolute';
      // Geen innerHTML: YouTube dwingt Trusted Types af (een tekst-HTML-toewijzing wordt geweigerd).
      const level = muted || percent === 0 ? 0 : percent < 34 ? 1 : percent < 67 ? 2 : 3;
      const NS = 'http://www.w3.org/2000/svg';
      const path = (d, fill) => { const p = document.createElementNS(NS, 'path'); p.setAttribute('d', d); if (fill) { p.setAttribute('fill', '#fff'); p.setAttribute('stroke', 'none'); } return p; };
      const svg = document.createElementNS(NS, 'svg');
      for (const [k, v] of [['width','24'],['height','24'],['viewBox','0 0 24 24'],['fill','none'],['stroke','#fff'],['stroke-width','2'],['stroke-linecap','round'],['aria-hidden','true']]) svg.setAttribute(k, v);
      svg.appendChild(path('M4 9.5h3.5L12 5.5v13l-4.5-4H4z', true));
      const waves = ['M15.5 9.2a3.5 3.5 0 0 1 0 5.6', 'M17.8 6.8a7 7 0 0 1 0 10.4', 'M20 4.6a10 10 0 0 1 0 14.8'];
      for (let i = 0; i < level; i++) svg.appendChild(path(waves[i]));
      if (level === 0) svg.appendChild(path('M16 9.5l5 5M21 9.5l-5 5'));
      const label = document.createElement('span'); label.textContent = percent + '%';
      hud.replaceChildren(svg, label);
      hud.setAttribute('aria-label', 'Volume ' + percent + '%');
      hud.style.opacity = '1';
      clearTimeout(volumeHud.t);
      volumeHud.t = setTimeout(() => { hud.style.opacity = '0'; }, 900);
    } catch (_) {}
  }
  // Verandert het volume met "delta" (bijvoorbeeld 0.05 = 5%), afgerond op hele procenten
  // en geknepen tussen 0 en 1. Als het volume boven 0 komt, zetten we mute automatisch uit.
  let exactVolume=NaN;
  function volume(delta, reveal=false) {
    const p=ytPlayer();
    if(p && typeof p.setVolume==='function' && typeof p.getVolume==='function'){ try {
      // V27.1: fracties onthouden. Een trackpad levert per event maar ~0,3–0,9 %; Math.round gooide dat weg,
      // waardoor je eerst moest "doortrekken" voordat het volume bewoog. Nu telt elke beweging mee.
      const cur=Number(p.getVolume());
      if(!(Math.abs(exactVolume-cur)<1))exactVolume=cur;   // iemand anders (YouTube, toetsen) veranderde het
      exactVolume=Math.max(0,Math.min(100,exactVolume+delta*100));
      const next=Math.round(exactVolume);
      p.setVolume(next); if(next>0) p.unMute?.(); else p.mute?.();
      if (reveal) revealAt(p, Number(p.getCurrentTime?.())||0, NaN); else hideOverlay();
      volumeHud(next, next === 0);
      return true;
    } catch(_){} }
    const v=pick();if(!v)return false;
    v.volume=Math.round(Math.max(0,Math.min(1,v.volume+delta))*10000)/10000;   // V27.1: fijner afronden (was op 1 %: kleine stapjes vielen weg)
    if(v.volume>0)v.muted=false;
    volumeHud(Math.round(v.volume*100), v.muted);
    return true;
  }
  // V18: afspeelsnelheid met één klik (0.25–4×), via YouTube's speler als die er is.
  const RATES=[0.25,0.5,0.75,1,1.25,1.5,1.75,2,2.5,3,4];
  // V34.3.1: de echte snelheid is die van de video. YouTube's speler zegt nooit meer dan 2, ook als de video op 3× staat:
  // "sneller" bleef daardoor op 2,5× hangen en "langzamer" sprong van 3× naar 1,75×. Tijdens reclame telt YouTube's antwoord.
  const rateNow = () => {
    const p=ytPlayer(), said=Number(p?.getPlaybackRate?.()), own=Number(pick()?.playbackRate);
    if(own>=0.1 && own<=4 && !p?.classList.contains('ad-showing'))return own;
    return said>0?said:1;
  };
  function rate(direction) {
    const p=ytPlayer(), v=pick(), cur=rateNow();
    let i=RATES.findIndex(r=>r>=cur-1e-6); if(i<0)i=RATES.length-1;
    if(direction>0 && RATES[i]<=cur+1e-6) i=Math.min(RATES.length-1,i+1);
    if(direction<0) i=Math.max(0,(RATES[i]>=cur-1e-6?i:i+1)-1);
    const next=direction===0?1:RATES[i];
    // YouTube's eigen API kent alleen 0.25–2; daarboven zetten we het element zelf.
    if(p && typeof p.setPlaybackRate==='function' && next<=2){ try{p.setPlaybackRate(next);}catch(_){} }
    if(v){ v.playbackRate=next; v.defaultPlaybackRate=next; }
    return next;
  }
  // Wisselt tussen afspelen en pauzeren.
  function toggle() {
    const v=pick();if(!v)return false;
    const play=v.paused, player=document.getElementById('movie_player');
    // V11: go through YouTube's own player (as its K key does). Starting the element directly
    // left YouTube's player state 'paused', which paused the video again right after Space.
    if(player && typeof player.playVideo==='function' && typeof player.pauseVideo==='function'){
      window.JoeToepMedia.noteIntent?.(play?'play':'pause');
      try { play?player.playVideo():player.pauseVideo(); return true; } catch (_) {}
    }
    window.JoeToepMedia.remoteAction(play?'play':'pause');return true;
  }
  // Luistert naar toetsaanslagen op het hele window. e.isTrusted is true als de toets
  // écht door de gebruiker is ingedrukt (niet door een script nagemaakt) — een
  // veiligheidscheck. We negeren ook typwerk in tekstvelden en als Ctrl ingedrukt is.
  window.addEventListener('keydown', e => {
    // V19.2: F verlaat fullscreen ook als YouTube niet de eigenaar is (zie exitAnyFullscreen hieronder).
    if (e.isTrusted && !e.metaKey && !e.ctrlKey && !e.altKey && (e.key === 'f' || e.key === 'F') && !editable(e.target) &&
        typeof foreignFullscreen === 'function' && foreignFullscreen() && exitAnyFullscreen()) {
      e.preventDefault(); e.stopImmediatePropagation(); return;
    }
    const v=pick();if(!e.isTrusted || !v || editable(e.target) || e.ctrlKey)return;
    let handled=false;
    // V11: YouTube's own player already toggles on Space (like K). Handling it here as well
    // toggled twice, so Space from pause played and immediately paused again on Mac.
    const youtubeOwnsSpace=Boolean(document.getElementById('movie_player')) && !document.documentElement.hasAttribute('data-joetoep-stage');
    // V24.0.1 (Mac): in YouTube's fullscreen doen de gewone pijltjes precies wat YouTube doet — YouTube
    // zelf spoelt 5 s / regelt 5 % volume en toont zijn eigen "5 seconden"- en volume-plaatje + balk.
    // Alleen ⌥/⌘-combinaties (30/60 s) blijven van JoeToep.
    const youtubeFullscreenKeys = !window.JOETOEP_MOBILE && youtubeOwnsSpace && Boolean(fsElement()) &&
      ['ArrowLeft','ArrowRight','ArrowUp','ArrowDown'].includes(e.key) && !e.metaKey && !e.altKey && !e.shiftKey;
    if (youtubeFullscreenKeys) return;
    // Spatie pauzeert/speelt af, maar alleen als YouTube's eigen speler dat nog niet zelf doet.
    if(e.key===' ' && !e.metaKey && !e.altKey && !youtubeOwnsSpace)handled=toggle();
    // Pijl-links/rechts spoelt: normaal 5 seconden, met Alt 30, met Alt+Cmd 60.
    if(['ArrowLeft','ArrowRight'].includes(e.key)) {
      const step=e.altKey?(e.metaKey?60:30):cfg.keySeek;
      if(!e.metaKey||e.altKey)handled=seek(e.key==='ArrowRight'?step:-step,cfg.showControlsOnKeys);
    }
    // Pijl-omhoog/omlaag verandert het volume met 5%, tenzij Cmd of Alt ingedrukt is
    // (die combinaties zijn dan voor iets anders, zoals browser-sneltoetsen).
    if(!e.metaKey && !e.altKey && ['ArrowUp','ArrowDown'].includes(e.key))handled=volume(e.key==='ArrowUp'?cfg.volumeStep*5:-cfg.volumeStep*5,cfg.showControlsOnKeys);
    // preventDefault stopt het standaardgedrag van de browser voor deze toets;
    // stopImmediatePropagation zorgt dat geen andere listener de toets ook nog verwerkt.
    // We sturen ook een eigen event ('joetoep-controls-used') zodat andere delen van de
    // app weten dat er net bediend is (bijv. om besturingsknoppen even te tonen).
    if(handled){e.preventDefault();e.stopImmediatePropagation();document.dispatchEvent(new Event('joetoep-controls-used'));}
  },true);
  // dx/dy tellen de sleepafstand van een trackpad-swipe op; lastWheel onthoudt wanneer de
  // vorige wheel-beweging was, zodat een nieuwe swipe na een korte stilte weer bij 0 begint.
  let dx=0,dy=0,lastWheel=0;
  // 'wheel' is het event voor scrollen/swipen (muiswiel of trackpad).
  window.addEventListener('wheel',e=>{
    const v=pick();if(!e.isTrusted||e.ctrlKey||!v||editable(e.target))return;
    // Alleen in fullscreen (echte browser-fullscreen, of onze eigen "stage"-fullscreen).
    const fullscreen=document.fullscreenElement||document.documentElement.hasAttribute('data-joetoep-stage');
    if(!fullscreen)return;
    // V19.1 (Mac): de app zelf scrubt/regelt het volume (per apparaat instelbaar). Hier alleen
    // voorkomen dat YouTube in fullscreen gaat scrollen (en zijn videolijst omhoog schuift).
    if(cfg.nativeWheel){e.preventDefault();e.stopImmediatePropagation();return;}
    // Als er meer dan 180ms stilte was, begint een nieuwe swipe-telling (anders zou een
    // kleine beweging lang geleden nog meetellen bij een nieuwe swipe).
    if(Date.now()-lastWheel>180){dx=0;dy=0;}lastWheel=Date.now();
    // e.deltaMode vertelt in welke eenheid deltaX/deltaY zijn: 0=pixels, 1=regels, 2=pagina's.
    // We schalen regels/pagina's om naar ongeveer pixel-grootte, zodat de drempels hieronder
    // (>=45) overal ongeveer even gevoelig aanvoelen.
    const scale=e.deltaMode===1?16:e.deltaMode===2?120:1;
    dx+=e.deltaX*scale;dy+=e.deltaY*scale;
    // Horizontale swipe (groter dan verticale, en groot genoeg): spoelen. Verticale swipe:
    // volume aanpassen. Na een actie beginnen we de teller weer op 0.
    // V19: kleine, gelijkmatige stapjes: elke `swipeThreshold` px = één stap van `swipeSeek` s
    // (standaard 5 s) of `volumeStep` (standaard 1%). Werkt ook met Mac Mouse Fix (die stuurt
    // gewone scroll-events, soms in regels i.p.v. pixels — daarom de schaal hierboven).
    const t=cfg.swipeThreshold;
    while(Math.abs(dx)>Math.abs(dy) && Math.abs(dx)>=t){seek(dx>0?cfg.swipeSeek:-cfg.swipeSeek,cfg.showControlsOnSwipe);dx-=Math.sign(dx)*t;dy=0;}
    while(Math.abs(dy)>=t && Math.abs(dy)>=Math.abs(dx)){volume(dy<0?cfg.volumeStep:-cfg.volumeStep,cfg.showControlsOnSwipe);dy-=Math.sign(dy)*t;dx=0;}
    e.preventDefault();e.stopImmediatePropagation();document.dispatchEvent(new Event('joetoep-controls-used'));
  },{capture:true,passive:false});
  // ── V19.2: scrubben met één vinger over de INLINE speler (iPhone/iPad) ─────────────────
  // Horizontaal vegen over de video = spoelen (de YouTube-balk + voorbeeldplaatje verschijnen).
  // Pas na 12 px én duidelijk horizontaal nemen we het over; verticaal = gewoon de pagina scrollen.
  // In Apple's fullscreen-speler niet nodig (die heeft zijn eigen gebaren).
  let touch = null;
  const playerArea = t => t?.closest?.('#movie_player, .html5-video-player, ytm-player, .player-container, video');
  window.addEventListener('touchstart', e => {
    if (!cfg.touchScrub || e.touches.length !== 1 || !playerArea(e.target) || !ytPlayer()) { touch = null; return; }
    const t = e.touches[0];
    touch = {x: t.clientX, y: t.clientY, lastX: t.clientX, active: false};
  }, {capture: true, passive: true});
  window.addEventListener('touchmove', e => {
    if (!touch || e.touches.length !== 1) return;
    const t = e.touches[0], dx = t.clientX - touch.x, dy = t.clientY - touch.y;
    if (!touch.active) {
      if (Math.abs(dx) < 12 || Math.abs(dx) < Math.abs(dy) * 1.4) { if (Math.abs(dy) > 16) touch = null; return; }
      touch.active = true;
    }
    e.preventDefault(); e.stopImmediatePropagation();
    const step = (t.clientX - touch.lastX) * cfg.touchSeekPerPx * (cfg.invertTouch ? -1 : 1);
    touch.lastX = t.clientX;
    if (Math.abs(step) >= 0.01) seek(step, cfg.showControlsOnSwipe);
  }, {capture: true, passive: false});
  window.addEventListener('touchend', e => {
    if (touch?.active) { e.preventDefault(); e.stopImmediatePropagation(); document.dispatchEvent(new Event('joetoep-controls-used')); }
    touch = null;
  }, {capture: true, passive: false});

  // ── V19.2: fullscreen ⇄ pauze, en nooit meer "vast" in fullscreen ─────────────────────
  // Wie is er fullscreen? YouTube zelf (zijn speler/watch-pagina) of iets anders (JoeToep's
  // eigen fullscreen, of Apple's videoweergave)? In het tweede geval dacht YouTube dat hij NIET
  // fullscreen was: dubbelklik, F en het icoontje rechtsonder probeerden dan fullscreen AAN te
  // zetten en deden niets — alleen Esc werkte. Nu verlaten die drie altijd fullscreen.
  const fsElement = () => document.fullscreenElement || document.webkitFullscreenElement || null;
  const youtubeOwnsFullscreen = () => Boolean(document.querySelector('ytd-watch-flexy[fullscreen], ytm-app [fullscreen]') ||
    document.getElementById('movie_player')?.classList.contains('ytp-fullscreen'));
  function exitAnyFullscreen() {
    const v = pick();
    try { if (fsElement()) { (document.exitFullscreen || document.webkitExitFullscreen)?.call(document); return true; } } catch (_) {}
    try { if (v && v.webkitDisplayingFullscreen) { v.webkitExitFullscreen(); return true; } } catch (_) {}
    try { if (v && v.webkitPresentationMode === 'fullscreen') { v.webkitSetPresentationMode('inline'); return true; } } catch (_) {}
    if (document.documentElement.hasAttribute('data-joetoep-stage')) { window.JoeToepStage?.exit?.(); return true; }
    return false;
  }
  const foreignFullscreen = () => {
    const v = pick();
    return Boolean((fsElement() && !youtubeOwnsFullscreen()) || (v && (v.webkitDisplayingFullscreen || v.webkitPresentationMode === 'fullscreen')));
  };
  // V19.3 — Dubbelklik ≠ "ingedrukt houden = 2×". De tweede mousedown van een dubbelklik start
  // YouTube's houd-timer; door de fullscreen-overgang komt de mouseup nooit aan en blijft de video
  // op 2× spoelen. Daarom: tweede (en verdere) klik niet aan YouTube's houd-logica geven, en na
  // een dubbelklik / fullscreenwissel / focusverlies een loslaat-event sturen en de snelheid herstellen.
  let rateBeforePress = null, pressTarget = null;
  const onPlayer = t => t?.closest?.('#movie_player, .html5-video-player');
  const releaseHold = () => {
    const t = pressTarget || document.querySelector('#movie_player .html5-video-container, #movie_player');
    pressTarget = null;
    if (t) {
      try { t.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, pointerType: 'mouse', isPrimary: true })); } catch (_) {}
      try { t.dispatchEvent(new MouseEvent('mouseup', { bubbles: true })); } catch (_) {}
      try { t.dispatchEvent(new PointerEvent('pointercancel', { bubbles: true, pointerType: 'mouse', isPrimary: true })); } catch (_) {}
    }
    const v = pick(), before = rateBeforePress;
    rateBeforePress = null;
    if (v && before != null && Math.abs(v.playbackRate - before) > 0.01) setRate(before);
  };
  ['pointerdown', 'mousedown'].forEach(type => window.addEventListener(type, e => {
    if (!e.isTrusted || e.button !== 0 || !onPlayer(e.target) || e.target?.closest?.('.ytp-chrome-bottom, .ytp-chrome-top, button')) return;
    if (e.detail >= 2) { e.stopImmediatePropagation(); return; }    // tweede klik van een dubbelklik
    const v = pick();
    if (v) rateBeforePress = v.playbackRate;
    pressTarget = e.target;
  }, true));
  window.addEventListener('dblclick', e => { if (e.isTrusted && onPlayer(e.target)) setTimeout(releaseHold, 0); }, true);
  ['fullscreenchange', 'webkitfullscreenchange'].forEach(t => document.addEventListener(t, () => { if (rateBeforePress != null) setTimeout(releaseHold, 0); }));
  window.addEventListener('blur', () => { if (rateBeforePress != null) releaseHold(); });
  window.addEventListener('mouseup', () => { pressTarget = null; setTimeout(() => { rateBeforePress = null; }, 0); }, true);
  // V34.2: een veeg over het scherm eindigt zonder mouseup. De snelheid van dat moment bleef dan onthouden, en kwam
  // later terug zodra je de app verliet (video gepauzeerd), over de snelheid heen die je intussen had gekozen.
  for (const type of ['pointerup', 'pointercancel']) window.addEventListener(type, e => {
    if (e.isTrusted) { pressTarget = null; setTimeout(() => { rateBeforePress = null; }, 0); }
  }, true);

  // Dubbelklik op de video of klik op YouTube's fullscreen-knop: als YouTube het niet zelf kan, doen wij het.
  window.addEventListener('dblclick', e => {
    if (!e.isTrusted || !foreignFullscreen() || !e.target?.closest?.('#movie_player, video, .html5-video-player')) return;
    if (exitAnyFullscreen()) { e.preventDefault(); e.stopImmediatePropagation(); }
  }, true);
  window.addEventListener('click', e => {
    if (!e.isTrusted || !foreignFullscreen() || !e.target?.closest?.('.ytp-fullscreen-button, .fullscreen-icon, button[aria-label*="ullscreen" i]')) return;
    if (exitAnyFullscreen()) { e.preventDefault(); e.stopImmediatePropagation(); }
  }, true);
  // V25 (Mac): klik op YouTube's fullscreen-knop terwijl de video fullscreen staat = eruit. De app kijkt
  // dan na of WebKit er ook echt uit gaat (en helpt anders), net als bij Esc, F en dubbelklik.
  if (!window.JOETOEP_MOBILE) window.addEventListener('click', e => {
    if (!e.isTrusted || !fsElement() || !e.target?.closest?.('.ytp-fullscreen-button')) return;
    setTimeout(() => document.dispatchEvent(new Event('joetoep-exit-window-fullscreen')), 0);
  }, true);
  // ── V23.1: Mac-fullscreen — klik = pauze/afspelen, dubbelklik = fullscreen uit. ALTIJD. ──────────
  // In fullscreen deed een klik op het beeld niets (F, Esc en spatie werkten wel; de knoppen in de
  // balk ook). YouTube's eigen klik-op-de-video werkt in WebKit's fullscreen-venster niet
  // betrouwbaar. Daarom neemt JoeToep in fullscreen de klik op het BEELD zelf over (capture, vóór
  // YouTube, dus nooit dubbel): 1e klik schakelt meteen (geen wachttijd), 2e klik van een
  // dubbelklik zet de stand terug (dus netto geen pauze-flits) en verlaat fullscreen. Klikken op
  // knoppen, menu's, de tijdbalk, kaarten, eindschermen en advertenties gaan gewoon naar YouTube.
  // Alleen in Debug-builds met de vlag aan: kleine logregel in beeld (ook in fullscreen).
  const dbg = msg => {
    if (!window.JOETOEP_DEBUG) return;
    try {
      let o = document.getElementById('jt-dbg');
      if (!o) { o = document.createElement('div'); o.id = 'jt-dbg'; o.style.cssText = 'position:fixed;left:8px;top:40px;max-width:70vw;z-index:2147483647;background:rgba(0,0,0,.8);color:#0f0;font:12px monospace;padding:6px;pointer-events:none;white-space:pre-wrap'; }
      (document.fullscreenElement || document.body).appendChild(o);
      o.textContent = ((o.textContent || '').split('\n').slice(-7).join('\n') + '\n' + (Date.now() % 100000) + ' ' + msg).trim();
    } catch (_) {}
  };
  let nativeSurfaceClick = () => 'unavailable';
  if (!window.JOETOEP_MOBILE) {
    const nonSurface = '.ytp-chrome-bottom, .ytp-chrome-top, .ytp-chrome-controls, .ytp-popup, .ytp-settings-menu, .ytp-panel, ' +
      '.ytp-contextmenu, .ytp-ce-element, .ytp-cards-teaser, .ytp-cards-button, .ytp-endscreen-content, .ytp-videowall-still, ' +
      '.ytp-autonav-endscreen, .ytp-autonav-endscreen-countdown-overlay, .ytp-suggestion-set, .ytp-paid-content-overlay, ' +
      '.ytp-ad-module, .ytp-ad-player-overlay, .ytp-ad-player-overlay-layout, .ytp-skip-ad, .ytp-ad-skip-button-container, ' +
      '.video-ads, .iv-click-target, .ytp-iv-video-content a, .ytp-fullerscreen-edu-button, .ytp-miniplayer-ui, ' +
      '.ytp-overflow-panel, .ytp-share-panel, .ytp-search-panel, .ytp-error, .ytp-sponsorship-overlay, ' +
      '.joetoep-sb-layer *, #joetoep-stage-controls, button, a[href], input, select, textarea, [role="button"], [role="menuitem"], ' +
      '[role="slider"], [role="dialog"]';
    const inFullscreenNow = () => Boolean(fsElement() || document.documentElement.hasAttribute('data-joetoep-stage') ||
      document.querySelector('ytd-watch-flexy[fullscreen]'));
    const surface = t => {
      if (!t?.closest || !(t.closest('#movie_player, .html5-video-player') || t.matches?.('video[data-joetoep-video]'))) return false;
      return !t.closest(nonSurface);
    };
    // Staat er een YouTube-menu (instellingen, delen …) open, dan sluit een klik op het beeld eerst dát.
    const popupOpen = () => Array.from(document.querySelectorAll('#movie_player .ytp-popup, #movie_player .ytp-settings-menu'))
      .some(p => p.offsetWidth > 0 && p.offsetHeight > 0 && getComputedStyle(p).display !== 'none');
    // Het video-element zelf is de waarheid (YouTube's status kan "buffering" zeggen terwijl hij stilstaat).
    const isPlayingNow = () => {
      const v = pick();
      if (v) return !v.paused && !v.ended;
      const s = ytPlayer()?.getPlayerState?.();
      return s === 1 || s === 3;
    };
    const setPlaying = on => {
      const p = ytPlayer(), v = pick();
      window.JoeToepMedia?.noteIntent?.(on ? 'play' : 'pause');
      try {
        if (p && typeof p.playVideo === 'function' && typeof p.pauseVideo === 'function') { on ? p.playVideo() : p.pauseVideo(); }
        else if (v) { on ? v.play()?.catch(() => {}) : v.pause(); }
      } catch (_) {}
    };
    // Klein middenplaatje (▶ / ❚❚) zoals YouTube het toont — geen innerHTML (Trusted Types).
    function playBezel(playing) {
      try {
        const mp = document.getElementById('movie_player');
        const host = (mp && mp.getBoundingClientRect().width > 0) ? mp : (fsElement() || document.body);
        if (!host) return;
        let b = document.getElementById('joetoep-click-bezel');
        if (!b) {
          b = document.createElement('div'); b.id = 'joetoep-click-bezel'; b.setAttribute('aria-hidden', 'true');
          // V24.0.1: maten en animatie van YouTube's eigen bezel (52 px, 0,5 s vervagen + vergroten ×2).
          b.style.cssText = 'position:absolute;left:50%;top:50%;width:52px;height:52px;margin:-26px 0 0 -26px;border-radius:50%;' +
            'background:rgba(0,0,0,.5);display:flex;align-items:center;justify-content:center;pointer-events:none;z-index:2147483646;' +
            'opacity:0;transform:scale(1);visibility:visible!important';
        }
        if (b.parentNode !== host) host.appendChild(b);
        b.style.position = host === document.body ? 'fixed' : 'absolute';
        const NS = 'http://www.w3.org/2000/svg', svg = document.createElementNS(NS, 'svg'), path = document.createElementNS(NS, 'path');
        svg.setAttribute('width', '36'); svg.setAttribute('height', '36'); svg.setAttribute('viewBox', '0 0 24 24');
        path.setAttribute('fill', '#fff');
        path.setAttribute('d', playing ? 'M8 5.5v13l10.5-6.5z' : 'M7 5.5h3.6v13H7zM13.4 5.5H17v13h-3.6z');
        svg.appendChild(path); b.replaceChildren(svg);
        b.getAnimations?.().forEach(a => a.cancel());
        if (typeof b.animate === 'function' && !matchMedia('(prefers-reduced-motion: reduce)').matches) {
          b.animate([{opacity: 1, transform: 'scale(1)'}, {opacity: 0, transform: 'scale(2)'}], {duration: 500, easing: 'linear'});
        } else { b.style.opacity = '0.9'; clearTimeout(playBezel.t); playBezel.t = setTimeout(() => { b.style.opacity = '0'; }, 350); }
      } catch (_) {}
    }
    // V24.0.1: zoals op YouTube verschijnt bij een klik ook de bedieningsbalk + titel; YouTube verbergt
    // hem zelf weer (bij spelen na ±3 s, bij pauze blijft hij staan).
    function revealControls() {
      try {
        const mp = document.getElementById('movie_player'); if (!mp) return;
        mp.classList.remove('joetoep-quiet', 'ytp-autohide');
        const r = mp.getBoundingClientRect();
        const x = r.left + r.width / 2, y = r.top + r.height / 2;
        for (const type of ['mouseover', 'mousemove']) mp.dispatchEvent(new MouseEvent(type, {bubbles: true, clientX: x, clientY: y}));
      } catch (_) {}
    }
    let firstClick = null;          // {at, wasPlaying} — voor de terugzet bij een dubbelklik
    // Eén plek voor de klik-logica: de pagina zelf (click) én de app (als macOS de klik niet aan
    // de pagina gaf, zie MacNavigationMonitor) gebruiken dezelfde regels.
    function surfaceClick(detail) {
      const now = Date.now();
      dbg('surfaceClick ' + detail + ' playing=' + isPlayingNow() + ' fs=' + inFullscreenNow());
      if (detail >= 2) {
        // Tweede klik van een dubbelklik: stand van vóór de eerste klik terug en fullscreen uit.
        const keepPaused = firstClick ? !firstClick.wasPlaying : !isPlayingNow();
        if (firstClick && now - firstClick.at < 700 && isPlayingNow() !== firstClick.wasPlaying) setPlaying(firstClick.wasPlaying);
        firstClick = null;
        if (detail === 2) {
          window.__joetoepDblClickExitAt = now;
          // Stond hij stil vóór de dubbelklik, dan blijft hij na het verlaten ook stil (niet "doorspelen").
          // YouTube kan een net gestarte play() nog afmaken ná onze pauze; daarom kort nakijken.
          window.__joetoepDblClickKeepPaused = keepPaused;
          if (keepPaused) for (const ms of [120, 380, 800, 1400]) setTimeout(() => {
            const v = pick();
            if (v && !v.paused && Date.now() - (window.__joetoepDblClickExitAt || 0) < 1600) { dbg('keep paused after dblclick'); setPlaying(false); }
          }, ms);
          if (!exitAnyFullscreen()) document.dispatchEvent(new Event('joetoep-exit-window-fullscreen'));
        }
        return 'exit';
      }
      const wasPlaying = isPlayingNow();
      firstClick = {at: now, wasPlaying};
      setPlaying(!wasPlaying);
      playBezel(!wasPlaying);
      revealControls();
      document.dispatchEvent(new Event('joetoep-controls-used'));
      return wasPlaying ? 'paused' : 'playing';
    }
    nativeSurfaceClick = detail => {
      dbg('native click ' + detail);
      if (!inFullscreenNow() || popupOpen()) return 'ignored';
      // De klik kwam via de app (de pagina zag hem niet): telt als echte aanraking van de speler,
      // dus ook een "stil te houden" herstelde video mag nu spelen.
      try { window.JoeToepMedia?.quiet?.(0); } catch (_) {}
      return surfaceClick(Number(detail) || 1);
    };
    window.addEventListener('click', e => {
      if (!e.isTrusted || e.button !== 0 || e.metaKey || e.ctrlKey || e.altKey || e.shiftKey) return;
      dbg('page click ' + e.detail + ' ' + (e.target?.localName || '?') + ' surface=' + surface(e.target));
      if (!inFullscreenNow() || !surface(e.target)) return;
      if (popupOpen()) return;                                   // YouTube sluit zijn menu
      e.preventDefault(); e.stopImmediatePropagation();
      surfaceClick(e.detail);
    }, true);
    // De tweede klik van een dubbelklik gaat in fullscreen helemaal niet naar YouTube's speler
    // (die startte anders na het verlaten soms nog even de video).
    for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) window.addEventListener(type, e => {
      if (!e.isTrusted || e.button !== 0 || !firstClick || Date.now() - firstClick.at > 450) return;
      if (inFullscreenNow() && surface(e.target)) e.stopImmediatePropagation();
    }, true);
    // YouTube's eigen dubbelklik (fullscreen aan/uit) mag niet nóg eens schakelen.
    window.addEventListener('dblclick', e => {
      if (!e.isTrusted) return;
      if (Date.now() - (window.__joetoepDblClickExitAt || 0) < 800 && (surface(e.target) || e.target === document.documentElement)) {
        e.preventDefault(); e.stopImmediatePropagation();
      }
    }, true);
  }
  // Gepauzeerd → uit fullscreen (instelbaar). Pas na 350 ms, zodat buffering, kwaliteitswissels
  // en spoelen (korte pauzes) niet meteen fullscreen sluiten; en nooit tijdens Picture in Picture.
  let pauseTimer = 0;
  window.addEventListener('pause', e => {
    const v = e.target;
    if (!cfg.exitFullscreenOnPause || !(v instanceof HTMLVideoElement) || v !== pick()) return;
    clearTimeout(pauseTimer);
    pauseTimer = setTimeout(() => {
      if (!v.paused || v.ended || v.seeking || v.webkitPresentationMode === 'picture-in-picture' || document.pictureInPictureElement) return;
      if (window.JoeToepMedia?.diagnostics?.().rawVisibility === 'hidden') return;   // app op de achtergrond / PiP-overdracht
      // Onthouden: bij de volgende "play" gaat de video weer automatisch fullscreen.
      if (exitAnyFullscreen()) window.__joetoepExitedByPause = true;
    }, 350);
  }, true);
  window.addEventListener('play', () => clearTimeout(pauseTimer), true);

  // V20 — Na het verlaten van fullscreen gewoon doorspelen (iPhone/iPad pauzeren dan vanzelf).
  // Alleen als de video vlak vóór het verlaten nog speelde; zelf gepauzeerd = gepauzeerd blijven,
  // en niet als JoeToep zelf fullscreen sloot omdat je pauzeerde.
  let lastPlayingAt = 0, lastUserPauseAt = 0, resumeUntil = 0, lastPlayAt = 0, fsPauseAt = 0;
  // V31.2: iOS 27 meldt "inline" al vóór de pauze van ✕; tot webkitendfullscreen hoort een pauze nog bij fullscreen.
  let nativeOpen = false;
  window.addEventListener('webkitbeginfullscreen', () => { nativeOpen = true; }, true);
  const markPlaying = v => { if (v instanceof HTMLVideoElement && !v.paused) lastPlayingAt = Date.now(); };
  window.addEventListener('playing', e => markPlaying(e.target), true);
  window.addEventListener('play', e => { if (e.target === pick()) lastPlayAt = Date.now(); }, true);
  window.addEventListener('timeupdate', e => markPlaying(e.target), true);
  window.addEventListener('pause', e => {
    const v = e.target;
    if (!(v instanceof HTMLVideoElement) || v !== pick()) return;
    if (Date.now() < resumeUntil && !window.__joetoepExitedByPause && !v.ended) {
      resumeUntil = 0;
      setTimeout(() => { if (v.paused && !v.ended) v.play()?.catch(() => {}); }, 60);
    } else if (!fsElement() && !v.webkitDisplayingFullscreen && !nativeOpen) {
      lastUserPauseAt = Date.now();
    } else {
      fsPauseAt = Date.now();   // V26: pauze ín fullscreen (❚❚ in de speler)
    }
  }, true);
  const fullscreenLeft = () => {
    // V26 (iPhone/iPad): fullscreen verlaten (omlaag vegen, ✕, rechtop draaien) = inline blijven.
    // Daarna 3 s geen automatische fullscreen ("bij afspelen" / "bij laden") — anders sprong de video
    // na het omlaag vegen meteen weer fullscreen, omdat het hervatten hieronder als "play" telde.
    if (window.JOETOEP_MOBILE) window.__jtSkipFSUntil = Math.max(window.__jtSkipFSUntil || 0, Date.now() + 3000);
    if (cfg.resumeAfterFullscreenExit === false || window.__joetoepExitedByPause) return;
    // V26: jij pauzeerde in fullscreen (meer dan 250 ms vóór het verlaten, niet WebKit's eigen
    // pauze bij het sluiten) → gepauzeerd blijven, ook als je daarna snel omlaag veegt.
    if (fsPauseAt > lastPlayAt && Date.now() - fsPauseAt > 250) return;
    if (Date.now() - (window.__joetoepPiPClosedAt || 0) < 5000) return; // V22: PiP met ✕ gesloten
    if (window.__joetoepDblClickKeepPaused && Date.now() - (window.__joetoepDblClickExitAt || 0) < 2500) return; // V23.1
    const v = pick();
    if (!v || v.ended || v.webkitPresentationMode === 'picture-in-picture' || document.pictureInPictureElement) return;
    const wasPlaying = Date.now() - lastPlayingAt < 700 && lastPlayingAt > lastUserPauseAt;
    if (!wasPlaying) return;
    resumeUntil = Date.now() + 900;
    if (v.paused) setTimeout(() => { if (v.paused && !v.ended) v.play()?.catch(() => {}); }, 60);
  };
  window.addEventListener('webkitendfullscreen', () => { nativeOpen = false; fullscreenLeft(); }, true);
  window.addEventListener('webkitpresentationmodechanged', e => {
    if (e.target === pick() && e.target.webkitPresentationMode === 'inline') fullscreenLeft();
  }, true);
  ['fullscreenchange', 'webkitfullscreenchange'].forEach(t => document.addEventListener(t, () => { if (!fsElement()) fullscreenLeft(); }));

  // Deze functies ook buiten dit bestand beschikbaar maken, maar wel bevroren (Object.freeze)
  // zodat niemand ze per ongeluk kan overschrijven.
  // V19.1: exacte snelheid (0.1–4×, op 0.01 nauwkeurig) — voor de knoppen klein/medium/groot en de schuif.
  function setRate(value) {
    // V34.3.1: 0 is "zo langzaam mogelijk"; bij 0,25× nog een stap terug sprong naar gewone snelheid.
    const asked=Number(value), next=Math.round(Math.max(0.1,Math.min(4,Number.isFinite(asked)?asked:1))*100)/100;
    const p=ytPlayer(), v=pick();
    // YouTube's eigen API accepteert alleen zijn vaste lijst; eerst die (houdt YouTube's menu gelijk)…
    if(p && typeof p.setPlaybackRate==='function'){ try{p.setPlaybackRate(next);}catch(_){} }
    // …en daarna altijd het element zelf, zodat élke waarde (bv. 1.15×) precies klopt.
    if(v){ v.playbackRate=next; v.defaultPlaybackRate=next; }
    return next;
  }
  window.JoeToepControls=Object.freeze({seek,volume,toggle,bounds,rate,setRate,rateBy:d=>setRate(rateNow()+d),
    configure(next){ Object.assign(cfg, next||{}); return {...cfg}; },
    exitFullscreen: exitAnyFullscreen,surfaceClick: d => nativeSurfaceClick(d),rateNow});
})();
