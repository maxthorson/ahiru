// In class: a clock, your own notes, and one-keystroke marks. Designed to take
// seconds of attention so you can go back to listening.
import { api, html, render, on, fmtTime, showError, toast, kbd } from '../ui.js';
import { rec, startRecording, stopRecording, onRecChange } from '../recorder.js';

export default async function capture(root, id) {
  let lecture = await api('GET', `/api/lectures/${id}`);
  if (lecture.capture?.endedAt) {
    location.hash = `#/lecture/${id}`;
    return;
  }
  const t0 = new Date(lecture.capture?.startedAt || lecture.createdAt).getTime();
  const elapsed = () => (Date.now() - t0) / 1000;
  const isMine = () => rec.active && rec.lectureId === id;

  render(
    root,
    html`
      <div class="capture">
        <header class="capture-head">
          <div>
            <h1>${lecture.title}</h1>
            <span class="muted">${lecture.course}</span>
          </div>
          <div class="clock" id="clock" aria-label="Time since class started">${fmtTime(elapsed())}</div>
        </header>

        <div class="markbar" role="toolbar" aria-label="Mark this moment">
          <button class="mark lost" data-mark="lost">Lost me here ${kbd('⌃1')}</button>
          <button class="mark question" data-mark="question">Question / rabbit hole ${kbd('⌃2')}</button>
          <span class="spacer"></span>
          <span id="recctl"></span>
        </div>

        <form id="quick" class="quick" hidden>
          <span id="quicklabel"></span>
          <input name="text" autocomplete="off" placeholder="A few words, or press Enter to skip" />
          <span class="muted small">${kbd('↵')} save · ${kbd('Esc')} skip</span>
        </form>

        <textarea id="notes" class="notes" placeholder="Your notes. Ahiru never edits these." spellcheck="true">${lecture.notes}</textarea>
        <p class="muted small" id="savestate">Notes save automatically, on this Mac.</p>

        <section>
          <h2>Moments you marked</h2>
          <ul class="list" id="marks"></ul>
        </section>

        <footer class="capture-foot">
          <button class="btn primary" id="end">End class → review</button>
        </footer>
      </div>
    `,
  );

  const $ = (s) => root.querySelector(s);
  const notes = $('#notes');
  const quick = $('#quick');
  let pendingMark = null;

  const drawMarks = () => {
    $('#marks').innerHTML = lecture.marks.length
      ? lecture.marks
          .map((m) => html`<li><span class="time">${fmtTime(m.t)}</span> <span class="tag ${m.kind}">${m.kind === 'lost' ? 'lost' : 'question'}</span> ${m.text || html`<span class="muted">(no note)</span>`} <button class="link small" data-del="${m.id}">remove</button></li>`.s)
          .join('')
      : '<li class="muted">Nothing yet. When something confuses you or sparks a question, mark it and keep listening.</li>';
  };
  drawMarks();

  const drawRec = () => {
    const el = $('#recctl');
    if (!el) return;
    if (isMine()) el.innerHTML = html`<button class="btn small danger" data-rec="stop">● Stop recording</button>`.s;
    else if (rec.active) el.innerHTML = html`<span class="muted small">Recording another class</span>`.s;
    else
      el.innerHTML = html`<button class="btn small" data-rec="start" title="Only record where your professor and school allow it">Record audio</button>
        <span class="muted small">${lecture.audio ? 'Recorded audio saved. Recording again replaces it.' : 'Only where recording is permitted'}</span>`.s;
  };
  drawRec();
  const offRec = onRecChange(drawRec);

  // --- marks ---
  // The quick box opens and takes focus immediately (so fast typing never lands in
  // the notes); the mark itself is saved in the background.
  function mark(kind) {
    if (pendingMark) finishQuick(true);
    const t = elapsed();
    pendingMark = api('POST', `/api/lectures/${id}/marks`, { t, kind, text: '' })
      .then((m) => {
        lecture.marks.push(m);
        lecture.marks.sort((a, b) => a.t - b.t);
        drawMarks();
        return m;
      })
      .catch((e) => (showError(e), null));
    $('#quicklabel').textContent = `${kind === 'lost' ? 'Lost at' : 'Question at'} ${fmtTime(t)}:`;
    quick.hidden = false;
    quick.text.value = '';
    quick.text.focus();
  }
  async function finishQuick(save) {
    const p = pendingMark;
    const text = quick.text.value.trim();
    pendingMark = null;
    quick.hidden = true;
    notes.focus();
    const m = await p;
    if (m && save && text) {
      m.text = text;
      drawMarks();
      await api('PATCH', `/api/lectures/${id}/marks/${m.id}`, { text }).catch(showError);
    }
  }
  quick.addEventListener('submit', (e) => {
    e.preventDefault();
    finishQuick(true);
  });
  quick.text.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') finishQuick(false);
  });
  on(root, 'click', '[data-mark]', (e, el) => mark(el.dataset.mark));
  on(root, 'click', '[data-del]', async (e, el) => {
    await api('DELETE', `/api/lectures/${id}/marks/${el.dataset.del}`).catch(showError);
    lecture.marks = lecture.marks.filter((m) => m.id !== el.dataset.del);
    drawMarks();
  });
  const onKey = (e) => {
    // Ctrl+1 / Ctrl+2 (or Option+1 / Option+2) work even while typing notes.
    if ((e.ctrlKey || e.altKey) && !e.metaKey && (e.code === 'Digit1' || e.code === 'Digit2')) {
      e.preventDefault();
      mark(e.code === 'Digit1' ? 'lost' : 'question');
    }
  };
  document.addEventListener('keydown', onKey);

  // --- recording ---
  on(root, 'click', '[data-rec]', async (e, el) => {
    try {
      if (el.dataset.rec === 'start') {
        await startRecording({ lectureId: id, title: lecture.title, offset: Math.round(elapsed()) });
        toast('Recording. The red bar at the top stays visible; stop any time.');
      } else await stopRecording();
    } catch (err) {
      showError(new Error(err.name === 'NotAllowedError' ? 'Microphone access was blocked. Allow it in the browser’s site settings to record.' : err.message));
    }
  });

  // --- notes autosave ---
  let saveTimer;
  notes.addEventListener('input', () => {
    $('#savestate').textContent = 'Saving…';
    clearTimeout(saveTimer);
    saveTimer = setTimeout(async () => {
      await api('PATCH', `/api/lectures/${id}`, { notes: notes.value }).catch(showError);
      const s = $('#savestate');
      if (s) s.textContent = 'Saved on this Mac.';
    }, 700);
  });

  // --- end class ---
  $('#end').addEventListener('click', async () => {
    if (isMine()) await stopRecording();
    clearTimeout(saveTimer);
    await api('PATCH', `/api/lectures/${id}`, { notes: notes.value, endCapture: true }).catch(showError);
    location.hash = `#/lecture/${id}`;
  });

  const tick = setInterval(() => {
    const c = $('#clock');
    if (c) c.textContent = fmtTime(elapsed());
  }, 1000);
  notes.focus();

  return () => {
    clearInterval(tick);
    offRec();
    document.removeEventListener('keydown', onKey);
    if (notes.value !== lecture.notes) api('PATCH', `/api/lectures/${id}`, { notes: notes.value });
  };
}
