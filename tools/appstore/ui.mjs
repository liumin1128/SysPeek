// Higher-level UI helpers built on the CDP driver.
import { Cdp, findPage, listTargets } from './cdp.mjs';

export async function page(match) {
  const targets = await listTargets();
  const t = targets.filter(x => x.type === 'page').find(x => x.url.includes(match || 'apple.com'));
  if (!t) throw new Error('no page matching ' + match);
  const c = await Cdp.attach(t);
  await c.send('Page.enable').catch(() => {});
  await c.send('Page.bringToFront').catch(() => {});
  // clear a stuck "unsaved changes" dialog if one is open
  await c.send('Page.handleJavaScriptDialog', { accept: true }).catch(() => {});
  return c;
}

export const sleep = (ms) => new Promise(r => setTimeout(r, ms));

export async function waitText(c, minLen = 200, tries = 20, ms = 1200) {
  let txt = '';
  for (let i = 0; i < tries; i++) {
    txt = await c.eval('document.body.innerText');
    if (txt.length >= minLen) break;
    await sleep(ms);
  }
  return txt;
}

// set a React-controlled input/textarea value so the framework sees it
export async function setValue(c, selector, value) {
  const ok = await c.eval(`(() => {
    const el = document.querySelector(${JSON.stringify(selector)});
    if (!el) return 'missing';
    const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
    el.focus();
    setter.call(el, ${JSON.stringify(value)});
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    el.blur();
    return el.value === ${JSON.stringify(value)} ? 'ok' : 'mismatch:' + el.value;
  })()`);
  await sleep(150);
  return ok;
}

export async function click(c, selector) {
  return c.eval(`(() => {
    const el = document.querySelector(${JSON.stringify(selector)});
    if (!el) return 'missing';
    el.scrollIntoView({ block: 'center' });
    el.click();
    return 'ok';
  })()`);
}

export async function clickText(c, text, tag = '*') {
  return c.eval(`(() => {
    const els = [...document.querySelectorAll(${JSON.stringify(tag)})].filter(e =>
      (e.innerText || '').trim() === ${JSON.stringify(text)} || (e.textContent || '').trim() === ${JSON.stringify(text)});
    if (!els.length) return 'missing';
    const el = els[els.length - 1];
    el.scrollIntoView({ block: 'center' });
    el.click();
    return 'ok:' + el.tagName;
  })()`);
}

export async function exists(c, selector) {
  return c.eval(`!!document.querySelector(${JSON.stringify(selector)})`);
}

export async function text(c, selector) {
  return c.eval(`(() => { const e = document.querySelector(${JSON.stringify(selector)}); return e ? e.innerText : null; })()`);
}

export async function clickByTextContains(c, text, tag = 'button,a') {
  return c.eval(`(() => {
    const el = [...document.querySelectorAll(${JSON.stringify(tag)})].find(e => (e.innerText || '').includes(${JSON.stringify(text)}));
    if (!el) return 'missing';
    el.scrollIntoView({ block: 'center' });
    el.click();
    return 'ok';
  })()`);
}

// trusted click via CDP input events (works when el.click() is ignored)
export async function realClick(c, selector) {
  const box = await c.eval(`(() => {
    const el = document.querySelector(${JSON.stringify(selector)});
    if (!el) return null;
    el.scrollIntoView({ block: 'center' });
    const r = el.getBoundingClientRect();
    return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
  })()`);
  if (!box) return 'missing';
  const base = { x: box.x, y: box.y, button: 'left', clickCount: 1 };
  await c.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...base });
  await c.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...base });
  return 'ok';
}

export async function realClickText(c, text, tag = 'button') {
  const box = await c.eval(`(() => {
    const els = [...document.querySelectorAll(${JSON.stringify(tag)})].filter(e => (e.innerText||'').trim() === ${JSON.stringify(text)});
    if (!els.length) return null;
    const el = els[els.length - 1];
    el.scrollIntoView({ block: 'center' });
    const r = el.getBoundingClientRect();
    return { x: r.x + r.width/2, y: r.y + r.height/2, w: r.width, h: r.height };
  })()`);
  if (!box) return 'missing';
  const base = { x: box.x, y: box.y, button: 'left', clickCount: 1 };
  await c.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...base });
  await c.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...base });
  return 'ok';
}

export async function setSelect(c, selector, value) {
  return c.eval(`(() => {
    const el = document.querySelector(${JSON.stringify(selector)});
    if (!el) return 'missing';
    const setter = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value').set;
    setter.call(el, ${JSON.stringify(value)});
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    return el.value;
  })()`);
}

export async function setCheckbox(c, selector, on = true) {
  return c.eval(`(() => {
    const el = document.querySelector(${JSON.stringify(selector)});
    if (!el) return 'missing';
    if (el.checked !== ${on}) el.click();
    return el.checked;
  })()`);
}

export async function uploadFiles(c, selector, files) {
  await c.send('DOM.enable');
  const { root } = await c.send('DOM.getDocument', { depth: 0 });
  const { nodeId } = await c.send('DOM.querySelector', { nodeId: root.nodeId, selector });
  if (!nodeId) return 'missing';
  await c.send('DOM.setFileInputFiles', { files, nodeId });
  return 'ok';
}

// click a small action (e.g. 编辑) inside the row that also contains `label`
export async function clickRowAction(c, label, action) {
  return c.eval(`(() => {
    const all = [...document.querySelectorAll('button,a,span,div')];
    const edits = all.filter(e => (e.innerText||'').trim() === ${JSON.stringify(action)} && e.children.length === 0);
    for (const el of edits) {
      let p = el.parentElement;
      for (let i = 0; i < 4 && p; i++) {
        if ((p.innerText||'').includes(${JSON.stringify(label)})) { el.click(); return 'ok'; }
        p = p.parentElement;
      }
    }
    return 'missing';
  })()`);
}
