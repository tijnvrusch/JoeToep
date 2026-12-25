/* JoeToep V17 — privacyschild voor ELKE website.
 *  • Global Privacy Control: `navigator.globalPrivacyControl = true` vertelt sites (wettelijk
 *    erkend in o.a. Californië, en gerespecteerd door veel EU-sites) dat je niet gevolgd wilt worden.
 *  • Volg-parameters (utm_…, fbclid, gclid, YouTube-`si` …) worden uit links gehaald vóór je klikt,
 *    en uit het adres van de huidige pagina (zonder de pagina te herladen).
 *  • Bekende volg-scripts/pixels worden tegengehouden als ze via JavaScript worden toegevoegd.
 * De app zet vooraf: window.JOETOEP_PRIVACY = {gpc:true, strip:true, trackers:true}.
 */
(() => {
  "use strict";
  const cfg = window.JOETOEP_PRIVACY || { gpc: true, strip: true, trackers: true };
  if (window.__joetoepPrivacy) return;           // niet twee keer installeren
  window.__joetoepPrivacy = true;

  // ── Global Privacy Control ─────────────────────────────────────────────────────────
  if (cfg.gpc) {
    try {
      // `defineProperty` maakt een eigenschap die de site kan lezen maar niet kan veranderen.
      Object.defineProperty(Navigator.prototype, "globalPrivacyControl", { get: () => true, configurable: true });
      Object.defineProperty(Navigator.prototype, "doNotTrack", { get: () => "1", configurable: true });
    } catch (_) {}
  }

  // ── Volg-parameters uit URL's halen ────────────────────────────────────────────────
  const exact = new Set(["fbclid","gclid","dclid","gbraid","wbraid","msclkid","yclid","twclid","ttclid","igshid","igsh",
    "mc_eid","mc_cid","_hsenc","_hsmi","mkt_tok","ref_src","ref_url","spm","vero_id","__s","s_cid"]);
  const prefixes = ["utm_", "hsa_", "pk_", "mtm_"];
  // V34.2: "si" en "pp" zijn volgcodes van YouTube en Spotify. Op andere sites betekenen ze iets: "pp" is op een forum
  // het aantal berichten per pagina, en zonder kwam je op de verkeerde plek uit.
  const shareCodes = new Set(["si", "pp"]), shareHosts = /(^|\.)(youtube\.com|youtu\.be|spotify\.com)$/;
  // Geeft de schone URL-tekst terug, of null als er niets te verwijderen viel.
  function clean(href) {
    let url;
    try { url = new URL(href, location.href); } catch (_) { return null; }   // ongeldige link
    if (!/^https?:$/.test(url.protocol)) return null;                         // alleen web-links
    // V34.2: alleen het stukje zelf eruit knippen. searchParams schrijft de hele rest opnieuw op ("/" wordt %2F, een lege
    // waarde krijgt "="), en dan werken een forumadres als "?/topic/12" of een ondertekende downloadlink niet meer.
    const parts = url.search.slice(1).split("&");
    const kept = parts.filter(part => {
      let k = part.split("=")[0];
      try { k = decodeURIComponent(k); } catch (_) {}
      k = k.toLowerCase();
      return !exact.has(k) && !prefixes.some(p => k.startsWith(p)) && !(shareCodes.has(k) && shareHosts.test(url.hostname));
    });
    if (kept.length === parts.length) return null;
    url.search = kept.join("&");
    return url.toString();
  }
  if (cfg.strip) {
    // 1) Het adres van de pagina zelf: vervangen in de geschiedenis (geen herladen, geen flits).
    const own = clean(location.href);
    if (own) try { history.replaceState(history.state, "", own); } catch (_) {}
    // 2) Links: net vóór een klik (pointerdown) de link opschonen. `true` = vóór de site zelf.
    const scrub = e => {
      const a = e.composedPath?.().find(n => n.nodeType === 1 && n.matches("a[href]"));   // V34.2: ook in een web component
      if (!a || typeof a.href !== "string") return;
      const cleaned = clean(a.href);
      if (cleaned) a.href = cleaned;
    };
    window.addEventListener("pointerdown", scrub, true);
    window.addEventListener("auxclick", scrub, true);      // middelklik
    window.addEventListener("contextmenu", scrub, true);   // rechtsklik → "Kopieer link" is dan ook schoon
  }

  // ── Volg-scripts tegenhouden ───────────────────────────────────────────────────────
  if (cfg.trackers) {
    // Domeinen die alleen dienen voor tracking/analytics/advertentiepixels (geen inhoud!).
    const blocked = /(^|\.)(google-analytics\.com|googletagmanager\.com|doubleclick\.net|facebook\.net|connect\.facebook\.net|hotjar\.com|clarity\.ms|scorecardresearch\.com|quantserve\.com|criteo\.(com|net)|taboola\.com|outbrain\.com|adnxs\.com|amazon-adsystem\.com|bat\.bing\.com|analytics\.tiktok\.com|snap\.licdn\.com|px\.ads\.linkedin\.com|mixpanel\.com|segment\.(io|com)|fullstory\.com|mouseflow\.com|newrelic\.com|nr-data\.net|chartbeat\.(com|net)|parsely\.com)$/i;
    // V34.2: bezoek je de site van zo'n bedrijf zelf (hotjar.com, segment.com), dan zijn dat gewoon de scripts van die site.
    const own = domain => location.hostname === domain || location.hostname.endsWith("." + domain);
    // V34.2: van hetzelfde adres als de Facebook-pixel komt ook "Inloggen met Facebook" (sdk.js). Die hoort te werken.
    const login = url => url.hostname === "connect.facebook.net" && /^\/[a-z]{2}_[A-Z]{2}\/(sdk|all)\b/.test(url.pathname);
    const isBlocked = src => { try { const url = new URL(src, location.href); const hit = blocked.exec(url.hostname); return Boolean(hit) && !own(hit[2]) && !login(url); } catch (_) { return false; } };
    // Scripts en pixel-plaatjes die de pagina toevoegt, onderscheppen we vóór ze laden.
    // V34.1: op Node, waar deze functies horen. Ze stonden op Element, en dan ziet de pagina de eigen versie van de site niet
    // meer: YouTube vulde daardoor bijvoorbeeld de video's op een hashtag-pagina nooit in.
    const originalAppend = Node.prototype.appendChild;
    const originalInsert = Node.prototype.insertBefore;
    const guard = node => (node?.tagName === "SCRIPT" || node?.tagName === "IMG" || node?.tagName === "IFRAME") && node.src && isBlocked(node.src);
    // V34.2: sommige sites wachten tot zo'n script klaar is ("onload" of "onerror") voor ze verdergaan. Er kwam nooit iets
    // en de pagina bleef hangen. Nu krijgt hij hetzelfde bericht als bij een script dat niet geladen kan worden.
    const refuse = node => { if (node.tagName === "SCRIPT") setTimeout(() => node.dispatchEvent(new Event("error")), 0); return node; };
    Node.prototype.appendChild = function (node) { return guard(node) ? refuse(node) : originalAppend.call(this, node); };
    Node.prototype.insertBefore = function (node, ref) { return guard(node) ? refuse(node) : originalInsert.call(this, node, ref); };
    // "Beacons" (stille meldingen bij het verlaten van een pagina) naar trackers: negeren.
    const originalBeacon = navigator.sendBeacon?.bind(navigator);
    if (originalBeacon) navigator.sendBeacon = (url, data) => isBlocked(url) ? true : originalBeacon(url, data);
  }
})();
