// V34: na liggend volledig scherm past de video weer in zijn speler (iPhone).
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const { JSDOM } = require('jsdom');
const source = fs.readFileSync(path.join(__dirname, '../JoeToep/Resources/playbackControls.js'), 'utf8');
const wait = ms => new Promise(r => setTimeout(r, ms));
async function run({ start, fixedByResize = false, iphone = true }) {
  const dom = new JSDOM('<!doctype html><head></head><body><div class="html5-video-player"><video class="html5-main-video"></video></div></body>', {
    url: 'https://m.youtube.com/watch?v=x', runScripts: 'outside-only', pretendToBeVisual: true });
  Object.defineProperty(dom.window.navigator, 'userAgent', { value: iphone ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)' : 'Mozilla/5.0 (Macintosh)' });
  const w = dom.window, v = w.document.querySelector('video'), box = w.document.querySelector('.html5-video-player');
  w.webkit = { messageHandlers: new Proxy({}, { get: () => ({ postMessage() {} }) }) };
  const rect = (x, y, width, height) => ({ left: x, top: y, width, height, right: x + width, bottom: y + height });
  let base = start, resizes = 0;
  box.getBoundingClientRect = () => rect(0, 100, 400, 225);
  v.getBoundingClientRect = () => {
    const s = v.style, own = s.width && s.left;
    return own ? rect(parseFloat(s.left), 100 + parseFloat(s.top), parseFloat(s.width), parseFloat(s.height)) : rect(...base);
  };
  Object.defineProperty(v, 'videoWidth', { value: 640 }); Object.defineProperty(v, 'videoHeight', { value: 480 });
  w.JoeToepMedia = {};   // het script start alleen naast de mediabrug
  w.eval(source);
  w.addEventListener('resize', () => { resizes++; if (fixedByResize) base = [50, 100, 300, 225]; });
  w.document.dispatchEvent(new w.Event('fullscreenchange'));
  await wait(3200);
  return { resizes, rect: v.getBoundingClientRect(), styled: Boolean(v.style.width) };
}
(async () => {
  const wide = [94, 100, 560, 420];   // de liggende maat, zoals gezien op de iPhone
  const [self, youtube, good, mac] = await Promise.all([
    run({ start: wide }), run({ start: wide, fixedByResize: true }), run({ start: [50, 100, 300, 225] }), run({ start: wide, iphone: false })]);
  assert.deepEqual([self.rect.left, self.rect.top, self.rect.width, self.rect.height], [50, 100, 300, 225], 'zelf ingepast als YouTube niets doet');
  assert.equal(youtube.resizes, 1, 'één keer opnieuw laten meten is genoeg'); assert.equal(youtube.styled, false, 'YouTube deed het zelf');
  assert.equal(good.resizes, 0, 'klopt het al, dan gebeurt er niets'); assert.equal(good.styled, false);
  assert.equal(mac.resizes, 0, 'alleen op de iPhone');
  console.log('PASS V34 video fits its player after fullscreen');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
