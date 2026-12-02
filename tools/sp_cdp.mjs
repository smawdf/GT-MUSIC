// Minimal CDP driver for SPlayer-Next (Electron). Usage:
//   node sp_cdp.mjs shot <out.png>
//   node sp_cdp.mjs click <x> <y>
//   node sp_cdp.mjs dblclick <x> <y>
//   node sp_cdp.mjs type <text>
//   node sp_cdp.mjs key <key> [code] [windowsVirtualKeyCode]
//   node sp_cdp.mjs eval <expr>
import fs from 'node:fs';

const [cmd, ...args] = process.argv.slice(2);
const port = process.env.CDP_PORT || '9222';
const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
const page = list.find(t => t.type === 'page' && !t.url.startsWith('devtools'));
if (!page) { console.error('no page target'); process.exit(1); }
const ws = new WebSocket(page.webSocketDebuggerUrl);
let id = 0;
const pending = new Map();
const send = (method, params = {}) => new Promise((res, rej) => {
  const mid = ++id;
  pending.set(mid, { res, rej });
  ws.send(JSON.stringify({ id: mid, method, params }));
});
await new Promise(r => ws.addEventListener('open', r, { once: true }));
ws.addEventListener('message', ev => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) {
    const { res, rej } = pending.get(m.id);
    pending.delete(m.id);
    m.error ? rej(new Error(JSON.stringify(m.error))) : res(m.result);
  }
});

const sleep = ms => new Promise(r => setTimeout(r, ms));

if (cmd === 'shot') {
  const r = await send('Page.captureScreenshot', { format: 'png' });
  fs.writeFileSync(args[0], Buffer.from(r.data, 'base64'));
  console.log('saved', args[0]);
} else if (cmd === 'click' || cmd === 'dblclick') {
  const x = Number(args[0]), y = Number(args[1]);
  const clickCount = cmd === 'dblclick' ? 2 : 1;
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  for (let i = 1; i <= clickCount; i++) {
    await send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: 'left', clickCount: i, buttons: 1 });
    await sleep(40);
    await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: 'left', clickCount: i, buttons: 0 });
    await sleep(60);
  }
  console.log('clicked', x, y);
} else if (cmd === 'type') {
  await send('Input.insertText', { text: args[0] });
  console.log('typed');
} else if (cmd === 'key') {
  const key = args[0];
  const code = args[1] || key;
  const vk = Number(args[2] || 0);
  await send('Input.dispatchKeyEvent', { type: 'keyDown', key, code, windowsVirtualKeyCode: vk });
  await sleep(30);
  await send('Input.dispatchKeyEvent', { type: 'keyUp', key, code, windowsVirtualKeyCode: vk });
  console.log('key', key);
} else if (cmd === 'jsfile') {
  const expr = fs.readFileSync(args[0], 'utf8');
  const r = await send('Runtime.evaluate', { expression: expr, returnByValue: true, awaitPromise: true });
  console.log(JSON.stringify(r.result?.value ?? r, null, 2));
} else if (cmd === 'eval') {
  const r = await send('Runtime.evaluate', { expression: args.join(' '), returnByValue: true, awaitPromise: true });
  console.log(JSON.stringify(r.result?.value ?? r, null, 2));
} else {
  console.error('unknown cmd');
}
ws.close();
process.exit(0);
