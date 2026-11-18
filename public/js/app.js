// Router + shell. Each view is a function (root, params) => cleanup?.
import { api, esc, fmtTime } from './ui.js';
import { rec, onRecChange, stopRecording } from './recorder.js';
import home from './views/home.js';
import importView from './views/import.js';
import capture from './views/capture.js';
import lecture from './views/lecture.js';
import thread from './views/thread.js';
import memory from './views/memory.js';
import questions from './views/questions.js';
import settings from './views/settings.js';

const routes = [
  [/^#?\/?$/, home, 'home'],
  [/^#\/import$/, importView, 'home'],
  [/^#\/capture\/([\w-]+)$/, capture, 'home'],
  [/^#\/lecture\/([\w-]+)$/, lecture, 'home'],
  [/^#\/thread\/([\w-]+)$/, thread, 'home'],
  [/^#\/memory$/, memory, 'memory'],
  [/^#\/questions$/, questions, 'questions'],
  [/^#\/settings$/, settings, 'settings'],
];

const root = document.getElementById('app');
let cleanup = null;

async function navigate() {
  const hash = location.hash || '#/';
  const [re, view, nav] = routes.find(([r]) => r.test(hash)) || routes[0];
  const params = hash.match(re)?.slice(1) || [];
  if (typeof cleanup === 'function') cleanup();
  cleanup = null;
  document.querySelectorAll('[data-nav]').forEach((a) => a.classList.toggle('active', a.dataset.nav === nav));
  // Each page gets a fresh container, so a slow page that finishes loading after
  // you've already moved on draws into a detached element instead of over the new page.
  const page = document.createElement('div');
  page.innerHTML = '<div class="loading">Loading…</div>';
  root.replaceChildren(page);
  window.scrollTo(0, 0);
  try {
    const c = await view(page, ...params);
    if (page.isConnected) cleanup = c;
    else if (typeof c === 'function') c();
  } catch (e) {
    page.innerHTML = `<div class="card error"><h2>Something went wrong</h2><p>${esc(e.message)}</p>${e.hint ? `<p class="muted">${esc(e.hint)}</p>` : ''}<p><a href="#/">Back home</a></p></div>`;
  }
  root.focus({ preventScroll: true });
}
window.addEventListener('hashchange', navigate);
navigate();

// ---- Recording bar: always visible while recording, one click to stop ----
const bar = document.getElementById('recbar');
let barTimer;
function drawBar() {
  bar.hidden = !rec.active && !rec.error;
  document.body.classList.toggle('recording', rec.active);
  document.title = rec.active ? '● REC · Ahiru' : 'Ahiru';
  if (!rec.active) {
    bar.innerHTML = rec.error ? `<span>${esc(rec.error)}</span>` : '';
    clearInterval(barTimer);
    return;
  }
  const paint = () => {
    bar.innerHTML = `<span class="dot" aria-hidden="true"></span><strong>Recording</strong> <span class="rec-time">${fmtTime((Date.now() - rec.startedAt) / 1000)}</span> <span class="rec-title">${esc(rec.title)}</span>
      <a href="#/capture/${rec.lectureId}">Back to class</a>
      <button class="stop" id="recstop">Stop recording</button>`;
    bar.querySelector('#recstop').onclick = async () => {
      await stopRecording();
      window.dispatchEvent(new Event('ahiru:recstopped'));
    };
  };
  paint();
  clearInterval(barTimer);
  barTimer = setInterval(() => {
    const t = bar.querySelector('.rec-time');
    if (t) t.textContent = fmtTime((Date.now() - rec.startedAt) / 1000);
  }, 1000);
}
onRecChange(drawBar);

// ---- Which brain is active (local vs cloud) is always visible ----
export async function refreshStatus() {
  const el = document.getElementById('navstatus');
  try {
    const { llm } = await api('GET', '/api/status');
    el.innerHTML = `<a href="#/settings" class="pill ${llm.ok ? (llm.local ? 'ok' : 'cloud') : 'warn'}" title="${esc(llm.message)}">${llm.local ? 'Local' : 'Cloud'} · ${esc(llm.ok ? llm.model : 'not ready')}</a>`;
    return { llm };
  } catch {
    el.innerHTML = '<span class="pill warn">Server offline</span>';
    return null;
  }
}
refreshStatus();
window.addEventListener('ahiru:settings', refreshStatus);
