// Small helpers shared by every view. No framework: templates are strings with
// automatic escaping, and events are delegated from the view root.

const ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
export const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ESC[c]);

class Raw {
  constructor(s) {
    this.s = s;
  }
}
export const raw = (s) => new Raw(s);
const part = (v) => (v instanceof Raw ? v.s : Array.isArray(v) ? v.map(part).join('') : v === false || v == null ? '' : esc(v));
/** html`<p>${userText}</p>` escapes interpolations; use raw() for trusted HTML. */
export const html = (strings, ...vals) => raw(strings.reduce((out, s, i) => out + s + (i < vals.length ? part(vals[i]) : ''), ''));

export function render(root, tpl) {
  root.innerHTML = tpl instanceof Raw ? tpl.s : String(tpl);
}

/** Delegate events: on(root, 'click', '[data-act=save]', (e, el) => ...) */
export function on(root, type, selector, fn) {
  root.addEventListener(type, (e) => {
    const el = e.target.closest(selector);
    if (el && root.contains(el)) fn(e, el);
  });
}

export async function api(method, path, body) {
  const res = await fetch(path, {
    method,
    headers: body !== undefined ? { 'content-type': 'application/json' } : {},
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw Object.assign(new Error(data.error || `Request failed (${res.status})`), { hint: data.hint });
  return data;
}

export function fmtTime(sec) {
  if (sec == null || Number.isNaN(sec)) return '';
  sec = Math.max(0, Math.floor(sec));
  const h = Math.floor(sec / 3600);
  const m = Math.floor((sec % 3600) / 60);
  const s = String(sec % 60).padStart(2, '0');
  return h ? `${h}:${String(m).padStart(2, '0')}:${s}` : `${m}:${s}`;
}

export function fmtDate(iso) {
  if (!iso) return '';
  const d = new Date(iso);
  const today = new Date();
  const sameDay = d.toDateString() === today.toDateString();
  return sameDay ? `today ${d.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}` : d.toLocaleDateString([], { month: 'short', day: 'numeric' });
}

let toastTimer;
export function toast(msg, { error = false } = {}) {
  const el = document.getElementById('toast');
  el.textContent = msg;
  el.className = `toast show${error ? ' error' : ''}`;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (el.className = 'toast'), error ? 6000 : 2600);
}
export const showError = (e) => toast(e.hint ? `${e.message} ${e.hint}` : e.message, { error: true });

/** Minimal, safe markdown: paragraphs, lists, **bold**, *italic*, `code`, ```blocks```, and [s12] lecture citations. */
export function md(src, { cite = true } = {}) {
  const blocks = [];
  let text = String(src || '').replace(/```[a-z]*\n?([\s\S]*?)```/g, (_, code) => {
    blocks.push(`<pre>${esc(code.replace(/\n$/, ''))}</pre>`);
    return `\u0000${blocks.length - 1}\u0000`;
  });
  text = esc(text);
  const inline = (s) =>
    s
      .replace(/`([^`]+)`/g, '<code>$1</code>')
      .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
      .replace(/(^|[^*])\*([^*\s][^*]*)\*/g, '$1<em>$2</em>')
      .replace(/\[((?:s\d+)(?:,\s*s\d+)*)\]/g, (m, ids) =>
        cite ? ids.split(/,\s*/).map((id) => `<button class="cite" data-seg="${id}" title="Show what the professor said">lecture</button>`).join('') : m,
      );
  const out = [];
  for (const para of text.split(/\n{2,}/)) {
    const lines = para.split('\n');
    if (/^\u0000\d+\u0000$/.test(para.trim())) out.push(para.trim());
    else if (lines.every((l) => /^\s*([-*•]|\d+[.)])\s+/.test(l))) {
      const ordered = /^\s*\d/.test(lines[0]);
      out.push(`<${ordered ? 'ol' : 'ul'}>${lines.map((l) => `<li>${inline(l.replace(/^\s*([-*•]|\d+[.)])\s+/, ''))}</li>`).join('')}</${ordered ? 'ol' : 'ul'}>`);
    } else out.push(`<p>${lines.map(inline).join('<br>')}</p>`);
  }
  return out.join('').replace(/\u0000(\d+)\u0000/g, (_, i) => blocks[Number(i)]);
}

export const kbd = (k) => html`<kbd>${k}</kbd>`;
