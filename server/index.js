// Ahiru local server. Binds to 127.0.0.1 only: your recordings, transcripts and
// learning history never leave this Mac unless you turn on cloud processing.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import * as store from './store.js';
import { parseTranscript } from './transcript.js';
import { chat, providerStatus, activeProvider, LLMError } from './llm.js';
import { generateReview } from './review.js';
import { buildSystem, historyForModel, createPlanSplitter, checkCitations, preTurn, postTurn, approachSummary, strikes, reframeViolation, allowedReframes, pickReframe } from './tutor.js';
import { whisperStatus, transcribe } from './transcribe.js';
import { SAMPLE } from './sample/index.js';

const PORT = Number(process.env.PORT || 4747);
const HOST = process.env.HOST || '127.0.0.1';
const PUBLIC = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'public');
const { newId, now } = store;

// ---------- tiny router ----------
const routes = [];
const route = (method, pattern, handler) => {
  const keys = [];
  const re = new RegExp('^' + pattern.replace(/:(\w+)/g, (_, k) => (keys.push(k), '([^/]+)')) + '$');
  routes.push({ method, re, keys, handler });
};
class HttpError extends Error {
  constructor(status, message, hint) {
    super(message);
    this.status = status;
    this.hint = hint;
  }
}
const must = (x, what = 'Not found') => {
  if (!x) throw new HttpError(404, what);
  return x;
};

async function body(req, limit = 20e6) {
  const chunks = [];
  let n = 0;
  for await (const c of req) {
    n += c.length;
    if (n > limit) throw new HttpError(413, 'Too large');
    chunks.push(c);
  }
  return Buffer.concat(chunks);
}
const jsonBody = async (req) => {
  const b = await body(req);
  try {
    return b.length ? JSON.parse(b.toString('utf8')) : {};
  } catch {
    throw new HttpError(400, 'Invalid JSON');
  }
};
const send = (res, status, data) => {
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' });
  res.end(JSON.stringify(data));
};

// ---------- summaries ----------
const lectureSummary = (l) => ({
  id: l.id,
  title: l.title,
  course: l.course,
  kind: l.kind,
  createdAt: l.createdAt,
  updatedAt: l.updatedAt,
  segmentCount: l.segments?.length || 0,
  marks: l.marks || [],
  hasReview: Boolean(l.review),
  hasAudio: Boolean(l.audio),
  transcriptStatus: l.transcriptStatus || (l.segments?.length ? 'ready' : 'none'),
  capturing: Boolean(l.capture && !l.capture.endedAt),
});
const threadSummary = (t) => ({
  id: t.id,
  title: t.title,
  lectureId: t.lectureId,
  parentId: t.parentId,
  status: t.status,
  pausedNote: t.pausedNote,
  updatedAt: t.updatedAt,
  messageCount: t.messages.length,
  origin: t.origin,
});
const threadView = (t) => ({ ...t, approachSummary: approachSummary(t), strikes: strikes(t) });

// ---------- settings & status ----------
route('GET', '/api/state', async () => {
  const settings = store.getSettings();
  return {
    settings,
    hasAnthropicKey: Boolean(store.getSecret('anthropicKey') || process.env.ANTHROPIC_API_KEY),
    dataDir: store.DATA_DIR,
    lectures: store.lectures.all().map(lectureSummary),
    threads: store.threads.all().map(threadSummary),
    questions: store.questions.all(),
    memory: store.memory.all(),
  };
});
route('GET', '/api/status', async () => {
  const settings = store.getSettings();
  const [llm, whisper] = await Promise.all([providerStatus(settings), whisperStatus(settings)]);
  return { llm, whisper };
});
route('PUT', '/api/settings', async (req) => {
  const patch = await jsonBody(req);
  if ('anthropicKey' in patch) store.setSecret('anthropicKey', String(patch.anthropicKey || '').trim());
  return store.saveSettings(patch);
});
route('POST', '/api/reveal', async () => {
  if (process.platform === 'darwin') execFile('open', [store.DATA_DIR]);
  return { dataDir: store.DATA_DIR };
});

// ---------- lectures ----------
function newLecture({ title, course, kind }) {
  return { id: newId('l'), title: title?.trim() || 'Untitled class', course: course?.trim() || '', kind, createdAt: now(), segments: [], notes: '', marks: [], review: null, audio: null };
}
function attachTranscript(lecture, text, source) {
  const parsed = parseTranscript(text);
  if (!parsed.segments.length) throw new HttpError(400, 'That transcript looks empty.');
  lecture.segments = parsed.segments;
  lecture.transcript = { format: parsed.format, hasTimes: parsed.hasTimes, source, attachedAt: now() };
  lecture.transcriptStatus = 'ready';
  lecture.review = null; // a new transcript invalidates the old review
}

route('POST', '/api/lectures', async (req) => {
  const b = await jsonBody(req);
  const l = newLecture({ title: b.title, course: b.course, kind: b.mode === 'capture' ? 'captured' : 'imported' });
  if (b.mode === 'capture') l.capture = { startedAt: now(), endedAt: null };
  if (b.text) attachTranscript(l, b.text, b.filename || 'pasted');
  return lectureSummary(store.lectures.put(l));
});
route('POST', '/api/lectures/sample', async () => {
  const existing = store.lectures.all().find((x) => x.kind === 'sample');
  if (existing) return lectureSummary(existing);
  const l = newLecture({ title: SAMPLE.title, course: SAMPLE.course, kind: 'sample' });
  attachTranscript(l, SAMPLE.vtt(), 'sample (written for the demo)');
  l.notes = SAMPLE.notes;
  l.marks = SAMPLE.marks.map((m) => ({ id: newId('m'), ...m, createdAt: now() }));
  return lectureSummary(store.lectures.put(l));
});
route('GET', '/api/lectures/:id', async (req, p) => must(store.lectures.get(p.id)));
route('PATCH', '/api/lectures/:id', async (req, p) => {
  const l = must(store.lectures.get(p.id));
  const b = await jsonBody(req);
  for (const k of ['title', 'course', 'notes']) if (typeof b[k] === 'string') l[k] = b[k];
  if (b.endCapture && l.capture && !l.capture.endedAt) l.capture.endedAt = now();
  return store.lectures.put(l);
});
route('DELETE', '/api/lectures/:id', async (req, p) => {
  store.removeAudio(p.id);
  store.lectures.remove(p.id);
  return { ok: true };
});
route('POST', '/api/lectures/:id/transcript', async (req, p) => {
  const l = must(store.lectures.get(p.id));
  const b = await jsonBody(req);
  attachTranscript(l, b.text, b.filename || 'pasted');
  return store.lectures.put(l);
});
route('POST', '/api/lectures/:id/marks', async (req, p) => {
  const l = must(store.lectures.get(p.id));
  const b = await jsonBody(req);
  const m = { id: newId('m'), t: Number(b.t) || 0, kind: b.kind === 'lost' ? 'lost' : 'question', text: String(b.text || '').slice(0, 500), createdAt: now() };
  l.marks.push(m);
  l.marks.sort((a, z) => a.t - z.t);
  store.lectures.put(l);
  return m;
});
route('PATCH', '/api/lectures/:id/marks/:mid', async (req, p) => {
  const l = must(store.lectures.get(p.id));
  const m = must(l.marks.find((x) => x.id === p.mid));
  const b = await jsonBody(req);
  if (typeof b.text === 'string') m.text = b.text.slice(0, 500);
  if (typeof b.done === 'boolean') m.done = b.done;
  store.lectures.put(l);
  return m;
});
route('DELETE', '/api/lectures/:id/marks/:mid', async (req, p) => {
  const l = must(store.lectures.get(p.id));
  l.marks = l.marks.filter((m) => m.id !== p.mid);
  store.lectures.put(l);
  return { ok: true };
});
route('POST', '/api/lectures/:id/review', async (req, p) => {
  const l = must(store.lectures.get(p.id));
  if (!l.segments.length) throw new HttpError(400, 'Add a transcript first, then Ahiru can make a review.');
  l.review = await generateReview(l);
  return store.lectures.put(l);
});

// Audio arrives in chunks while recording, so a crash or closed tab loses seconds, not the lecture.
route('POST', '/api/lectures/:id/audio', async (req, p, url) => {
  const l = must(store.lectures.get(p.id));
  const ext = url.searchParams.get('ext') === 'mp4' ? 'mp4' : 'webm';
  const chunk = await body(req, 50e6);
  const file = store.audioPath(l.id, ext);
  if (url.searchParams.get('first') === '1' || !l.audio) {
    store.removeAudio(l.id);
    l.audio = { ext, startOffset: Number(url.searchParams.get('offset')) || 0, bytes: 0, startedAt: now() };
  }
  fs.appendFileSync(file, chunk);
  l.audio.bytes += chunk.length;
  if (url.searchParams.get('final') === '1') l.audio.endedAt = now();
  store.lectures.put(l);
  return { bytes: l.audio.bytes };
});
route('DELETE', '/api/lectures/:id/audio', async (req, p) => {
  const l = must(store.lectures.get(p.id));
  store.removeAudio(l.id);
  l.audio = null;
  return store.lectures.put(l);
});
route('POST', '/api/lectures/:id/transcribe', async (req, p) => {
  const l = must(store.lectures.get(p.id));
  if (!l.audio) throw new HttpError(400, 'No recording for this class.');
  const st = await whisperStatus(store.getSettings());
  if (!st.ok) throw new HttpError(503, st.message, st.hint);
  l.transcriptStatus = 'transcribing';
  store.lectures.put(l);
  // Runs in the background; the page polls the lecture until it's done.
  transcribe(store.audioPath(l.id, l.audio.ext), store.getSettings())
    .then((vtt) => {
      const fresh = store.lectures.get(l.id);
      if (!fresh) return;
      attachTranscript(fresh, vtt, 'local transcription (whisper.cpp)');
      // Whisper times start at the recording; shift to the class clock so marks line up.
      const off = fresh.audio?.startOffset || 0;
      for (const s of fresh.segments) {
        if (s.start != null) s.start += off;
        if (s.end != null) s.end += off;
      }
      store.lectures.put(fresh);
    })
    .catch((e) => {
      const fresh = store.lectures.get(l.id);
      if (!fresh) return;
      fresh.transcriptStatus = 'error';
      fresh.transcriptError = e.message;
      store.lectures.put(fresh);
    });
  return { status: 'transcribing' };
});

// ---------- study threads ----------
route('POST', '/api/threads', async (req) => {
  const b = await jsonBody(req);
  if (b.lectureId) must(store.lectures.get(b.lectureId), 'Lecture not found');
  const goal = String(b.goal || '').trim();
  const t = {
    id: newId('t'),
    title: String(b.title || goal || 'Study session').replace(/\s+/g, ' ').slice(0, 80),
    goal,
    lectureId: b.lectureId || null,
    parentId: b.parentId || null,
    branchFromMessageId: b.branchFromMessageId || null,
    origin: b.origin || { type: 'homework' },
    status: 'active',
    createdAt: now(),
    messages: [],
    approaches: [],
    evidence: [],
  };
  store.threads.put(t);
  if (t.parentId) {
    const parent = store.threads.get(t.parentId);
    if (parent) {
      parent.sideTrips ||= [];
      parent.sideTrips.push({ threadId: t.id, title: t.title, fromMessageId: t.branchFromMessageId });
      store.threads.put(parent);
    }
  }
  return threadView(t);
});
route('GET', '/api/threads/:id', async (req, p) => threadView(must(store.threads.get(p.id))));
route('DELETE', '/api/threads/:id', async (req, p) => {
  store.threads.remove(p.id);
  return { ok: true };
});
route('POST', '/api/threads/:id/pause', async (req, p) => {
  const t = must(store.threads.get(p.id));
  const b = await jsonBody(req);
  t.status = 'paused';
  t.pausedNote = String(b.note || '').slice(0, 300);
  return threadView(store.threads.put(t));
});

// One tutor turn, streamed back as newline-delimited JSON events.
route('POST', '/api/threads/:id/turn', async (req, p, url, res) => {
  const thread = must(store.threads.get(p.id));
  const b = await jsonBody(req);
  const signal = b.signal === 'didnt_click' ? 'didnt_click' : null;
  const text = String(b.text || '').trim() || (signal ? 'That didn’t click.' : '');
  if (!text) throw new HttpError(400, 'Say something first.');
  const lecture = thread.lectureId ? store.lectures.get(thread.lectureId) : null;
  const settings = store.getSettings();

  const userMsg = { id: newId('u'), role: 'user', text, signal, at: now() };
  thread.messages.push(userMsg);
  thread.status = 'active';
  preTurn(thread, { signal });
  const system = buildSystem({ thread, lecture, memories: store.memory.all(), settings, signal });

  res.writeHead(200, { 'content-type': 'application/x-ndjson; charset=utf-8', 'cache-control': 'no-store' });
  const emit = (e) => res.write(JSON.stringify(e) + '\n');
  emit({ type: 'user', message: userMsg });

  let closed = false;
  res.on('close', () => (closed = true));

  // If the plan reuses an approach that already didn't click, stop before any text
  // reaches the student and retry: first with the constraint attached to their turn
  // (local models weigh the latest turn most), then with a server-chosen approach.
  async function generate(attempt) {
    let plan = null;
    let rejected = null;
    const abort = new AbortController();
    const onClose = () => abort.abort();
    res.on('close', onClose);
    const messages = historyForModel(thread);
    if (attempt > 0) {
      const nudge =
        attempt === 1
          ? `This must be a reframe using a different approach, one of: ${allowedReframes(thread).join(', ')}. Not ${thread.approaches.filter((a) => a.outcome === 'didnt_click').map((a) => a.approach).join(' or ')}.`
          : `This must be a reframe using the approach "${pickReframe(thread)}". Set approach to ${pickReframe(thread)}.`;
      messages[messages.length - 1].content += `\n\n(Note from the Ahiru app, not the student: ${nudge})`;
    }
    const splitter = createPlanSplitter({
      onPlan: (pl) => {
        rejected = attempt < 2 ? reframeViolation(thread, pl, signal) : null;
        if (rejected) return abort.abort();
        plan = pl;
        emit({ type: 'plan', plan: pl });
      },
      onText: (d) => !rejected && emit({ type: 'delta', text: d }),
    });
    try {
      const out = await chat({ system, messages, onDelta: (d) => !rejected && splitter.push(d), signal: abort.signal });
      splitter.end();
      return { out, plan };
    } catch (e) {
      if (rejected && !closed) {
        console.log(`[tutor] attempt ${attempt + 1} reused a failed approach (${plan?.approach || 'see plan'}); retrying`);
        return generate(attempt + 1);
      }
      throw e;
    } finally {
      res.off('close', onClose);
    }
  }

  try {
    const { out, plan } = await generate(0);
    const raw = out.text.includes('</plan>') ? out.text.slice(out.text.indexOf('</plan>') + 7).trim() : out.text.replace(/<\/?plan>/g, '').trim();
    const { text: cleaned, refs } = checkCitations(raw, lecture);
    const msg = { id: newId('a'), role: 'assistant', text: cleaned, plan, refs, provider: out.provider.label, local: out.provider.local, at: now() };
    thread.messages.push(msg);
    const proposal = postTurn(thread, { assistantMsg: msg, signal });
    if (proposal) msg.memoryProposal = { ...proposal, status: 'pending' };
    store.threads.put(thread);
    emit({ type: 'done', thread: threadView(thread) });
  } catch (e) {
    // Don't keep a student message that never got an answer; they can retry.
    thread.messages = thread.messages.filter((m) => m.id !== userMsg.id);
    store.threads.put(thread);
    emit({ type: 'error', message: e.message, hint: e.hint || '' });
  }
  res.end();
  return undefined;
});

// ---------- memory ----------
route('POST', '/api/memory', async (req) => {
  const b = await jsonBody(req);
  const items = store.memory.all();
  const m = {
    id: newId('k'),
    text: String(b.text || '').trim().slice(0, 400),
    approach: b.approach || null,
    topic: b.topic || '',
    evidence: b.evidence === 'solved_fresh' ? 'solved_fresh' : 'student',
    source: b.source === 'ahiru' ? 'ahiru' : 'student',
    threadId: b.threadId || null,
    enabled: true,
    createdAt: now(),
    updatedAt: now(),
  };
  if (!m.text) throw new HttpError(400, 'Memory text is empty.');
  items.unshift(m);
  store.memory.save(items);
  if (b.threadId && b.messageId) setProposalStatus(b.threadId, b.messageId, 'saved');
  return m;
});
route('PATCH', '/api/memory/:id', async (req, p) => {
  const items = store.memory.all();
  const m = must(items.find((x) => x.id === p.id));
  const b = await jsonBody(req);
  if (typeof b.text === 'string' && b.text.trim()) {
    m.text = b.text.trim().slice(0, 400);
    m.edited = true;
  }
  if (typeof b.enabled === 'boolean') m.enabled = b.enabled;
  m.updatedAt = now();
  store.memory.save(items);
  return m;
});
route('DELETE', '/api/memory/:id', async (req, p) => {
  store.memory.save(store.memory.all().filter((m) => m.id !== p.id));
  return { ok: true };
});
function setProposalStatus(threadId, messageId, status) {
  const t = store.threads.get(threadId);
  const msg = t?.messages.find((m) => m.id === messageId);
  if (msg?.memoryProposal) {
    msg.memoryProposal.status = status;
    store.threads.put(t);
  }
}
route('POST', '/api/threads/:id/messages/:mid/dismiss-memory', async (req, p) => {
  setProposalStatus(p.id, p.mid, 'dismissed');
  return { ok: true };
});

// ---------- saved questions (research queue, TA questions) ----------
route('POST', '/api/questions', async (req) => {
  const b = await jsonBody(req);
  const items = store.questions.all();
  const q = { id: newId('q'), text: String(b.text || '').trim().slice(0, 1000), kind: ['research', 'ta'].includes(b.kind) ? b.kind : 'research', threadId: b.threadId || null, lectureId: b.lectureId || null, done: false, createdAt: now() };
  if (!q.text) throw new HttpError(400, 'Question is empty.');
  items.unshift(q);
  store.questions.save(items);
  return q;
});
route('PATCH', '/api/questions/:id', async (req, p) => {
  const items = store.questions.all();
  const q = must(items.find((x) => x.id === p.id));
  const b = await jsonBody(req);
  if (typeof b.text === 'string') q.text = b.text.slice(0, 1000);
  if (typeof b.done === 'boolean') q.done = b.done;
  store.questions.save(items);
  return q;
});
route('DELETE', '/api/questions/:id', async (req, p) => {
  store.questions.save(store.questions.all().filter((q) => q.id !== p.id));
  return { ok: true };
});

// ---------- static files & audio playback ----------
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml', '.png': 'image/png', '.json': 'application/json' };

function serveFile(req, res, file, type) {
  const stat = fs.statSync(file);
  const range = req.headers.range?.match(/bytes=(\d*)-(\d*)/);
  if (range) {
    const start = range[1] ? Number(range[1]) : 0;
    const end = range[2] ? Number(range[2]) : stat.size - 1;
    res.writeHead(206, { 'content-type': type, 'content-range': `bytes ${start}-${end}/${stat.size}`, 'accept-ranges': 'bytes', 'content-length': end - start + 1 });
    fs.createReadStream(file, { start, end }).pipe(res);
  } else {
    res.writeHead(200, { 'content-type': type, 'content-length': stat.size, 'accept-ranges': 'bytes', 'cache-control': 'no-store' });
    fs.createReadStream(file).pipe(res);
  }
}

const server = http.createServer(async (req, res) => {
  // Only answer requests addressed to this machine (blocks DNS-rebinding tricks).
  const host = (req.headers.host || '').replace(/:\d+$/, '');
  if (!['localhost', '127.0.0.1', '[::1]'].includes(host) && HOST === '127.0.0.1') {
    res.writeHead(403).end('Forbidden');
    return;
  }
  const origin = req.headers.origin;
  if (req.method !== 'GET' && origin && !/^http:\/\/(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$/.test(origin)) {
    res.writeHead(403).end('Forbidden');
    return;
  }
  const url = new URL(req.url, 'http://localhost');
  try {
    const audio = url.pathname.match(/^\/api\/lectures\/([^/]+)\/audio$/);
    if (audio && req.method === 'GET') {
      const l = must(store.lectures.get(audio[1]));
      must(l.audio, 'No recording');
      return serveFile(req, res, store.audioPath(l.id, l.audio.ext), l.audio.ext === 'mp4' ? 'audio/mp4' : 'audio/webm');
    }
    for (const r of routes) {
      const m = r.method === req.method && url.pathname.match(r.re);
      if (!m) continue;
      const params = Object.fromEntries(r.keys.map((k, i) => [k, decodeURIComponent(m[i + 1])]));
      const out = await r.handler(req, params, url, res);
      if (out !== undefined) send(res, 200, out);
      return;
    }
    if (url.pathname.startsWith('/api/')) throw new HttpError(404, 'Not found');
    let file = path.normalize(path.join(PUBLIC, url.pathname === '/' ? 'index.html' : url.pathname));
    if (!file.startsWith(PUBLIC) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) file = path.join(PUBLIC, 'index.html');
    serveFile(req, res, file, TYPES[path.extname(file)] || 'application/octet-stream');
  } catch (e) {
    const status = e.status || (e instanceof LLMError ? e.status : 500);
    if (status >= 500 && !(e instanceof LLMError)) console.error(e);
    if (!res.headersSent) send(res, status, { error: e.message, hint: e.hint || '' });
    else res.end();
  }
});

// A transcription can't survive a server restart; don't leave it looking busy forever.
for (const l of store.lectures.all()) {
  if (l.transcriptStatus === 'transcribing') {
    l.transcriptStatus = 'error';
    l.transcriptError = 'Ahiru was restarted during transcription. Your recording is safe; press Transcribe again.';
    store.lectures.put(l);
  }
}

server.on('error', (e) => {
  if (e.code === 'EADDRINUSE') {
    console.error(`\n  Port ${PORT} is already in use. Ahiru may already be running: open http://localhost:${PORT}`);
    console.error(`  Or run it on another port: PORT=4748 npm start\n`);
    process.exit(1);
  }
  throw e;
});

server.listen(PORT, HOST, () => {
  const p = activeProvider();
  console.log(`\n  Ahiru is running → http://localhost:${PORT}\n`);
  console.log(`  Your data:  ${store.DATA_DIR}`);
  console.log(`  Thinking:   ${p.label}${p.local ? '' : '  ⚠ cloud'}\n`);
});
