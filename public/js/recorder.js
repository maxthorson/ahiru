// Audio recording that survives navigating around the app. Chunks are uploaded
// every few seconds, so closing the tab loses seconds rather than the lecture.
// The recording bar at the top of every page is driven by this module.

const listeners = new Set();
export const rec = { active: false, lectureId: null, title: '', startedAt: 0, error: null };
let recorder = null;
let stream = null;
let uploads = Promise.resolve();
let first = true;
let ext = 'webm';

const notify = () => listeners.forEach((fn) => fn(rec));
export const onRecChange = (fn) => (listeners.add(fn), () => listeners.delete(fn));

function pickMime() {
  for (const [mime, e] of [
    ['audio/webm;codecs=opus', 'webm'],
    ['audio/webm', 'webm'],
    ['audio/mp4', 'mp4'],
  ]) {
    if (window.MediaRecorder?.isTypeSupported?.(mime)) return { mime, e };
  }
  return { mime: '', e: 'webm' };
}

/** Start recording for a lecture. `offset` = seconds since the class clock started. */
export async function startRecording({ lectureId, title, offset }) {
  if (rec.active) return;
  stream = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: false, noiseSuppression: true } });
  const { mime, e } = pickMime();
  ext = e;
  recorder = new MediaRecorder(stream, mime ? { mimeType: mime, audioBitsPerSecond: 48000 } : undefined);
  first = true;
  recorder.ondataavailable = (ev) => {
    if (!ev.data.size) return;
    const isFirst = first;
    first = false;
    const final = recorder.state === 'inactive';
    const blob = ev.data;
    uploads = uploads.then(() =>
      fetch(`/api/lectures/${lectureId}/audio?ext=${ext}&offset=${offset}&first=${isFirst ? 1 : 0}&final=${final ? 1 : 0}`, { method: 'POST', body: blob }).catch(() => {
        rec.error = 'Couldn’t save part of the recording. Is Ahiru still running?';
        notify();
      }),
    );
  };
  recorder.start(5000);
  Object.assign(rec, { active: true, lectureId, title, startedAt: Date.now(), error: null });
  notify();
}

export async function stopRecording() {
  if (!rec.active) return;
  await new Promise((resolve) => {
    recorder.addEventListener('stop', resolve, { once: true });
    recorder.stop();
  });
  stream.getTracks().forEach((t) => t.stop());
  await uploads;
  rec.active = false;
  notify();
}

window.addEventListener('beforeunload', (e) => {
  if (rec.active) e.preventDefault();
});
