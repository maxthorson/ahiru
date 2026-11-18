// After class: a short review where every claim says where it came from.
//   "From the lecture"   = verbatim transcript text (checked in code)
//   "Ahiru's summary"    = Ahiru's own words about what the lecture said
//   "Ahiru inferred"     = a connection the professor did not make
import { api, html, render, on, fmtTime, fmtDate, showError, toast } from '../ui.js';
import { startThread, saveQuestion } from './shared.js';

export default async function lectureView(root, id) {
  let lecture = await api('GET', `/api/lectures/${id}`);
  const status = await api('GET', '/api/status').catch(() => null);
  let poll;
  let busy = false;

  const seg = (sid) => lecture.segments.find((s) => s.id === sid);
  const segAt = (t) => {
    let best = null;
    for (const s of lecture.segments) {
      if (s.start == null) continue;
      if (s.start <= t) best = s;
      else break;
    }
    return best;
  };
  const timeLink = (s) => (s ? html`<button class="time link" data-jump="${s.id}">${s.start != null ? fmtTime(s.start) : 'transcript'}</button>` : '');

  function draw() {
    const r = lecture.review;
    const marksById = Object.fromEntries((r?.marks || []).map((m) => [m.markId, m]));
    render(
      root,
      html`
        <p><a href="#/">← Home</a></p>
        <header class="page-head">
          <h1>${lecture.title}</h1>
          <span class="muted">${lecture.course} · ${fmtDate(lecture.createdAt)}</span>
        </header>
        ${lecture.kind === 'sample'
          ? html`<div class="card sim"><strong>Sample lecture (simulated).</strong> The transcript was written for this demo; it isn’t a real professor or recording. The notes and marked moments are pre-filled as if a student had made them in class. Everything Ahiru generates from it below is real output from your model.</div>`
          : ''}

        ${transcriptPanel()}

        ${lecture.segments.length
          ? html`<section class="review">
              <div class="section-head">
                <h2>Your review</h2>
                ${r ? html`<span class="muted small">made by ${r.provider} · <button class="link" id="regen">redo</button></span>` : ''}
              </div>
              ${r
                ? html`
                    <p class="summary">${r.summary} <span class="prov ahiru">Ahiru’s summary</span></p>
                    <h3>Key ideas</h3>
                    <ol class="ideas">
                      ${r.keyIdeas.map(
                        (k, i) => html`<li class="card">
                          <h4>${k.title}</h4>
                          <p>${k.explanation} <span class="prov ahiru">Ahiru’s summary</span></p>
                          ${k.quote
                            ? html`<blockquote>“${k.quote}” <footer><span class="prov lecture">From the lecture</span> ${k.segmentIds.map((sid) => timeLink(seg(sid)))}</footer></blockquote>`
                            : k.segmentIds.length
                              ? html`<p class="muted small">Based on the lecture at ${k.segmentIds.map((sid) => timeLink(seg(sid)))}. Ahiru’s quote didn’t match the transcript word-for-word, so it isn’t shown as a quote.</p>`
                              : html`<p class="muted small">Ahiru couldn’t point to where the lecture says this. Treat it with care.</p>`}
                          <button class="btn small" data-study-idea="${i}">Study this</button>
                        </li>`,
                      )}
                    </ol>
                  `
                : html`<div class="card">
                    <p>Ahiru will read the transcript, your notes, and your marked moments, and give you a 3-minute review.</p>
                    <button class="btn primary" id="gen" ${busy ? 'disabled' : ''}>${busy ? 'Reading the lecture…' : 'Make my review'}</button>
                    <span class="muted small">${status?.llm ? (status.llm.local ? `Runs on ${status.llm.model} on this Mac. Usually under a minute.` : `Uses ${status.llm.label}: your transcript and notes are sent to Anthropic.`) : ''}</span>
                  </div>`}
            </section>`
          : ''}

        <section>
          <h2>Moments you marked</h2>
          ${lecture.marks.length
            ? html`<ul class="marks">
                ${lecture.marks.map((m) => {
                  const s = segAt(m.t);
                  const rv = marksById[m.id];
                  return html`<li class="card ${m.done ? 'done' : ''}">
                    <div class="mark-head"><span class="time">${fmtTime(m.t)}</span> <span class="tag ${m.kind}">${m.kind === 'lost' ? 'lost me here' : 'question'}</span> <strong>${m.text || '(no note)'}</strong> <span class="prov you">You wrote</span></div>
                    ${s ? html`<blockquote>“${s.text}” <footer><span class="prov lecture">From the lecture</span> ${timeLink(s)}</footer></blockquote>` : ''}
                    ${rv ? html`<p>${rv.context} <span class="prov ahiru">Ahiru’s summary</span></p><p><strong>A first step:</strong> ${rv.firstStep}</p>` : ''}
                    <div class="row">
                      <button class="btn small primary" data-study-mark="${m.id}">Study this</button>
                      <button class="btn small ghost" data-research="${m.id}">Save for research</button>
                      <button class="link small" data-done="${m.id}">${m.done ? 'reopen' : 'mark done'}</button>
                    </div>
                  </li>`;
                })}
              </ul>`
            : html`<p class="muted">No marked moments for this class.</p>`}
        </section>

        ${r?.connection?.explanation
          ? html`<section class="card connection">
              <h2>A connection you might have missed</h2>
              <span class="prov inferred">Ahiru inferred, not from the lecture</span>
              <h4>${r.connection.title}</h4>
              <p>${r.connection.explanation}</p>
              ${r.connection.segmentIds.length ? html`<p class="muted small">Builds on: ${r.connection.segmentIds.map((sid) => timeLink(seg(sid)))}</p>` : ''}
              <button class="btn small" id="follow">Follow this rabbit hole</button>
              <span class="muted small">It opens as a side trip; you can come back here any time.</span>
            </section>`
          : ''}

        <section>
          <h2>Your notes</h2>
          <textarea id="notes" class="notes short">${lecture.notes}</textarea>
        </section>

        ${lecture.segments.length
          ? html`<section>
              <details id="transcript" ${location.hash.includes('t=') ? 'open' : ''}>
                <summary><h2 class="inline">Transcript</h2> <span class="muted small">${lecture.segments.length} segments · ${lecture.transcript?.source || ''}</span></summary>
                ${lecture.audio ? html`<audio id="player" controls preload="metadata" src="/api/lectures/${id}/audio"></audio>` : ''}
                <ol class="transcript">
                  ${lecture.segments.map((s) => html`<li id="seg-${s.id}" data-seg-row="${s.id}"><button class="time link" data-play="${s.id}">${s.start != null ? fmtTime(s.start) : '·'}</button> ${s.text}</li>`)}
                </ol>
              </details>
            </section>`
          : ''}

        <section class="danger-zone">
          <h2>Your data</h2>
          <p class="muted small">This class lives in your Ahiru folder on this Mac.</p>
          ${lecture.audio ? html`<button class="btn small ghost" id="delaudio">Delete recording</button>` : ''}
          <button class="btn small ghost danger" id="dellecture">Delete this class (transcript, notes, marks, recording)</button>
        </section>
      `,
    );
  }

  function transcriptPanel() {
    if (lecture.segments.length) return '';
    const w = status?.whisper;
    return html`<section class="card">
      <h2>Add the transcript</h2>
      ${lecture.transcriptStatus === 'transcribing'
        ? html`<p><span class="spinner"></span> Transcribing on this Mac… this takes a few minutes for a full lecture. You can leave this page.</p>`
        : html`
            ${lecture.transcriptStatus === 'error' ? html`<p class="error">Transcription failed: ${lecture.transcriptError}</p>` : ''}
            ${lecture.audio
              ? w?.ok
                ? html`<p><button class="btn primary" id="transcribe">Transcribe my recording on this Mac</button> <span class="muted small">Free, private, uses whisper.cpp.</span></p>`
                : html`<p class="muted">Your recording is saved. ${w?.message || ''} You can paste a transcript from elsewhere below, or set up local transcription (README → “Turn on local transcription”) and come back.</p>`
              : html`<p class="muted">No recording for this class. Paste or upload a transcript from your class platform, if you have one. Your marks and notes are already saved.</p>`}
            <form id="attach" class="stack">
              <label class="file">Choose a file <input type="file" name="file" accept=".vtt,.srt,.txt,text/plain,text/vtt" /></label>
              <textarea name="text" rows="6" placeholder="…or paste the transcript"></textarea>
              <button class="btn" type="submit">Attach transcript</button>
            </form>
            <p class="muted small">Marks line up with the transcript by time since you pressed “Start class”. If your transcript came from a different recorder, the matches may be slightly off.</p>
          `}
    </section>`;
  }

  draw();
  if (lecture.transcriptStatus === 'transcribing') startPolling();

  function startPolling() {
    clearInterval(poll);
    poll = setInterval(async () => {
      lecture = await api('GET', `/api/lectures/${id}`);
      if (lecture.transcriptStatus !== 'transcribing') {
        clearInterval(poll);
        draw();
      }
    }, 4000);
  }

  function jump(sid, play) {
    const details = root.querySelector('#transcript');
    if (details) details.open = true;
    const row = root.querySelector(`#seg-${sid}`);
    if (!row) return;
    root.querySelectorAll('.transcript .hl').forEach((x) => x.classList.remove('hl'));
    row.classList.add('hl');
    row.scrollIntoView({ behavior: 'smooth', block: 'center' });
    const s = seg(sid);
    const player = root.querySelector('#player');
    if (play && player && s?.start != null) {
      player.currentTime = Math.max(0, s.start - (lecture.audio?.startOffset || 0));
      player.play();
    }
  }

  on(root, 'click', '[data-jump]', (e, el) => jump(el.dataset.jump, true));
  on(root, 'click', '[data-play]', (e, el) => jump(el.dataset.play, true));
  on(root, 'click', '#gen, #regen', async () => {
    busy = true;
    lecture.review = null;
    draw();
    try {
      lecture = await api('POST', `/api/lectures/${id}/review`);
    } catch (err) {
      showError(err);
    }
    busy = false;
    draw();
  });
  on(root, 'click', '[data-study-idea]', (e, el) => {
    const k = lecture.review.keyIdeas[Number(el.dataset.studyIdea)];
    startThread({
      goal: `${k.title}: ${k.explanation}`,
      title: k.title,
      lectureId: id,
      origin: { type: 'idea', segmentIds: k.segmentIds },
      firstMessage: `I want to make sure I really get this idea from lecture: “${k.title}”. Check whether I understand it.`,
    });
  });
  on(root, 'click', '[data-study-mark]', (e, el) => {
    const m = lecture.marks.find((x) => x.id === el.dataset.studyMark);
    const s = segAt(m.t);
    startThread({
      goal: m.text || 'Something confused me in lecture',
      title: m.text || `Lost at ${fmtTime(m.t)}`,
      lectureId: id,
      origin: { type: 'mark', markId: m.id, t: m.t },
      firstMessage: `At ${fmtTime(m.t)} in lecture ${m.kind === 'lost' ? 'I got lost' : 'I had a question'}${m.text ? `: “${m.text}”` : '.'}${s ? ` (The professor was saying [${s.id}].)` : ''}`,
    });
  });
  on(root, 'click', '[data-research]', async (e, el) => {
    const m = lecture.marks.find((x) => x.id === el.dataset.research);
    await saveQuestion({ text: m.text || `Lecture moment at ${fmtTime(m.t)}`, kind: 'research', lectureId: id }).catch(showError);
    toast('Saved to Questions → research.');
  });
  on(root, 'click', '[data-done]', async (e, el) => {
    const m = lecture.marks.find((x) => x.id === el.dataset.done);
    m.done = !m.done;
    await api('PATCH', `/api/lectures/${id}/marks/${m.id}`, { done: m.done }).catch(showError);
    draw();
  });
  on(root, 'click', '#follow', () => {
    const c = lecture.review.connection;
    startThread({ goal: `${c.title}: ${c.explanation}`, title: c.title, lectureId: id, origin: { type: 'connection' }, firstMessage: `Ahiru suggested a connection: “${c.title}: ${c.explanation}” I want to follow this. Where should I start?` });
  });
  on(root, 'click', '#transcribe', async () => {
    try {
      await api('POST', `/api/lectures/${id}/transcribe`);
      lecture.transcriptStatus = 'transcribing';
      draw();
      startPolling();
    } catch (err) {
      showError(err);
    }
  });
  on(root, 'change', '#attach input[type=file]', async (e, el) => {
    root.querySelector('#attach textarea').value = await el.files[0].text();
  });
  on(root, 'submit', '#attach', async (e) => {
    e.preventDefault();
    const text = root.querySelector('#attach textarea').value;
    if (!text.trim()) return showError(new Error('Paste a transcript or choose a file first.'));
    try {
      lecture = await api('POST', `/api/lectures/${id}/transcript`, { text, filename: root.querySelector('#attach input[type=file]').files[0]?.name });
      draw();
    } catch (err) {
      showError(err);
    }
  });
  let noteTimer;
  on(root, 'input', '#notes', (e, el) => {
    clearTimeout(noteTimer);
    noteTimer = setTimeout(() => api('PATCH', `/api/lectures/${id}`, { notes: el.value }).catch(showError), 700);
  });
  on(root, 'click', '#delaudio', async () => {
    if (!confirm('Delete this recording? The transcript, notes and marks stay. This can’t be undone.')) return;
    lecture = await api('DELETE', `/api/lectures/${id}/audio`);
    draw();
  });
  on(root, 'click', '#dellecture', async () => {
    if (!confirm('Delete this class: transcript, notes, marked moments and recording? Study sessions you started from it are kept. This can’t be undone.')) return;
    await api('DELETE', `/api/lectures/${id}`);
    location.hash = '#/';
  });

  return () => clearInterval(poll);
}
