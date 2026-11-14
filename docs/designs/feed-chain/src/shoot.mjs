// Drives a headless browser over the prototypes on disk: real pointer and wheel input, then a picture.
// node shoot.mjs <scenario-file.mjs>
import {spawn} from 'node:child_process';
import {writeFileSync, mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, dirname, resolve} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';

const here = dirname(fileURLToPath(import.meta.url)), root = resolve(here, '..');
const port = 9300 + Math.floor(Math.random() * 400), profile = mkdtempSync(join(tmpdir(), 'fc-shoot-'));
const chrome = spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  ['--headless=new', `--remote-debugging-port=${port}`, `--user-data-dir=${profile}`, '--no-first-run', '--hide-scrollbars', '--disable-extensions', 'about:blank'], {stdio: 'ignore'});
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function ready() { for (let i = 0; i < 80; i++) { try { return await (await fetch(`http://127.0.0.1:${port}/json/version`)).json(); } catch { await sleep(100); } } throw new Error('browser did not start'); }

async function open(file, o = {}) {
  const t = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, {method: 'PUT'})).json();
  const ws = new WebSocket(t.webSocketDebuggerUrl); await new Promise(r => ws.onopen = r);
  let id = 0; const wait = new Map(), errors = [];
  ws.onmessage = m => { const d = JSON.parse(m.data);
    if (d.id && wait.has(d.id)) { wait.get(d.id)(d); wait.delete(d.id); }
    if (d.method === 'Runtime.exceptionThrown') errors.push(d.params.exceptionDetails.exception?.description || d.params.exceptionDetails.text);
    if (d.method === 'Runtime.consoleAPICalled' && d.params.type === 'error') errors.push(d.params.args.map(a => a.value || a.description).join(' '));
    if (d.method === 'Network.requestWillBeSent' && !d.params.request.url.startsWith('file:') && !d.params.request.url.startsWith('data:') && !d.params.request.url.startsWith('about:')) errors.push('network request: ' + d.params.request.url); };
  const send = (method, params = {}) => new Promise((res, rej) => { const i = ++id; wait.set(i, d => d.error ? rej(new Error(method + ': ' + d.error.message)) : res(d.result)); ws.send(JSON.stringify({id: i, method, params})); });
  const w = o.w || 1280, h = o.h || 860, mobile = !!o.phone;
  await send('Runtime.enable'); await send('Page.enable'); await send('Network.enable');
  await send('Emulation.setDeviceMetricsOverride', {width: w, height: h, deviceScaleFactor: 2, mobile});
  if (mobile) await send('Emulation.setTouchEmulationEnabled', {enabled: true});
  await send('Emulation.setEmulatedMedia', {features: [{name: 'prefers-color-scheme', value: o.dark ? 'dark' : 'light'}, {name: 'prefers-reduced-motion', value: o.reduced ? 'reduce' : 'no-preference'}]});
  await send('Page.navigate', {url: pathToFileURL(join(root, file)).href});
  await sleep(o.settle || 1500);
  const ev = async js => { const r = await send('Runtime.evaluate', {expression: js, returnByValue: true, awaitPromise: true}); if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text); return r.result.value; };
  const at = async sel => { const p = await ev(`(() => { const e = document.querySelector(${JSON.stringify(sel)}); if (!e) return null; const r = e.getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; })()`); if (!p) throw new Error('nothing matches ' + sel); return p; };
  const pt = async p => typeof p === 'string' ? at(p) : p;
  const mouse = (type, [x, y], extra = {}) => send('Input.dispatchMouseEvent', {type, x, y, button: 'left', buttons: type === 'mouseReleased' ? 0 : 1, clickCount: 1, ...extra});
  const touch = (type, pts) => send('Input.dispatchTouchEvent', {type, touchPoints: pts.map(([x, y], i) => ({x, y, id: i}))});
  const page = {
    errors, ev, at, sleep,
    async click(p, ms = 350) { p = await pt(p); if (mobile) { await touch('touchStart', [p]); await touch('touchEnd', []); } else { await mouse('mouseMoved', p, {buttons: 0}); await mouse('mousePressed', p); await mouse('mouseReleased', p); } await sleep(ms); },
    async hover(p, ms = 200) { await mouse('mouseMoved', await pt(p), {buttons: 0}); await sleep(ms); },
    /* press at a, move to b in steps; hold: stop before letting go, so a picture can be taken mid-way */
    async drag(a, b, o = {}) { a = await pt(a); b = await pt(b); const n = o.steps || 12;
      if (mobile) { await touch('touchStart', [a]); for (let i = 1; i <= n; i++) { await touch('touchMove', [[a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n]]); await sleep(12); } if (!o.hold) await touch('touchEnd', []); }
      else { await mouse('mouseMoved', a, {buttons: 0}); await mouse('mousePressed', a); for (let i = 1; i <= n; i++) { await mouse('mouseMoved', [a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n]); await sleep(12); } if (!o.hold) await mouse('mouseReleased', b); }
      await sleep(o.ms ?? 400); },
    /* pan the canvas by dragging empty ground until the thing is where asked; grip is a point on the stage that holds nothing */
    async bring(sel, where = [null, 0.5], grip = [10, h * .5]) { for (let i = 0; i < 10; i++) { const [x, y] = await at(sel), cl = v => Math.max(-300, Math.min(300, v));
      const dx = where[0] == null ? 0 : cl(w * where[0] - x), dy = where[1] == null ? 0 : cl(h * where[1] - y);
      if (Math.abs(dx) < 8 && Math.abs(dy) < 8) break;
      const from = [grip[0] + (dx < 0 ? -dx : 0), grip[1] + (dy < 0 ? 150 : -150)]; await page.drag(from, [from[0] + dx, from[1] + dy], {ms: 60, steps: 6}); } await sleep(200); },
    async drop(b) { await mouse('mouseReleased', await pt(b)); await sleep(400); },
    async pinch(c, d0, d1) { const n = 10; await touch('touchStart', [[c[0] - d0, c[1]], [c[0] + d0, c[1]]]); for (let i = 1; i <= n; i++) { const d = d0 + (d1 - d0) * i / n; await touch('touchMove', [[c[0] - d, c[1]], [c[0] + d, c[1]]]); await sleep(12); } await touch('touchEnd', []); await sleep(300); },
    async wheel(p, dy, ms = 300) { p = await pt(p); await send('Input.dispatchMouseEvent', {type: 'mouseWheel', x: p[0], y: p[1], deltaX: 0, deltaY: dy}); await sleep(ms); },
    async key(k) { await send('Input.dispatchKeyEvent', {type: 'keyDown', key: k}); await send('Input.dispatchKeyEvent', {type: 'keyUp', key: k}); await sleep(150); },
    async type(text) { await send('Input.insertText', {text}); await sleep(100); },
    async shot(name) { const r = await send('Page.captureScreenshot', {format: 'png'}); writeFileSync(join(root, 'shots', name + '.png'), Buffer.from(r.data, 'base64')); console.log('shot', name); },
    /* true if the page can be scrolled sideways, which a phone must never allow */
    sideways: () => ev('document.documentElement.scrollWidth > innerWidth + 1 || [...document.querySelectorAll(".view")].some(v => !v.hidden && v.scrollWidth > v.clientWidth + 1)'),
    async close() { await fetch(`http://127.0.0.1:${port}/json/close/${t.id}`); ws.close(); }
  };
  return page;
}

let failed = false;
const check = (ok, what) => { console.log((ok ? 'ok   ' : 'FAIL ') + what); if (!ok) failed = true; };
try {
  await ready();
  const {default: run} = await import(pathToFileURL(resolve(process.argv[2])).href);
  await run({open, check, sleep});
} catch (e) { console.error(e); failed = true; }
finally { chrome.kill(); await sleep(300); rmSync(profile, {recursive: true, force: true}); console.log('browser stopped, pid', chrome.pid); }
process.exit(failed ? 1 : 0);
