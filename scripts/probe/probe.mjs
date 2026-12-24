// Checks that browsers and simulators keep working while `letitcook` is locked.
//   node probe.mjs <out-dir> [--dry] [--seconds 45] [--targets chrome,ios,android]
// --dry runs the same checks with no lock, for a baseline.
import { spawn, execFile } from 'node:child_process';
import { createServer } from 'node:http';
import { readFileSync, writeFileSync, mkdirSync, existsSync, rmSync } from 'node:fs';
import { promisify } from 'node:util';
import { homedir } from 'node:os';
const sh = promisify(execFile), sleep = ms => new Promise(r => setTimeout(r, ms));
const out = process.argv[2], opt = (n, d) => { const i = process.argv.indexOf(n); return i < 0 ? d : process.argv[i + 1]; };
const dry = process.argv.includes('--dry'), seconds = +opt('--seconds', 45), targets = opt('--targets', 'chrome,ios,android').split(',');
const root = new URL('../..', import.meta.url).pathname, app = `${root}.build/out/Products/Debug/LetItCook.app`;
const adb = `${homedir()}/Library/Android/sdk/platform-tools/adb`, emulator = `${homedir()}/Library/Android/sdk/emulator/emulator`;
mkdirSync(out, { recursive: true });
const t0 = Date.now(), say = m => console.log(`${((Date.now() - t0) / 1000).toFixed(1)}s ${m}`), cleanup = [], beacons = {};

const page = readFileSync(new URL('page.html', import.meta.url));
const server = createServer((q, r) => {
  if (q.method !== 'POST') return r.setHeader('content-type', 'text/html'), r.end(page);
  let b = ''; q.on('data', d => b += d).on('end', () => { const s = JSON.parse(b); (beacons[s.id] ??= []).push({ ...s, t: Date.now() }); r.end(); });
});
await new Promise(r => server.listen(0, '127.0.0.1', r));
const port = server.address().port, url = id => `http://127.0.0.1:${port}/?id=${id}`;
const waitFor = async (id, s) => { for (let i = 0; i < s * 4; i++) { if (beacons[id]?.length > 1) return true; await sleep(250); } return false; };

// Xcode 27 replaced the Simulator app with DeviceHub.
const showSimulator = () => sh('open', ['-g', '-b', 'com.apple.iphonesimulator']).catch(() => sh('open', ['-g', '-b', 'com.apple.dt.Devices'])).catch(() => say('ios: no simulator window, testing without one'));
let cdp, chromePid;
const win = async (...x) => (await sh(`${out}/window`, x.map(String))).stdout.trim();
const buttonAt = () => evalJs(`(()=>{const r=b.getBoundingClientRect();return{x:r.x+r.width/2,y:r.y+r.height/2,sx:screenX+(outerWidth-innerWidth)/2+r.x+r.width/2,sy:screenY+outerHeight-innerHeight+r.y+r.height/2}})()`);
const chromeInFront = async () => { const p = await buttonAt(); return +await win('top', p.sx, p.sy) === chromePid; };
const start = {
  async chrome() {
    const dir = `${out}/chrome-profile`; rmSync(dir, { recursive: true, force: true });
    const p = spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', ['--remote-debugging-port=0', `--user-data-dir=${dir}`, '--no-first-run', '--no-default-browser-check', '--window-position=40,60', '--window-size=700,640', url('chrome')], { stdio: 'ignore' });
    cleanup.push(() => p.kill()); chromePid = p.pid;
    for (let i = 0; i < 60 && !existsSync(`${dir}/DevToolsActivePort`); i++) await sleep(250);
    const dp = readFileSync(`${dir}/DevToolsActivePort`, 'utf8').split('\n')[0];
    if (!await waitFor('chrome', 15)) return false;
    const tab = (await (await fetch(`http://127.0.0.1:${dp}/json`)).json()).find(t => t.type === 'page' && t.url.includes('id=chrome'));
    const ws = new WebSocket(tab.webSocketDebuggerUrl), pending = {}; let n = 0;
    await new Promise(r => ws.onopen = r);
    ws.onmessage = m => { const d = JSON.parse(m.data); pending[d.id]?.(d.result ?? d.error); };
    cdp = (method, params = {}) => Promise.race([new Promise(r => { pending[++n] = r; ws.send(JSON.stringify({ id: n, method, params })); }), sleep(5000).then(() => ({ timeout: true }))]);
    return true;
  },
  async ios() {
    const { stdout } = await sh('xcrun', ['simctl', 'list', 'devices', 'available', '-j']);
    const d = Object.values(JSON.parse(stdout).devices).flat().find(d => d.name === 'iPhone 17e') ?? Object.values(JSON.parse(stdout).devices).flat()[0];
    start.udid = d.udid;
    if (d.state !== 'Booted') { await sh('xcrun', ['simctl', 'boot', d.udid]); cleanup.push(() => sh('xcrun', ['simctl', 'shutdown', d.udid])); }
    await sh('xcrun', ['simctl', 'bootstatus', d.udid]); await showSimulator();
    await sh('xcrun', ['simctl', 'openurl', d.udid, url('ios')]); return waitFor('ios', 25);
  },
  async android() {
    const serial = opt('--serial', 'emulator-5584');
    const a = (...x) => sh(adb, ['-s', serial, ...x], { encoding: 'buffer', maxBuffer: 3e7 }); start.a = a;
    const up = async () => { try { return String((await a('shell', 'getprop', 'sys.boot_completed')).stdout).trim() === '1'; } catch { return false; } };
    if (!await up()) {
      const p = spawn(emulator, ['-avd', opt('--avd', 'Pixel_5'), '-no-snapshot-save', '-no-audio', '-port', serial.split('-')[1]], { stdio: 'ignore' });
      cleanup.push(() => sh(adb, ['-s', serial, 'emu', 'kill']).catch(() => p.kill()));
    }
    // It reports "booted" early, then drops the connection for a moment. Wait for four good answers in a row.
    for (let i = 0, good = 0; i < 90 && good < 4; i++) { good = await up() ? good + 1 : 0; await sleep(700); }
    await a('reverse', `tcp:${port}`, `tcp:${port}`);
    // Skip Chrome's welcome screen for this run only.
    await a('shell', 'echo "chrome --disable-fre --no-first-run" > /data/local/tmp/chrome-command-line; am set-debug-app com.android.chrome; am force-stop com.android.chrome');
    cleanup.unshift(() => a('shell', 'rm -f /data/local/tmp/chrome-command-line; am clear-debug-app'));
    await a('shell', 'am', 'start', '-a', 'android.intent.action.VIEW', '-d', `'${url('android')}'`); if (!await waitFor('android', 25)) return false;
    const tap = async () => { await a('shell', 'input', 'tap', '300', '500'); await sleep(1500); return beacons.android.at(-1).clicks > 0; };
    if (!await tap()) { await a('shell', 'input', 'keyevent', 'BACK'); await sleep(800); await tap(); } // Closes Chrome's one-time pop-up.
    return true;
  },
};
await sh('swiftc', ['-O', new URL('window.swift', import.meta.url).pathname, '-o', `${out}/window`]);
const ready = Object.fromEntries(await Promise.all(targets.map(async t => { const ok = await start[t]().catch(e => (say(`${t}: ${e.message.slice(0, 160)}`), false)); say(`${t} ${ok ? 'ready' : 'NOT READY'}`); return [t, ok]; })));

const evalJs = async e => (await cdp('Runtime.evaluate', { expression: e, returnByValue: true }))?.result?.value;
async function bringForward() {
  for (let i = 0; i < 12; i++) { if (await chromeInFront()) return true; await cdp('Page.bringToFront'); await win('front', chromePid); await sleep(300); }
  return chromeInFront();
}
if (ready.chrome && !await bringForward()) { say('ABORT: the test browser is covered by another window; not locking'); await finish(3); }
const phases = [], log = `${out}/lock.jsonl`; rmSync(log, { force: true });
const lockLog = () => existsSync(log) ? readFileSync(log, 'utf8').trim().split('\n').filter(Boolean).map(l => JSON.parse(l)) : [];
await phase('before', Date.now(), Math.min(16, seconds / (dry ? 1 : 3)));
if (!dry) {
  if (ready.chrome && !await bringForward()) { say('ABORT: test browser is covered; not locking'); await finish(3); }
  await sh('open', ['-n', '-g', '-a', app, '--args', '__probe', '--seconds', String(seconds), '--log', log]);
  for (let i = 0; i < 40 && !lockLog().length; i++) await sleep(100);
  const first = lockLog()[0]; if (first?.event !== 'phase') { say(`LOCK DID NOT START: ${JSON.stringify(first)}`); await finish(2); }
}
const lockStart = dry ? 0 : lockLog()[0].t * 1000;
if (!dry) for (const [i, name] of ['nocover', 'seethrough', 'solid'].entries()) await phase(name, lockStart + i * seconds / 3 * 1000, seconds / 3);
async function phase(name, from, length) {
  await sleep(Math.max(0, from + 2000 - Date.now()));
  const r = { name, from: from + 1500, to: from + length * 1000 - 300 }, jobs = [];
  if (ready.chrome) jobs.push((async () => {
    const before = await evalJs('({...s})'), box = await buttonAt();
    const t = Date.now(), shot = await cdp('Page.captureScreenshot', { format: 'png' }); r.browserShotMs = shot.data ? Date.now() - t : 'FAILED';
    if (shot.data) writeFileSync(`${out}/${name}-chrome.png`, Buffer.from(shot.data, 'base64'));
    for (const type of ['mousePressed', 'mouseReleased']) await cdp('Input.dispatchMouseEvent', { type, x: box.x, y: box.y, button: 'left', clickCount: 1 });
    await sleep(300); const mid = await evalJs('({...s})'); r.browserClick = mid.clicks - before.clicks; r.chromeVisible = mid.vis;
    if (await chromeInFront()) {
      await sh('open', ['-n', '-g', '-a', app, '--args', '__post', '--x', String(box.sx), '--y', String(box.sy), '--text', 'ok']); await sleep(2500);
      const end = await evalJs('({...s})'); r.agentClick = end.clicks - mid.clicks; r.agentTyped = end.typed.slice(before.typed.length);
    } else r.agentClick = 'skipped: covered';
  })());
  if (ready.ios) jobs.push(sh('xcrun', ['simctl', 'io', start.udid, 'screenshot', `${out}/${name}-ios.png`]).then(() => r.iosShot = 'ok', () => r.iosShot = 'FAILED'));
  if (ready.android) jobs.push((async () => { const n = beacons.android.at(-1).clicks; writeFileSync(`${out}/${name}-android.png`, (await start.a('exec-out', 'screencap', '-p')).stdout); await start.a('shell', 'input', 'tap', '300', '500'); await sleep(2500); r.androidTap = beacons.android.at(-1).clicks - n; })().catch(e => r.androidTap = 'FAILED'));
  jobs.push(sh('screencapture', ['-x', `${out}/${name}-screen.png`]).then(() => r.screenShot = 'ok', () => r.screenShot = 'no permission'));
  await Promise.all(jobs);
  // Last phase: a password field makes macOS hide typing from input filters. Does real typing leak, and can we tell?
  if (ready.chrome && (dry || name === 'solid')) {
    await evalJs("p.value='';p.focus()"); const keys = () => lockLog().filter(l => l.event === 'tick').at(-1) ?? {}, a = keys();
    await sleep(5000); const z = keys(); r.secureInput = z.secure; r.leakedKeys = await evalJs('p.value.length'); r.keysMacCounted = z.hidKeys - a.hidKeys; r.keysFilterSaw = z.keysSeen - a.keysSeen;
  }
  await sleep(Math.max(0, Math.min(r.to, Date.now() + 8000) - Date.now())); r.to = Math.min(r.to, Date.now());
  for (const t of targets) { const b = (beacons[t] ?? []).filter(x => x.t >= r.from && x.t <= r.to); r[`${t}Fps`] = b.length > 1 ? Math.round((b.at(-1).raf - b[0].raf) / ((b.at(-1).t - b[0].t) / 1000)) : 'NONE'; }
  phases.push(r); say(name + ' done');
}
if (!dry) for (let i = 0; i < 80 && !lockLog().some(l => l.event === 'done'); i++) await sleep(100);
console.table(Object.fromEntries(phases.map(({ name, from, to, ...x }) => [name, x])));
if (!dry) console.log(JSON.stringify(lockLog().filter(l => l.event !== 'tick'), null, 1));
await finish(0);
async function finish(code) { for (const f of cleanup) await Promise.resolve(f()).catch(() => {}); server.close(); process.exit(code); }
