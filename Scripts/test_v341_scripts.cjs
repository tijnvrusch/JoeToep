// V34.1: telefoon-opmaak van de computerversie van YouTube (phoneLayout.js), met jsdom.
// De maten zelf zijn met echte WebKit op 390 en 402 punten nagemeten; hier wordt bewaakt dat elke regel leesbaar CSS is,
// de juiste elementen raakt en sterker is dan de regel van YouTube die hij moet verslaan.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { JSDOM } = require('jsdom');
const read = name => readFileSync(join(__dirname, '..', 'JoeToep/Resources', name), 'utf8');
const tests = [];
const test = (name, body) => tests.push([name, body]);

function page(body, url = 'https://www.youtube.com/results?search_query=otter') {
  const dom = new JSDOM(`<!doctype html><html><head></head><body>${body}</body></html>`, { url, runScripts: 'outside-only' });
  const w = dom.window;
  w.eval('window.JOETOEP_MOBILE = true; window.JOETOEP_IPAD = false;');
  w.eval(read('phoneLayout.js'));
  return w;
}
/// Alle regels, plat: [voorwaarde, selector, eigenschappen].
function rules(w) {
  const out = [];
  const walk = (list, media) => { for (const r of list) { if (r.cssRules && r.media) walk(r.cssRules, r.media.mediaText); else if (r.selectorText) out.push([media, r.selectorText, r.style]); } };
  walk(w.document.getElementById('joetoep-phone-layout').sheet.cssRules, '');
  return out;
}
/// Waarde die een element krijgt, van de laatste regel die past (alles is !important; specificiteit wordt apart getest).
function value(w, el, prop, media) {
  let v = '';
  for (const [m, sel, style] of rules(w)) if ((m === '' || m.replace(/\s/g, '') === media) && el.matches(sel) && style.getPropertyValue(prop)) v = style.getPropertyValue(prop);
  return v;
}
/// Grove specificiteit van één selector: [id's, klassen/attributen, elementen]. :is() telt als zijn zwaarste deel, :not() ook.
function weight(sel) {
  const s = sel.replace(/:(is|not)\(([^()]*)\)/g, (_, __, inner) => inner.split(',')[0]);
  return [(s.match(/#[\w-]+/g) || []).length, (s.match(/\.[\w-]+|\[[^\]]+\]/g) || []).length, (s.replace(/\[[^\]]+\]/g, '').match(/(^|[\s>+~])[a-z][\w-]*/g) || []).length];
}
const heavier = (a, b) => { for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return a[i] > b[i]; return false; };

test('every rule parses: braces balanced and no rule lost', () => {
  const w = page('');
  const css = w.document.getElementById('joetoep-phone-layout').textContent;
  assert.equal(css.split('{').length, css.split('}').length);
  const media = new Set(rules(w).map(r => r[0].replace(/\s/g, '')));
  for (const m of ['', '(max-width:760px)', '(max-width:701px)', '(max-width:600px)', '(min-width:601px)']) assert.ok(media.has(m), 'missing ' + m);
  // Elke regel moet door de lezer zijn gekomen (een tikfout laat er stilletjes één vallen).
  const written = (css.replace(/@media[^{]+\{/g, '').match(/\{/g) || []).length;
  assert.equal(rules(w).length, written);
  w.close();
});
test('Shorts sit two next to each other, in the old and the new YouTube markup; a video keeps the full width', () => {
  const w = page(`<ytd-app><ytd-rich-grid-renderer><div id="contents" class="ytd-rich-grid-renderer">
    <ytd-rich-item-renderer id="video" class="ytdRichItemRendererHost"></ytd-rich-item-renderer>
    <ytd-rich-item-renderer id="nieuw" class="ytdRichItemRendererHost ytdRichItemRendererIsSlimMedia"></ytd-rich-item-renderer>
    <ytd-rich-item-renderer id="oud" is-slim-media></ytd-rich-item-renderer></div></ytd-rich-grid-renderer></ytd-app>`);
  const at = id => w.document.getElementById(id);
  assert.equal(value(w, at('video'), 'width', ''), '100%');
  for (const id of ['nieuw', 'oud']) assert.equal(value(w, at(id), 'width', ''), 'calc(50% - 6px)', id);
  assert.equal(value(w, at('video'), 'width', '(min-width:601px)'), 'calc(50% - 6px)', 'liggend: twee video’s');
  assert.equal(value(w, at('nieuw'), 'width', '(min-width:601px)'), 'calc(25% - 9px)', 'liggend: vier Shorts');
  w.close();
});
test('search result: picture over the full width, title and channel below, no description', () => {
  const w = page(`<ytd-app><ytd-search><ytd-video-renderer><div id="dismissible" class="ytd-video-renderer">
    <ytd-thumbnail class="ytd-video-renderer"></ytd-thumbnail><div class="text-wrapper ytd-video-renderer"><a id="video-title" class="ytd-video-renderer"></a>
    <div id="channel-info" class="ytd-video-renderer"><a id="channel-thumbnail" class="ytd-video-renderer"></a></div>
    <div class="metadata-snippet-container ytd-video-renderer"></div></div></div></ytd-video-renderer></ytd-search></ytd-app>`);
  const q = s => w.document.querySelector(s), m = '(max-width:600px)';
  assert.equal(value(w, q('#dismissible'), 'flex-direction', m), 'column');
  assert.equal(value(w, q('ytd-thumbnail'), 'width', m), '100%');
  assert.match(value(w, q('ytd-thumbnail'), 'min-width', m), /^0(px)?$/);
  assert.equal(value(w, q('#channel-thumbnail'), 'position', m), 'absolute');
  assert.equal(value(w, q('.metadata-snippet-container'), 'display', m), 'none');
  w.close();
});
test('a list row keeps a small picture, but a video inside a community post is full width', () => {
  const video = '<ytd-video-renderer><div id="dismissible" class="ytd-video-renderer"><ytd-thumbnail class="ytd-video-renderer"></ytd-thumbnail></div></ytd-video-renderer>';
  const w = page(`<ytd-app><ytd-browse><section id="lijst">${video}</section><ytd-backstage-post-renderer>${video}</ytd-backstage-post-renderer></ytd-browse></ytd-app>`);
  const m = '(max-width:600px)';
  assert.equal(value(w, w.document.querySelector('#lijst ytd-thumbnail'), 'width', m), '44%');
  assert.equal(value(w, w.document.querySelector('ytd-backstage-post-renderer ytd-thumbnail'), 'width', m), '100%');
  w.close();
});
test('our rules are stronger than the YouTube rules they replace', () => {
  const w = page('');
  const all = rules(w).flatMap(([, sel, style]) => sel.split(/,(?![^(]*\))/).map(s => [s.trim(), style]));
  const strongest = (part, prop) => all.filter(([s, st]) => s.endsWith(part) && st.getPropertyValue(prop) && st.getPropertyPriority(prop) === 'important').map(([s]) => weight(s)).reduce((a, b) => heavier(b, a) ? b : a, [0, 0, 0]);
  // YouTube: ".grid.ytd-browse .grid-1-columns.ytd-two-column-browse-results-renderer{width:…!important}" en vergelijkbare.
  assert.ok(heavier(strongest('ytd-two-column-browse-results-renderer.ytd-browse[class]', 'width'), [0, 2, 1]), 'kanaalkolom');
  assert.ok(heavier(strongest('ytd-thumbnail.ytd-video-renderer', 'width'), [0, 1, 1]), 'miniatuur');
  assert.ok(heavier(strongest('#bottom-row.ytd-watch-metadata', 'margin-right'), [1, 1, 0]), 'beschrijving');
  w.close();
});
test('watch page: nothing wider than a 390-point screen (YouTube asks for 381 px plus margins)', () => {
  const w = page('<ytd-watch-metadata><div id="bottom-row" class="ytd-watch-metadata"><div id="description" class="item ytd-watch-metadata"></div></div></ytd-watch-metadata>', 'https://www.youtube.com/watch?v=x');
  const q = s => w.document.querySelector(s), m = '(max-width:760px)';
  assert.match(value(w, q('#description'), 'min-width', m), /^0(px)?$/);
  assert.match(value(w, q('#bottom-row'), 'margin-right', m), /^0(px)?$/);
  w.close();
});

// Het volgschild zette zijn eigen appendChild op Element; YouTube past die van Node aan (Shady DOM) en werd dus overgeslagen.
// Gevolg: hashtag-pagina's bleven leeg, want hun kaarten kregen hun inhoud nooit.
test('tracker shield keeps the site’s own appendChild/insertBefore in charge', () => {
  const dom = new JSDOM('<!doctype html><html><head></head><body><div id="a"></div></body></html>', { url: 'https://www.youtube.com/hashtag/blender', runScripts: 'outside-only' });
  const w = dom.window;
  w.eval('window.JOETOEP_PRIVACY = {gpc:true, strip:true, trackers:true};'); w.eval(read('privacyShield.js'));
  assert.equal(w.eval("Object.hasOwn(Element.prototype, 'appendChild') || Object.hasOwn(Element.prototype, 'insertBefore')"), false);
  w.eval(`window.seen = []; for (const n of ['appendChild', 'insertBefore']) { const own = Node.prototype[n]; Node.prototype[n] = function (...x) { seen.push(n); return own.apply(this, x); }; }`);
  w.eval(`const a = document.getElementById('a'); a.appendChild(document.createElement('p')); a.insertBefore(document.createElement('b'), a.firstChild);`);
  assert.deepEqual([...w.eval('seen')], ['appendChild', 'insertBefore']);
  assert.equal(w.eval(`document.getElementById('a').innerHTML`), '<b></b><p></p>');
  // Trackers blijven weg, ook via het document en een los fragment.
  w.eval(`for (const p of [document.body, document.createDocumentFragment()]) { const s = document.createElement('script'); s.src = 'https://www.google-analytics.com/a.js'; p.appendChild(s); window.kids = (window.kids || 0) + p.querySelectorAll('script').length; }`);
  assert.equal(w.eval('kids'), 0);
  w.close();
});

(async () => {
  let failed = 0;
  for (const [name, body] of tests) {
    try { await body(); console.log('PASS', name); } catch (error) { failed++; console.log('FAIL', name); console.log(error); }
  }
  console.log(failed ? `${failed} FAILED` : `PASS ${tests.length} V34.1 scenarios (jsdom)`);
  process.exit(failed ? 1 : 0);
})();
