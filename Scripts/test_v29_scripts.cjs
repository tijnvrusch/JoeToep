// V29: een gedempte voorvertoning in een YouTube-overzicht telt niet als afspelende video.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const { JSDOM } = require('jsdom');
const source = fs.readFileSync(path.join(__dirname, '../JoeToep/Resources/playerBridge.js'), 'utf8');
async function state(url, muted) {
  const dom = new JSDOM('<!doctype html><body><video></video></body>', { url, runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, sent = [];
  w.webkit = { messageHandlers: new Proxy({}, { get: () => ({ postMessage: m => sent.push(m) }) }) };
  const v = w.document.querySelector('video');
  let m = muted;
  for (const [k, g] of [['paused', () => false], ['ended', () => false], ['readyState', () => 4], ['muted', () => m], ['videoWidth', () => 640], ['videoHeight', () => 360]])
    Object.defineProperty(v, k, { get: g, configurable: true });
  v.getBoundingClientRect = () => ({ width: 640, height: 360, top: 0, left: 0, right: 640, bottom: 360 });
  w.eval(source);
  await new Promise(r => setTimeout(r, 60));
  v.dispatchEvent(new w.Event('playing')); await new Promise(r => setTimeout(r, 60));
  const first = sent.filter(x => x.event === 'state').at(-1);
  m = false; v.dispatchEvent(new w.Event('volumechange')); await new Promise(r => setTimeout(r, 60));
  const last = sent.filter(x => x.event === 'state').at(-1);
  return [first?.playing, last?.playing];
}
(async () => {
  assert.deepEqual(await state('https://www.youtube.com/', true), [false, true], 'preview silent, real once unmuted');
  assert.deepEqual(await state('https://m.youtube.com/results?search_query=x', true), [false, true]);
  assert.deepEqual(await state('https://www.youtube.com/watch?v=x', true), [true, true], 'a muted real video still counts');
  console.log('PASS V29 feed previews are not playback');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
