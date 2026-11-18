// Plain-JSON storage in one folder the student owns (default ~/Ahiru).
// Every lecture, study thread, memory and saved question is a readable file,
// so "delete my data" is just deleting files, and nothing is hidden in a database.
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import crypto from 'node:crypto';

export const DATA_DIR = path.resolve(process.env.AHIRU_DATA || path.join(os.homedir(), 'Ahiru'));

const dirs = {
  lectures: path.join(DATA_DIR, 'lectures'),
  threads: path.join(DATA_DIR, 'threads'),
  audio: path.join(DATA_DIR, 'audio'),
};
for (const d of Object.values(dirs)) fs.mkdirSync(d, { recursive: true });

export const newId = (prefix = '') => prefix + crypto.randomBytes(5).toString('hex');
export const now = () => new Date().toISOString();

function readJSON(file, fallback) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (e) {
    if (e.code === 'ENOENT') return fallback;
    throw e;
  }
}

function writeJSON(file, value, mode) {
  const tmp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(value, null, 2), mode ? { mode } : undefined);
  fs.renameSync(tmp, file); // atomic on the same volume: no half-written files
}

const safe = (id) => {
  if (!/^[a-z0-9_-]{1,64}$/i.test(id)) throw Object.assign(new Error('bad id'), { status: 400 });
  return id;
};

function collection(dir) {
  return {
    get: (id) => readJSON(path.join(dir, `${safe(id)}.json`), null),
    put: (obj) => {
      obj.updatedAt = now();
      writeJSON(path.join(dir, `${safe(obj.id)}.json`), obj);
      return obj;
    },
    remove: (id) => fs.rmSync(path.join(dir, `${safe(id)}.json`), { force: true }),
    all: () =>
      fs
        .readdirSync(dir)
        .filter((f) => f.endsWith('.json'))
        .map((f) => readJSON(path.join(dir, f), null))
        .filter(Boolean)
        .sort((a, b) => (b.updatedAt || '').localeCompare(a.updatedAt || '')),
  };
}

export const lectures = collection(dirs.lectures);
export const threads = collection(dirs.threads);

function list(file) {
  const p = path.join(DATA_DIR, file);
  return {
    all: () => readJSON(p, []),
    save: (items) => writeJSON(p, items),
  };
}
export const memory = list('memory.json');
export const questions = list('questions.json');

// Settings. The API key (if any) lives in its own owner-only file so the
// main settings file can be shared or inspected without leaking it.
const SETTINGS = path.join(DATA_DIR, 'settings.json');
const SECRETS = path.join(DATA_DIR, 'secrets.json');
export const DEFAULT_SETTINGS = {
  name: '',
  provider: 'ollama', // 'ollama' (on this Mac) | 'anthropic' (cloud, your API key)
  ollamaUrl: 'http://127.0.0.1:11434',
  ollamaModel: 'qwen3.6:latest',
  anthropicModel: 'claude-opus-5-5',
  cloudConsent: false, // must be explicitly true before anything leaves this machine
  whisperModel: '', // path to a whisper.cpp ggml model; auto-detected if blank
};
export function getSettings() {
  return { ...DEFAULT_SETTINGS, ...readJSON(SETTINGS, {}) };
}
export function saveSettings(patch) {
  const next = { ...getSettings() };
  for (const k of Object.keys(DEFAULT_SETTINGS)) if (k in patch) next[k] = patch[k];
  if (next.provider !== 'anthropic') next.provider = 'ollama';
  writeJSON(SETTINGS, next);
  return next;
}
export function getSecret(key) {
  return readJSON(SECRETS, {})[key] || '';
}
export function setSecret(key, value) {
  const s = readJSON(SECRETS, {});
  if (value) s[key] = value;
  else delete s[key];
  writeJSON(SECRETS, s, 0o600);
}

export const audioPath = (lectureId, ext) => path.join(dirs.audio, `${safe(lectureId)}.${ext}`);
export function removeAudio(lectureId) {
  for (const f of fs.readdirSync(dirs.audio)) if (f.startsWith(`${safe(lectureId)}.`)) fs.rmSync(path.join(dirs.audio, f), { force: true });
}
