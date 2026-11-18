// Local transcription with whisper.cpp (on-device, free, nothing uploaded).
// If it isn't installed, recording still works: the audio is kept and the student
// can attach a transcript from elsewhere, or install whisper later and transcribe then.
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const run = promisify(execFile);

const MODEL_DIRS = [
  path.join(os.homedir(), 'Ahiru', 'models'),
  path.join(os.homedir(), '.cache', 'whisper.cpp'),
  '/opt/homebrew/share/whisper-cpp',
  '/opt/homebrew/share/whisper.cpp/models',
  '/usr/local/share/whisper-cpp',
];

async function which(bin) {
  try {
    const { stdout } = await run('/usr/bin/which', [bin]);
    return stdout.trim() || null;
  } catch {
    return null;
  }
}

function findModel(configured) {
  if (configured && fs.existsSync(configured)) return configured;
  for (const d of MODEL_DIRS) {
    if (!fs.existsSync(d)) continue;
    const models = fs.readdirSync(d).filter((f) => /^ggml-.*\.bin$/.test(f));
    // Prefer large-v3-turbo (good accuracy, fast on Apple silicon), then anything else.
    const pick = models.find((f) => f.includes('large-v3-turbo')) || models.find((f) => f.includes('small')) || models[0];
    if (pick) return path.join(d, pick);
  }
  return null;
}

export async function whisperStatus(settings) {
  const bin = (await which('whisper-cli')) || (await which('whisper-cpp'));
  const ffmpeg = await which('ffmpeg');
  const model = findModel(settings.whisperModel);
  const ok = Boolean(bin && ffmpeg && model);
  return {
    ok,
    bin,
    ffmpeg,
    model,
    message: ok
      ? `Local transcription ready (${path.basename(model)})`
      : !bin
        ? 'whisper.cpp isn’t installed, so recordings are saved but not transcribed yet.'
        : !ffmpeg
          ? 'ffmpeg is missing.'
          : 'No whisper model file found.',
    hint: ok ? '' : 'See README → "Turn on local transcription".',
  };
}

/** Transcribe an audio file to WebVTT text. */
export async function transcribe(audioFile, settings) {
  const st = await whisperStatus(settings);
  if (!st.ok) throw Object.assign(new Error(st.message), { status: 503, hint: st.hint });
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ahiru-'));
  try {
    const wav = path.join(tmp, 'audio.wav');
    await run(st.ffmpeg, ['-y', '-loglevel', 'error', '-i', audioFile, '-ar', '16000', '-ac', '1', '-c:a', 'pcm_s16le', wav]);
    const outBase = path.join(tmp, 'out');
    await run(st.bin, ['-m', st.model, '-f', wav, '-ovtt', '-of', outBase, '-l', 'auto', '-np', '-t', String(Math.min(8, os.cpus().length))], { maxBuffer: 64 * 1024 * 1024, timeout: 60 * 60 * 1000 });
    return fs.readFileSync(`${outBase}.vtt`, 'utf8');
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}
