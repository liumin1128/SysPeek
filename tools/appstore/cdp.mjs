// Minimal CDP driver for Chrome. Usage: import { connect, getPage } from './cdp.mjs'
const PORT = process.env.CDP_PORT || 9222;

export async function listTargets() {
  const r = await fetch(`http://127.0.0.1:${PORT}/json/list`);
  return r.json();
}

export async function findPage(match = 'appstoreconnect') {
  const targets = await listTargets();
  const pages = targets.filter(t => t.type === 'page');
  return pages.find(t => t.url.includes(match)) || pages[0];
}

export async function newPage(url = 'about:blank') {
  const r = await fetch(`http://127.0.0.1:${PORT}/json/new?` + encodeURIComponent(url), { method: 'PUT' });
  const t = await r.json();
  return t;
}

export class Cdp {
  constructor(wsUrl) { this.wsUrl = wsUrl; this.id = 0; this.pending = new Map(); this.events = []; }

  static async connect(wsUrl) {
    const c = new Cdp(wsUrl);
    await c._open();
    return c;
  }

  static async attach(targetInfo) {
    return Cdp.connect(targetInfo.webSocketDebuggerUrl);
  }

  _open() {
    return new Promise((resolve, reject) => {
      this.ws = new WebSocket(this.wsUrl);
      this.ws.onopen = () => resolve();
      this.ws.onerror = (e) => reject(new Error('ws error ' + (e.message || '')));
      this.ws.onmessage = (ev) => {
        let msg;
        try { msg = JSON.parse(ev.data); } catch { return; }
        if (msg.id && this.pending.has(msg.id)) {
          const { resolve, reject } = this.pending.get(msg.id);
          this.pending.delete(msg.id);
          msg.error ? reject(new Error(JSON.stringify(msg.error))) : resolve(msg.result);
        } else if (msg.method) {
          if (msg.method === 'Page.javascriptDialogOpening') {
            this.send('Page.handleJavaScriptDialog', { accept: true }).catch(() => {});
          }
          this.events.push(msg);
          if (this.events.length > 500) this.events.shift();
        }
      };
    });
  }

  send(method, params = {}, timeout = 60000) {
    const id = ++this.id;
    return new Promise((resolve, reject) => {
      const t = setTimeout(() => { this.pending.delete(id); reject(new Error('CDP timeout: ' + method)); }, timeout);
      this.pending.set(id, {
        resolve: (v) => { clearTimeout(t); resolve(v); },
        reject: (e) => { clearTimeout(t); reject(e); },
      });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }

  close() { try { this.ws.close(); } catch {} }

  // evaluate an expression (awaitPromise true by default), return by value
  async eval(expression, opts = {}) {
    const res = await this.send('Runtime.evaluate', {
      expression,
      awaitPromise: opts.awaitPromise !== false,
      returnByValue: true,
      userGesture: true,
      timeout: opts.timeout || 60000,
    });
    if (res.exceptionDetails) {
      const d = res.exceptionDetails;
      throw new Error('JS error: ' + (d.exception?.description || d.text));
    }
    return res.result?.value;
  }

  async screenshot(path, opts = {}) {
    const res = await this.send('Page.captureScreenshot', {
      format: 'png',
      captureBeyondViewport: false,
      ...opts,
    });
    const buf = Buffer.from(res.data, 'base64');
    const fs = await import('node:fs');
    fs.writeFileSync(path, buf);
    return path;
  }

  async screenshotB64(opts = {}) {
    const res = await this.send('Page.captureScreenshot', { format: 'png', ...opts });
    return res.data;
  }

  async navigate(url, waitMs = 3000) {
    await this.send('Page.navigate', { url });
    await new Promise(r => setTimeout(r, waitMs));
  }

  async windowSize(width, height) {
    await this.send('Emulation.setDeviceMetricsOverride', {
      width, height, deviceScaleFactor: 1, mobile: false,
    });
  }

  async clearMetrics() {
    await this.send('Emulation.clearDeviceMetricsOverride');
  }
}

export async function activate(targetId) {
  const v = await (await fetch(`http://127.0.0.1:${PORT}/json/version`)).json();
  const b = await Cdp.connect(v.webSocketDebuggerUrl);
  await b.send('Target.activateTarget', { targetId });
  b.close();
}

export async function activateUrl(match) {
  const ts = await listTargets();
  const t = ts.find(x => x.type === 'page' && x.url.includes(match));
  if (t) await activate(t.id);
  return t;
}
