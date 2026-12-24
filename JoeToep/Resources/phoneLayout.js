/* V23.1 — iPhone + desktop-YouTube ("Desktop site"): vanaf het EERSTE frame een telefoon-opmaak,
 * net als de mobiele YouTube-site (V34.1: ook zoekresultaten, kanalen, afspeellijsten en geschiedenis). Draait op documentStart (vóór YouTube's eigen scripts en
 * vóór de eerste opmaak), dus er is niets meer dat verspringt van twee kolommen naar één.
 * Alleen CSS + één viewport-tag: geen timers, geen polling, geen observers. */
(() => {
  "use strict";
  if (window.JOETOEP_MOBILE !== true || window.JOETOEP_IPAD === true || window.__joetoepPhoneLayout) return;
  const host = location.hostname.toLowerCase();
  if (!(host === "youtube.com" || host.endsWith(".youtube.com")) || host.startsWith("m.") || host.startsWith("music.")) return;
  window.__joetoepPhoneLayout = true;
  const root = document.documentElement;
  if (!root) return;
  // 1. Viewport = schermbreedte vanaf de eerste opmaak. (Zonder tag rekende YouTube eerst met een
  //    brede desktop-viewport: twee kolommen, en sprong pas daarna naar één.)
  if (!document.querySelector('meta[name="viewport"]')) {
    const meta = document.createElement("meta");
    meta.name = "viewport"; meta.id = "joetoep-phone-viewport";
    meta.content = "width=device-width,initial-scale=1,viewport-fit=cover";
    root.appendChild(meta);
  }
  // 2. Startpagina, abonnementen, kanalen: staand één video per rij, liggend twee. !important wint van
  //    YouTube's eigen inline-variabelen, dus ook YouTube's eerste (te brede) berekening komt nooit in beeld.
  // V34.1: Shorts staan altijd met meer naast elkaar. YouTube noemt ze nu met een class in plaats van een attribuut;
  //    daardoor viel elke Short onder de gewone regel en werd hij één reuzenbeeld. SHORT dekt oud en nieuw.
  const SHORT = ":is([is-slim-media],[is-shorts],.ytdRichItemRendererIsSlimMedia)";
  const css = [
    "html{--jt-side:12px;overscroll-behavior-x:none!important}",
    "ytd-rich-grid-renderer{--ytd-rich-grid-items-per-row:1!important;--ytd-rich-grid-posts-per-row:1!important;" +
      "--ytd-rich-grid-slim-items-per-row:2!important;--ytd-rich-grid-game-cards-per-row:2!important;" +
      "--ytd-rich-grid-mini-game-cards-per-row:2!important;--ytd-rich-grid-item-margin:12px!important;" +
      "--ytd-rich-grid-shorts-item-margin:8px!important;--ytd-rich-grid-gutter-margin:12px!important}",
    // Oudere opbouw met rijen van N video's: rijen "oplossen" zodat elke video een eigen regel krijgt.
    "ytd-rich-grid-renderer ytd-rich-grid-row,ytd-rich-grid-renderer ytd-rich-grid-row>#contents{display:contents!important}",
    "ytd-app ytd-rich-grid-renderer>#contents.ytd-rich-grid-renderer{display:flex!important;flex-wrap:wrap!important;justify-content:flex-start!important;column-gap:12px!important;" +
      "width:calc(100% - 2*var(--jt-side))!important;max-width:none!important;margin-left:var(--jt-side)!important;margin-right:var(--jt-side)!important}",
    "ytd-app ytd-rich-grid-renderer ytd-rich-item-renderer:not(" + SHORT + "){width:100%!important;max-width:none!important;min-width:0!important;margin-left:0!important;margin-right:0!important}",
    "ytd-app ytd-rich-grid-renderer ytd-rich-item-renderer" + SHORT + "{width:calc(50% - 6px)!important;max-width:none!important;min-width:0!important;margin-left:0!important;margin-right:0!important}",
    "ytd-rich-grid-renderer ytd-rich-section-renderer{width:100%!important;margin-left:0!important;margin-right:0!important;min-width:0!important}",
    "ytd-rich-shelf-renderer #contents.ytd-rich-shelf-renderer{column-gap:12px!important;margin-left:0!important;margin-right:0!important;width:100%!important}",
    // Geen horizontale overloop door minimale breedtes van de desktop-opmaak.
    "ytd-app,ytd-page-manager,ytd-browse,ytd-two-column-browse-results-renderer,ytd-rich-grid-renderer{min-width:0!important}",
    // V34.1: YouTube dwong op kanaalpagina's een smal strookje van 218 px af (".grid-1-columns", ook met !important).
    "ytd-app ytd-browse ytd-two-column-browse-results-renderer.ytd-browse[class]{max-width:100%!important;width:100%!important;padding:0!important}",
    "ytd-browse[page-subtype=channels] ytd-two-column-browse-results-renderer ytd-section-list-renderer{margin-left:var(--jt-side)!important;margin-right:var(--jt-side)!important}",
    // Kijkpagina (V22.1, nu al vanaf het eerste frame): de kolom onder de speler past op het scherm.
    "@media (max-width:760px){ytd-watch-flexy{--ytd-watch-flexy-min-player-width:0px!important;--ytd-watch-flexy-sidebar-min-width:0px!important;min-width:0!important}" +
      "ytd-watch-flexy #columns,ytd-watch-flexy #primary,ytd-watch-flexy #primary-inner,ytd-watch-flexy #below,ytd-watch-flexy #secondary,ytd-watch-metadata,ytd-watch-flexy #player-container-outer{min-width:0!important;max-width:100vw!important;box-sizing:border-box!important}" +
      "ytd-watch-flexy #primary,ytd-watch-flexy #secondary{margin-left:0!important;margin-right:0!important;padding-left:12px!important;padding-right:12px!important;width:100%!important}" +
      "ytd-watch-flexy #columns{display:block!important}" +
      // V34.1: de beschrijving was minstens 381 px en stak op een scherm van 390 px rechts buiten beeld.
      "ytd-watch-metadata .item.ytd-watch-metadata,ytd-watch-metadata #description.ytd-watch-metadata{min-width:0!important;margin-right:0!important}" +
      "ytd-watch-metadata #bottom-row.ytd-watch-metadata{margin-right:0!important}}",
    // V34.1: kop van kanaal en afspeellijst niet tegen de schermrand, de tabbalk altijd over de volle breedte.
    "@media (max-width:701px){ytd-browse .ytPageHeaderViewModelHeadline:not(.ytPageHeaderViewModelHeadlineFullWidthHero)," +
      "ytd-browse .ytPageHeaderViewModelHeadlineFullWidthHero>.ytPageHeaderViewModelHeadlineInfo," +
      "ytd-browse .ytPageHeaderViewModelContent>div>.ytPageHeaderViewModelHeadlineInfo{padding-left:var(--jt-side)!important;padding-right:var(--jt-side)!important;box-sizing:border-box!important;max-width:100vw!important}" +
      // YouTube heeft twee varianten van deze kop; één heeft zelf al 8 tot 16 px. Zo is het altijd even breed.
      "ytd-browse .ytPageHeaderViewModelHost,ytd-tabbed-page-header #page-header-container.ytd-tabbed-page-header{padding-left:0!important;padding-right:0!important}" +
      "ytd-tabbed-page-header #page-header.ytd-tabbed-page-header,ytd-tabbed-page-header tp-yt-paper-tabs.ytd-tabbed-page-header{max-width:100%!important;margin-left:0!important;margin-right:0!important}" +
      "ytd-tabbed-page-header #tabs-inner-container.ytd-tabbed-page-header{padding:0 var(--jt-side)!important;box-sizing:border-box!important}" +
      "ytd-browse ytd-grid-renderer>#items.ytd-grid-renderer{display:grid!important;grid-template-columns:repeat(2,minmax(0,1fr))!important;gap:16px 12px!important}" +
      "ytd-browse ytd-grid-renderer>#items.ytd-grid-renderer>*{width:auto!important;min-width:0!important;margin:0!important}}",
    // V34.1: zoekresultaten. YouTube houdt de miniatuur minstens 240 px breed; op een telefoon bleef er 38 px over voor
    //    de titel ("Ev… yo…"). Nu zoals in de YouTube-app: miniatuur over de volle breedte, eronder avatar en titel.
    "@media (max-width:600px){ytd-search{padding-left:var(--jt-side)!important;padding-right:var(--jt-side)!important;box-sizing:border-box!important}" +
      "ytd-search ytd-video-renderer #dismissible.ytd-video-renderer{flex-direction:column!important}" +
      "ytd-search ytd-video-renderer ytd-thumbnail.ytd-video-renderer{width:100%!important;max-width:none!important;min-width:0!important;margin:0!important;flex:none!important}" +
      "ytd-search ytd-video-renderer .text-wrapper.ytd-video-renderer{position:relative!important;flex:none!important;width:100%!important;max-width:none!important;box-sizing:border-box!important;padding:10px 0 0 48px!important}" +
      "ytd-search ytd-video-renderer #video-title.ytd-video-renderer{font-size:1.6rem!important;line-height:2.2rem!important}" +
      "ytd-search ytd-video-renderer #channel-info.ytd-video-renderer{padding:2px 0 0!important}" +
      "ytd-search ytd-video-renderer #channel-thumbnail.ytd-video-renderer{position:absolute!important;left:0!important;top:12px!important;width:36px!important;height:36px!important;padding:0!important;margin:0!important}" +
      "ytd-search ytd-video-renderer #channel-thumbnail yt-img-shadow,ytd-search ytd-video-renderer #channel-thumbnail img{width:36px!important;height:36px!important}" +
      "ytd-search ytd-video-renderer .metadata-snippet-container,ytd-search ytd-video-renderer .metadata-snippet-container-one-line{display:none!important}" +
      "ytd-search ytd-video-renderer #badges.ytd-video-renderer{margin:4px 0 0!important}" +
      "ytd-search .ytLockupViewModelHorizontal{flex-direction:column!important}" +
      "ytd-search .ytLockupViewModelHorizontal .ytLockupViewModelContentImage{width:100%!important;max-width:none!important;flex:none!important;padding:0 0 10px!important;box-sizing:border-box!important}" +
      "ytd-search .ytLockupViewModelHorizontal .ytLockupViewModelContentImage>*{width:100%!important;max-width:100%!important}" +
      "ytd-search ytd-channel-renderer #avatar-section.ytd-channel-renderer{min-width:0!important;max-width:88px!important;flex:0 0 88px!important;margin-right:12px!important}" +
      "ytd-search ytd-channel-renderer #avatar-section yt-img-shadow,ytd-search ytd-channel-renderer #avatar-section img{width:76px!important;height:76px!important}" +
      // De filterknoppen kregen 57 px; "About these results" en "Filters" zijn nu iconen (de namen blijven voor VoiceOver).
      "ytd-search-header-renderer #about-these-results .ytSpecButtonShapeNextButtonTextContent,ytd-search-header-renderer #filter-button .ytSpecButtonShapeNextButtonTextContent{position:absolute!important;width:1px!important;height:1px!important;overflow:hidden!important;clip-path:inset(50%)!important}" +
      "ytd-search-header-renderer #about-these-results .ytSpecButtonShapeNextHost,ytd-search-header-renderer #filter-button .ytSpecButtonShapeNextHost{padding:0 8px!important}" +
      "ytd-search-header-renderer .ytSpecButtonShapeNextIcon{margin:0!important}" +
      "ytd-search-header-renderer #chip-bar{flex:1 1 0!important;min-width:0!important}" +
      // Afspeellijst, geschiedenis, later bekijken: smallere miniatuur, zodat de titel past.
      "ytd-browse .ytLockupViewModelHorizontal .ytLockupViewModelContentImage{flex:0 0 44%!important;width:44%!important;max-width:180px!important;box-sizing:border-box!important}" +
      "ytd-browse .ytLockupViewModelHorizontal .ytLockupViewModelContentImage>*{width:100%!important;max-width:100%!important}" +
      "ytd-browse ytd-video-renderer ytd-thumbnail.ytd-video-renderer{flex:0 0 44%!important;width:44%!important;max-width:180px!important;min-width:0!important;margin-right:12px!important}" +
      "ytd-browse ytd-video-renderer #video-title.ytd-video-renderer{font-size:1.5rem!important;line-height:2.1rem!important}" +
      "ytd-browse ytd-video-renderer .metadata-snippet-container,ytd-browse ytd-video-renderer #description-text{display:none!important}" +
      // Kanaalberichten: een video in een bericht over de volle breedte van dat bericht.
      "ytd-backstage-post-renderer ytd-video-renderer #dismissible.ytd-video-renderer{flex-direction:column!important}" +
      "ytd-browse ytd-backstage-post-renderer ytd-video-renderer ytd-thumbnail.ytd-video-renderer{width:100%!important;max-width:none!important;flex:none!important;margin:0 0 8px!important}" +
      "ytd-backstage-post-renderer ytd-video-renderer .text-wrapper.ytd-video-renderer{width:100%!important;max-width:none!important;flex:none!important}" +
      "ytd-backstage-post-renderer #body.ytd-backstage-post-renderer{margin-right:0!important}}",
    // V34.1: liggend is er ruimte voor twee video's (één was hoger dan het scherm) en vier Shorts naast elkaar.
    "@media (min-width:601px){ytd-rich-grid-renderer{--ytd-rich-grid-items-per-row:2!important;--ytd-rich-grid-slim-items-per-row:4!important}" +
      "ytd-app ytd-rich-grid-renderer ytd-rich-item-renderer:not(" + SHORT + "){width:calc(50% - 6px)!important}" +
      "ytd-app ytd-rich-grid-renderer ytd-rich-item-renderer" + SHORT + "{width:calc(25% - 9px)!important}}"
  ].join("\n");
  const style = document.createElement("style");
  style.id = "joetoep-phone-layout";
  style.textContent = css;
  root.appendChild(style);
  // YouTube vervangt soms <head>/<body>-inhoud bij navigeren; het stijlblad hoort altijd mee te gaan.
  const keep = () => { if (!style.isConnected) (document.head || document.documentElement).appendChild(style); };
  document.addEventListener("DOMContentLoaded", keep, {once: true});
  document.addEventListener("yt-navigate-finish", keep);
})();
